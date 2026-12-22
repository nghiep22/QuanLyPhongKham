SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE dbo.sp_sync_invoice_items
    @actor_user_id bigint,
    @invoice_id bigint
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint;
    SELECT @branch_id=branch_id FROM dbo.invoices WHERE invoice_id=@invoice_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'BILLING_MANAGE',@branch_id;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @encounter_id bigint,@status varchar(20);
        SELECT @encounter_id=encounter_id,@status=status
        FROM dbo.invoices WITH (UPDLOCK,HOLDLOCK) WHERE invoice_id=@invoice_id;
        IF @status<>'DRAFT' THROW 53402,N'Chỉ đồng bộ dòng cho hóa đơn DRAFT.',1;

        /* Xóa dòng làm tổng tiền tạm về 0, vi phạm CK_invoices_amounts nếu còn phần bảo hiểm.
           Gỡ phần bảo hiểm trong lúc dựng lại dòng rồi khôi phục đúng số cũ trong cùng transaction. */
        DECLARE @insurance decimal(19,2)=(SELECT insurance_amount FROM dbo.invoices WHERE invoice_id=@invoice_id);
        IF @insurance>0
            UPDATE dbo.invoices SET insurance_amount=0 WHERE invoice_id=@invoice_id;
        DELETE FROM dbo.invoice_items
        WHERE invoice_id=@invoice_id AND item_type IN ('SERVICE','MEDICINE');

        INSERT dbo.invoice_items
            (invoice_id,item_type,encounter_service_id,item_code_snapshot,item_name_snapshot,
             quantity,unit_price,discount_amount,tax_rate_percent)
        SELECT @invoice_id,'SERVICE',es.encounter_service_id,es.service_code_snapshot,
               es.service_name_snapshot,es.quantity,es.unit_price_snapshot,es.discount_amount,0
        FROM dbo.encounter_services es
        WHERE es.encounter_id=@encounter_id AND es.status='COMPLETED';

        INSERT dbo.invoice_items
            (invoice_id,item_type,dispensation_item_id,item_code_snapshot,item_name_snapshot,
             quantity,unit_price,discount_amount,tax_rate_percent)
        SELECT @invoice_id,'MEDICINE',di.dispensation_item_id,m.medicine_code,
               pi.medicine_name_snapshot,di.quantity,di.unit_price_snapshot,0,0
        FROM dbo.dispensation_items di
        JOIN dbo.prescription_items pi ON pi.prescription_item_id=di.prescription_item_id
        JOIN dbo.prescriptions p ON p.prescription_id=pi.prescription_id
        JOIN dbo.medicines m ON m.medicine_id=pi.medicine_id
        WHERE p.encounter_id=@encounter_id
          AND NOT EXISTS (SELECT 1 FROM dbo.dispensation_item_reversals r
                          WHERE r.dispensation_item_id=di.dispensation_item_id);

        IF @insurance>0
        BEGIN
            IF @insurance>(SELECT total_amount FROM dbo.invoices WHERE invoice_id=@invoice_id)
                THROW 53431,N'Phần bảo hiểm lớn hơn tổng tiền sau khi đồng bộ; điều chỉnh phần bảo hiểm trước.',1;
            UPDATE dbo.invoices SET insurance_amount=@insurance,updated_at_utc=SYSUTCDATETIME() WHERE invoice_id=@invoice_id;
        END;

        DECLARE @entity_id varchar(100)=(SELECT CONVERT(varchar(36),public_id) FROM dbo.invoices WHERE invoice_id=@invoice_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'INVOICE_ITEMS_SYNCHRONIZED',
             'INVOICE',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO
CREATE OR ALTER PROCEDURE dbo.sp_issue_invoice
    @actor_user_id bigint,
    @invoice_id bigint,
    @due_at_utc datetime2(3)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint,@encounter_id bigint;
    SELECT @branch_id=branch_id,@encounter_id=encounter_id
    FROM dbo.invoices WHERE invoice_id=@invoice_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'BILLING_MANAGE',@branch_id;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @billing_lock_result int,
                @billing_lock_resource nvarchar(255)=CONCAT(N'encounter-billing:',@encounter_id);
        EXEC @billing_lock_result=sys.sp_getapplock @Resource=@billing_lock_resource,
             @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @billing_lock_result<0 THROW 53428,N'Không thể khóa nguồn tính tiền của lượt khám.',1;

        DECLARE @status varchar(20),@payable decimal(19,2),
                @encounter_status varchar(20),@invoice_public_id uniqueidentifier;
        SELECT @status=i.status,@payable=i.patient_payable_amount,@encounter_id=i.encounter_id,
               @encounter_status=e.status,@invoice_public_id=i.public_id
        FROM dbo.invoices i WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.encounters e WITH (UPDLOCK,HOLDLOCK) ON e.encounter_id=i.encounter_id
        WHERE i.invoice_id=@invoice_id;
        IF @status IN ('ISSUED','PARTIALLY_PAID','PAID') BEGIN COMMIT TRANSACTION; RETURN; END;
        IF @status<>'DRAFT' THROW 53405,N'Chỉ phát hành hóa đơn DRAFT.',1;
        IF @encounter_status NOT IN ('COMPLETED','SIGNED')
            THROW 53424,N'Chỉ phát hành khi lượt khám đã hoàn tất hoặc ký.',1;
        IF EXISTS (SELECT 1 FROM dbo.encounter_services WITH (UPDLOCK,HOLDLOCK)
                   WHERE encounter_id=@encounter_id AND status NOT IN ('COMPLETED','CANCELLED'))
            THROW 53425,N'Lượt khám còn dịch vụ chưa hoàn tất.',1;
        IF EXISTS (SELECT 1 FROM dbo.prescriptions WITH (UPDLOCK,HOLDLOCK)
                   WHERE encounter_id=@encounter_id AND status='DRAFT')
            THROW 53426,N'Lượt khám còn đơn thuốc nháp.',1;
        IF EXISTS (SELECT 1 FROM dbo.dispensations d WITH (UPDLOCK,HOLDLOCK)
                   JOIN dbo.prescriptions p ON p.prescription_id=d.prescription_id
                   WHERE p.encounter_id=@encounter_id AND d.status='DRAFT')
            THROW 53427,N'Lượt khám còn phiên cấp thuốc nháp.',1;

        /* Synchronize every billable source while the encounter and invoice are locked. */
        /* Xóa dòng làm tổng tiền tạm về 0, vi phạm CK_invoices_amounts nếu còn phần bảo hiểm.
           Gỡ phần bảo hiểm trong lúc dựng lại dòng rồi khôi phục đúng số cũ trong cùng transaction. */
        DECLARE @insurance decimal(19,2)=(SELECT insurance_amount FROM dbo.invoices WHERE invoice_id=@invoice_id);
        IF @insurance>0
            UPDATE dbo.invoices SET insurance_amount=0 WHERE invoice_id=@invoice_id;
        DELETE FROM dbo.invoice_items
        WHERE invoice_id=@invoice_id AND item_type IN ('SERVICE','MEDICINE');
        INSERT dbo.invoice_items
            (invoice_id,item_type,encounter_service_id,item_code_snapshot,item_name_snapshot,
             quantity,unit_price,discount_amount,tax_rate_percent)
        SELECT @invoice_id,'SERVICE',es.encounter_service_id,es.service_code_snapshot,
               es.service_name_snapshot,es.quantity,es.unit_price_snapshot,es.discount_amount,0
        FROM dbo.encounter_services es WITH (HOLDLOCK)
        WHERE es.encounter_id=@encounter_id AND es.status='COMPLETED';
        INSERT dbo.invoice_items
            (invoice_id,item_type,dispensation_item_id,item_code_snapshot,item_name_snapshot,
             quantity,unit_price,discount_amount,tax_rate_percent)
        SELECT @invoice_id,'MEDICINE',di.dispensation_item_id,m.medicine_code,
               pi.medicine_name_snapshot,di.quantity,di.unit_price_snapshot,0,0
        FROM dbo.dispensation_items di WITH (HOLDLOCK)
        JOIN dbo.prescription_items pi ON pi.prescription_item_id=di.prescription_item_id
        JOIN dbo.prescriptions p ON p.prescription_id=pi.prescription_id
        JOIN dbo.medicines m ON m.medicine_id=pi.medicine_id
        WHERE p.encounter_id=@encounter_id
          AND NOT EXISTS (SELECT 1 FROM dbo.dispensation_item_reversals r WITH (HOLDLOCK)
                          WHERE r.dispensation_item_id=di.dispensation_item_id);
        IF EXISTS
        (
            SELECT 1
            FROM dbo.encounter_services es WITH (UPDLOCK,HOLDLOCK)
            WHERE es.encounter_id=@encounter_id AND es.status='COMPLETED'
              AND NOT EXISTS
              (
                  SELECT 1 FROM dbo.invoice_items ii WITH (UPDLOCK,HOLDLOCK)
                  WHERE ii.invoice_id=@invoice_id
                    AND ii.encounter_service_id=es.encounter_service_id
              )
        ) OR EXISTS
        (
            SELECT 1
            FROM dbo.dispensation_items di WITH (UPDLOCK,HOLDLOCK)
            JOIN dbo.prescription_items pi ON pi.prescription_item_id=di.prescription_item_id
            JOIN dbo.prescriptions p ON p.prescription_id=pi.prescription_id
            WHERE p.encounter_id=@encounter_id
              AND NOT EXISTS
              (
                  SELECT 1 FROM dbo.dispensation_item_reversals r WITH (UPDLOCK,HOLDLOCK)
                  WHERE r.dispensation_item_id=di.dispensation_item_id
              )
              AND NOT EXISTS
              (
                  SELECT 1 FROM dbo.invoice_items ii WITH (UPDLOCK,HOLDLOCK)
                  WHERE ii.invoice_id=@invoice_id
                    AND ii.dispensation_item_id=di.dispensation_item_id
              )
        )
            THROW 53429,N'Nguồn tính tiền vừa thay đổi; chưa thể phát hành hóa đơn.',1;
        IF NOT EXISTS (SELECT 1 FROM dbo.invoice_items WITH (UPDLOCK,HOLDLOCK) WHERE invoice_id=@invoice_id)
            THROW 53406,N'Không thể phát hành hóa đơn rỗng.',1;
        IF @insurance>0
        BEGIN
            IF @insurance>(SELECT total_amount FROM dbo.invoices WHERE invoice_id=@invoice_id)
                THROW 53431,N'Phần bảo hiểm lớn hơn tổng tiền sau khi đồng bộ; điều chỉnh phần bảo hiểm trước.',1;
            UPDATE dbo.invoices SET insurance_amount=@insurance,updated_at_utc=SYSUTCDATETIME() WHERE invoice_id=@invoice_id;
        END;
        SELECT @payable=patient_payable_amount FROM dbo.invoices WHERE invoice_id=@invoice_id;
        IF @payable<0 THROW 53407,N'Số bệnh nhân phải trả không hợp lệ.',1;
        DECLARE @prepaid decimal(19,2)=0;
        SELECT @prepaid=COALESCE(SUM(p.amount-COALESCE(refunds.refunded,0)),0)
        FROM dbo.registration_prepayments rp WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.payments p ON p.payment_id=rp.payment_id AND p.status='SUCCEEDED'
        OUTER APPLY (SELECT SUM(pr.amount) AS refunded
            FROM dbo.registration_refunds rr JOIN dbo.payment_refunds pr
                ON pr.payment_refund_id=rr.payment_refund_id AND pr.status='SUCCEEDED'
            WHERE rr.registration_prepayment_id=rp.registration_prepayment_id) refunds
        WHERE rp.encounter_id=@encounter_id AND rp.applied_invoice_id IS NULL;
        SELECT @prepaid=@prepaid+COALESCE(SUM(p.amount),0)
        FROM dbo.encounter_service_prepayments esp WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.encounter_services es ON es.encounter_service_id=esp.encounter_service_id
        JOIN dbo.payments p ON p.payment_id=esp.payment_id AND p.status='SUCCEEDED'
        WHERE es.encounter_id=@encounter_id AND esp.applied_invoice_id IS NULL;
        SELECT @prepaid=@prepaid+COALESCE(SUM(p.amount-COALESCE(refunds.amount,0)),0)
        FROM dbo.dispensation_prepayments dp WITH(UPDLOCK,HOLDLOCK)
        JOIN dbo.dispensations d ON d.dispensation_id=dp.dispensation_id
        JOIN dbo.prescriptions rx ON rx.prescription_id=d.prescription_id
        JOIN dbo.payments p ON p.payment_id=dp.payment_id AND p.status='SUCCEEDED'
        OUTER APPLY(SELECT SUM(pr.amount) AS amount FROM dbo.payment_refunds pr
          WHERE pr.payment_id=p.payment_id AND pr.status='SUCCEEDED') refunds
        WHERE rx.encounter_id=@encounter_id AND dp.applied_invoice_id IS NULL;
        IF @prepaid>@payable THROW 53430,N'Tiền khám đã thu vượt tiền phải trả; cần hoàn phần dư trước khi phát hành.',1;
        INSERT dbo.payment_allocations(payment_id,invoice_id,allocated_amount)
        SELECT rp.payment_id,@invoice_id,p.amount-COALESCE(refunds.refunded,0)
        FROM dbo.registration_prepayments rp
        JOIN dbo.payments p ON p.payment_id=rp.payment_id AND p.status='SUCCEEDED'
        OUTER APPLY (SELECT SUM(pr.amount) AS refunded
            FROM dbo.registration_refunds rr JOIN dbo.payment_refunds pr
                ON pr.payment_refund_id=rr.payment_refund_id AND pr.status='SUCCEEDED'
            WHERE rr.registration_prepayment_id=rp.registration_prepayment_id) refunds
        WHERE rp.encounter_id=@encounter_id AND rp.applied_invoice_id IS NULL
          AND p.amount>COALESCE(refunds.refunded,0);
        INSERT dbo.payment_allocations(payment_id,invoice_id,allocated_amount)
        SELECT esp.payment_id,@invoice_id,p.amount
        FROM dbo.encounter_service_prepayments esp
        JOIN dbo.encounter_services es ON es.encounter_service_id=esp.encounter_service_id
        JOIN dbo.payments p ON p.payment_id=esp.payment_id AND p.status='SUCCEEDED'
        WHERE es.encounter_id=@encounter_id AND esp.applied_invoice_id IS NULL;
        INSERT dbo.payment_allocations(payment_id,invoice_id,allocated_amount)
        SELECT dp.payment_id,@invoice_id,p.amount-COALESCE(refunds.amount,0)
        FROM dbo.dispensation_prepayments dp JOIN dbo.dispensations d ON d.dispensation_id=dp.dispensation_id
        JOIN dbo.prescriptions rx ON rx.prescription_id=d.prescription_id
        JOIN dbo.payments p ON p.payment_id=dp.payment_id AND p.status='SUCCEEDED'
        OUTER APPLY(SELECT SUM(pr.amount) AS amount FROM dbo.payment_refunds pr
          WHERE pr.payment_id=p.payment_id AND pr.status='SUCCEEDED') refunds
        WHERE rx.encounter_id=@encounter_id AND dp.applied_invoice_id IS NULL AND p.amount>COALESCE(refunds.amount,0);
        UPDATE dp SET applied_invoice_id=@invoice_id FROM dbo.dispensation_prepayments dp
        JOIN dbo.dispensations d ON d.dispensation_id=dp.dispensation_id
        JOIN dbo.prescriptions rx ON rx.prescription_id=d.prescription_id
        WHERE rx.encounter_id=@encounter_id AND dp.applied_invoice_id IS NULL;
        UPDATE dbo.registration_prepayments SET applied_invoice_id=@invoice_id
        WHERE encounter_id=@encounter_id AND applied_invoice_id IS NULL;
        UPDATE esp SET applied_invoice_id=@invoice_id
        FROM dbo.encounter_service_prepayments esp
        JOIN dbo.encounter_services es ON es.encounter_service_id=esp.encounter_service_id
        WHERE es.encounter_id=@encounter_id AND esp.applied_invoice_id IS NULL;
        UPDATE dbo.invoices
           SET status=CASE WHEN @payable=@prepaid THEN 'PAID'
                           WHEN @prepaid>0 THEN 'PARTIALLY_PAID' ELSE 'ISSUED' END,
               issued_at_utc=SYSUTCDATETIME(),due_at_utc=COALESCE(@due_at_utc,SYSUTCDATETIME()),
               updated_at_utc=SYSUTCDATETIME()
         WHERE invoice_id=@invoice_id;
        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        VALUES('INVOICE',CONVERT(varchar(36),@invoice_public_id),'INVOICE_ISSUED',
          CONCAT(N'{"invoicePublicId":"',CONVERT(varchar(36),@invoice_public_id),
            N'","encounterPublicId":"',(SELECT CONVERT(varchar(36),public_id) FROM dbo.encounters WHERE encounter_id=@encounter_id),N'"}'));
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@invoice_public_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'INVOICE_ISSUED','INVOICE',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO
CREATE OR ALTER PROCEDURE dbo.sp_reverse_dispensation_item
    @actor_user_id bigint,
    @dispensation_item_id bigint,
    @return_location_id bigint,
    @disposition varchar(20),
    @reason nvarchar(500),
    @sellable_inspection_confirmed bit=0,
    @reversal_movement_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @disposition NOT IN ('SELLABLE','QUARANTINE','DESTROY')
        THROW 53337,N'Phân loại hàng trả không hợp lệ.',1;
    IF NULLIF(LTRIM(RTRIM(@reason)),N'') IS NULL THROW 53338,N'Bắt buộc nhập lý do đảo cấp phát.',1;
    IF @disposition='SELLABLE' AND COALESCE(@sellable_inspection_confirmed,0)<>1
        THROW 53352,N'Hoàn về kho bán yêu cầu xác nhận kiểm tra chất lượng hàng trả.',1;
    IF @disposition<>'SELLABLE' AND COALESCE(@sellable_inspection_confirmed,0)<>0
        THROW 53352,N'Xác nhận kiểm tra kho bán chỉ hợp lệ với phân loại SELLABLE.',1;

    DECLARE @branch_id bigint,@billing_encounter_id bigint;
    SELECT @branch_id=d.branch_id,@billing_encounter_id=p.encounter_id
    FROM dbo.dispensation_items di
    JOIN dbo.dispensations d ON d.dispensation_id=di.dispensation_id
    JOIN dbo.prescriptions p ON p.prescription_id=d.prescription_id
    WHERE di.dispensation_item_id=@dispensation_item_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'PHARMACY_DISPENSE',@branch_id;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @billing_lock_result int,
                @billing_lock_resource nvarchar(255)=CONCAT(N'encounter-billing:',@billing_encounter_id);
        EXEC @billing_lock_result=sys.sp_getapplock @Resource=@billing_lock_resource,
             @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @billing_lock_result<0 THROW 53355,N'Không thể khóa nguồn tính tiền của lượt khám.',1;

        DECLARE @dispensation_id bigint,@prescription_item_id bigint,@batch_id bigint,
                @quantity decimal(18,3),@prescription_id bigint,@source_movement_id bigint,
                @batch_status varchar(20),@batch_expiry date,@business_date date;
        SELECT @dispensation_id=di.dispensation_id,@prescription_item_id=di.prescription_item_id,
               @batch_id=di.medicine_batch_id,@quantity=di.quantity,@prescription_id=d.prescription_id
        FROM dbo.dispensation_items di WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.dispensations d ON d.dispensation_id=di.dispensation_id
        WHERE di.dispensation_item_id=@dispensation_item_id;
        IF @dispensation_id IS NULL THROW 53339,N'Dòng cấp phát không tồn tại.',1;
        IF EXISTS (SELECT 1 FROM dbo.dispensation_item_reversals WITH (UPDLOCK,HOLDLOCK)
                   WHERE dispensation_item_id=@dispensation_item_id)
            THROW 53340,N'Dòng cấp phát đã được đảo.',1;
        SELECT @source_movement_id=inventory_movement_id
        FROM dbo.inventory_movements WITH (UPDLOCK,HOLDLOCK)
        WHERE dispensation_item_id=@dispensation_item_id AND movement_type='DISPENSE';
        IF @source_movement_id IS NULL THROW 53341,N'Không tìm thấy bút toán cấp thuốc gốc.',1;
        SELECT @batch_status=status,@batch_expiry=expiry_date
        FROM dbo.medicine_batches WITH (UPDLOCK,HOLDLOCK) WHERE medicine_batch_id=@batch_id;
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        IF @disposition='SELLABLE' AND (@batch_status<>'AVAILABLE' OR @batch_expiry<=@business_date)
            THROW 53353,N'Lô không còn đủ điều kiện bán; hàng trả phải vào khu cách ly.',1;
        IF NOT EXISTS (SELECT 1 FROM dbo.inventory_locations WHERE inventory_location_id=@return_location_id
                       AND branch_id=@branch_id AND is_active=1
                       AND ((@disposition='QUARANTINE' AND location_type='QUARANTINE')
                            OR (@disposition='SELLABLE' AND location_type<>'QUARANTINE')
                            OR @disposition='DESTROY'))
            THROW 53342,N'Vị trí nhận hàng trả không phù hợp chi nhánh/phân loại.',1;
        IF @disposition='DESTROY'
            THROW 53343,N'Hàng tiêu hủy không nhập lại tồn; hãy dùng quy trình hủy có chứng từ riêng.',1;
        IF EXISTS
        (
            SELECT 1 FROM dbo.invoice_items ii JOIN dbo.invoices i ON i.invoice_id=ii.invoice_id
            WHERE ii.dispensation_item_id=@dispensation_item_id AND i.status<>'DRAFT'
        ) THROW 53344,N'Không thể đảo vì dòng thuốc nằm trên hóa đơn đã phát hành.',1;

        IF EXISTS
        (
            SELECT 1 FROM dbo.invoice_items ii JOIN dbo.invoices i WITH (UPDLOCK,HOLDLOCK) ON i.invoice_id=ii.invoice_id
            WHERE ii.dispensation_item_id=@dispensation_item_id AND i.status='DRAFT'
              AND i.insurance_amount>0 AND i.insurance_amount>i.total_amount-ii.line_total
        ) THROW 53432,N'Phần bảo hiểm trên hóa đơn nháp lớn hơn tổng tiền sau khi trả thuốc; thu ngân cần giảm phần bảo hiểm trước.',1;

        DECLARE @balance_after decimal(18,3);
        UPDATE dbo.inventory_balances WITH (UPDLOCK,HOLDLOCK)
           SET quantity_on_hand=quantity_on_hand+@quantity,last_movement_at_utc=SYSUTCDATETIME(),
               @balance_after=quantity_on_hand+@quantity
         WHERE inventory_location_id=@return_location_id AND medicine_batch_id=@batch_id;
        IF @@ROWCOUNT=0
        BEGIN
            SET @balance_after=@quantity;
            INSERT dbo.inventory_balances
                (inventory_location_id,medicine_batch_id,quantity_on_hand,quantity_reserved,last_movement_at_utc)
            VALUES (@return_location_id,@batch_id,@quantity,0,SYSUTCDATETIME());
        END;
        INSERT dbo.inventory_movements
            (inventory_location_id,medicine_batch_id,movement_type,quantity_delta,balance_after,
             reference_type,reference_id,reverses_movement_id,reason,performed_by_user_id,request_id)
        VALUES
            (@return_location_id,@batch_id,'REVERSAL',@quantity,@balance_after,
             'DISPENSATION_REVERSAL',@dispensation_item_id,@source_movement_id,@reason,@actor_user_id,
             TRY_CONVERT(uniqueidentifier,SESSION_CONTEXT(N'request_id')));
        SET @reversal_movement_id=SCOPE_IDENTITY();
        INSERT dbo.dispensation_item_reversals
            (dispensation_item_id,reversal_movement_id,return_location_id,disposition,reason,
             sellable_inspection_confirmed,reversed_by_user_id)
        VALUES
            (@dispensation_item_id,@reversal_movement_id,@return_location_id,@disposition,@reason,
             @sellable_inspection_confirmed,@actor_user_id);
        UPDATE dbo.prescription_items SET dispensed_quantity=dispensed_quantity-@quantity
        WHERE prescription_item_id=@prescription_item_id AND dispensed_quantity>=@quantity;
        IF @@ROWCOUNT=0 THROW 53345,N'Lượng đã cấp không đủ để đảo; dữ liệu cần đối soát.',1;
        DELETE ii FROM dbo.invoice_items ii JOIN dbo.invoices i ON i.invoice_id=ii.invoice_id
        WHERE ii.dispensation_item_id=@dispensation_item_id AND i.status='DRAFT';
        IF NOT EXISTS (SELECT 1 FROM dbo.prescription_items
                       WHERE prescription_id=@prescription_id AND dispensed_quantity>0)
            UPDATE dbo.prescriptions SET status='ISSUED',updated_at_utc=SYSUTCDATETIME()
            WHERE prescription_id=@prescription_id AND status<>'EXPIRED';
        ELSE IF EXISTS (SELECT 1 FROM dbo.prescription_items
                        WHERE prescription_id=@prescription_id AND dispensed_quantity<prescribed_quantity)
            UPDATE dbo.prescriptions SET status='PARTIALLY_DISPENSED',updated_at_utc=SYSUTCDATETIME()
            WHERE prescription_id=@prescription_id AND status<>'EXPIRED';

        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@dispensation_item_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"reversal_movement_id":',@reversal_movement_id,
                                                 N',"disposition":"',@disposition,
                                                 N'","sellableInspectionConfirmed":',
                                                 CASE WHEN @sellable_inspection_confirmed=1 THEN N'true' ELSE N'false' END,N'}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'DISPENSATION_ITEM_REVERSED',
             'DISPENSATION_ITEM',@entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO
CREATE OR ALTER PROCEDURE dbo.sp_open_dispensation
    @actor_user_id bigint,
    @prescription_id bigint,
    @inventory_location_id bigint,
    @dispensation_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint,@billing_encounter_id bigint;
    SELECT @branch_id=branch_id,@billing_encounter_id=encounter_id
    FROM dbo.prescriptions WHERE prescription_id=@prescription_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'PHARMACY_DISPENSE',@branch_id;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @billing_lock_result int,
                @billing_lock_resource nvarchar(255)=CONCAT(N'encounter-billing:',@billing_encounter_id);
        EXEC @billing_lock_result=sys.sp_getapplock @Resource=@billing_lock_resource,
             @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @billing_lock_result<0 THROW 53355,N'Không thể khóa nguồn tính tiền của lượt khám.',1;
        IF EXISTS (SELECT 1 FROM dbo.invoices WITH (UPDLOCK,HOLDLOCK)
                   WHERE encounter_id=@billing_encounter_id AND is_active_invoice=1 AND status<>'DRAFT')
            THROW 53354,N'Hóa đơn đã phát hành; không thể mở thêm phiên cấp thuốc.',1;
        IF EXISTS (SELECT 1 FROM dbo.encounters WITH (UPDLOCK,HOLDLOCK)
                   WHERE encounter_id=@billing_encounter_id AND status='CANCELLED')
            THROW 53356,N'Lượt khám đã hủy; không được cấp thuốc theo đơn này.',1;

        DECLARE @status varchar(30),@valid_until date,@business_date date;
        SELECT @status=status,@valid_until=valid_until
        FROM dbo.prescriptions WITH (UPDLOCK,HOLDLOCK) WHERE prescription_id=@prescription_id;
        IF @status NOT IN ('ISSUED','PARTIALLY_DISPENSED')
            THROW 53320,N'Đơn thuốc không ở trạng thái có thể cấp.',1;
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        IF @valid_until<@business_date THROW 53321,N'Đơn thuốc đã hết hạn.',1;
        IF NOT EXISTS (SELECT 1 FROM dbo.inventory_locations WHERE inventory_location_id=@inventory_location_id
                       AND branch_id=@branch_id AND is_active=1 AND is_dispensing=1)
            THROW 53322,N'Quầy cấp thuốc không hợp lệ hoặc khác chi nhánh.',1;
        IF EXISTS (SELECT 1 FROM dbo.dispensations WITH (UPDLOCK,HOLDLOCK)
                   WHERE prescription_id=@prescription_id AND status='DRAFT')
            THROW 53323,N'Đơn thuốc đang có một phiên cấp phát mở.',1;

        DECLARE @dispensation_code varchar(40);
        EXEC dbo.sp_next_document_number @branch_id,'DISPENSATION',@business_date,'CP',@dispensation_code OUTPUT;
        INSERT dbo.dispensations
            (dispensation_code,prescription_id,branch_id,inventory_location_id,status,dispensed_by_user_id)
        VALUES
            (@dispensation_code,@prescription_id,@branch_id,@inventory_location_id,'DRAFT',@actor_user_id);
        SET @dispensation_id=SCOPE_IDENTITY();
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@dispensation_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'DISPENSATION_OPENED',
             'DISPENSATION',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO
CREATE OR ALTER PROCEDURE dbo.sp_cancel_encounter
    @actor_user_id bigint,
    @encounter_id bigint,
    @reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF LEN(LTRIM(RTRIM(COALESCE(@reason,N''))))<10
        THROW 53252,N'Lý do hủy lượt khám phải có ít nhất 10 ký tự.',1;
    DECLARE @branch_id bigint;
    SELECT @branch_id=branch_id FROM dbo.encounters WHERE encounter_id=@encounter_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CREATE',@branch_id;

    BEGIN TRY
        BEGIN TRANSACTION;
        -- Cùng khóa với nhà thuốc và thu tiền để không cấp/thu xen giữa lúc hủy lượt.
        DECLARE @billing_lock_result int,
                @billing_lock_resource nvarchar(255)=CONCAT(N'encounter-billing:',@encounter_id);
        EXEC @billing_lock_result=sys.sp_getapplock @Resource=@billing_lock_resource,
             @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @billing_lock_result<0 THROW 53282,N'Lượt khám đang được nhà thuốc hoặc thu ngân xử lý; hãy thử lại.',1;
        DECLARE @status varchar(20),@appointment_id bigint,@encounter_public_id uniqueidentifier;
        SELECT @status=status,@appointment_id=appointment_id,@encounter_public_id=public_id
        FROM dbo.encounters WITH (UPDLOCK,HOLDLOCK) WHERE encounter_id=@encounter_id;
        IF @status='CANCELLED' BEGIN COMMIT TRANSACTION; RETURN; END;
        IF @status NOT IN ('WAITING','IN_PROGRESS')
            THROW 53253,N'Chỉ hủy lượt khám WAITING hoặc IN_PROGRESS.',1;
        IF EXISTS
        (
            SELECT 1 FROM dbo.inventory_movements im
            JOIN dbo.dispensation_items di ON di.dispensation_item_id=im.dispensation_item_id
            JOIN dbo.prescription_items pi ON pi.prescription_item_id=di.prescription_item_id
            JOIN dbo.prescriptions p ON p.prescription_id=pi.prescription_id
            WHERE p.encounter_id=@encounter_id AND im.movement_type='DISPENSE'
              AND NOT EXISTS (SELECT 1 FROM dbo.inventory_movements r WHERE r.reverses_movement_id=im.inventory_movement_id)
        ) THROW 53254,N'Không thể hủy: còn thuốc đã cấp chưa đảo.',1;
        IF EXISTS
        (
            SELECT 1 FROM dbo.invoices i
            JOIN dbo.payment_allocations pa ON pa.invoice_id=i.invoice_id
            JOIN dbo.payments p ON p.payment_id=pa.payment_id AND p.status='SUCCEEDED'
            WHERE i.encounter_id=@encounter_id
        ) THROW 53255,N'Không thể hủy: lượt khám đã có thanh toán.',1;
        IF EXISTS
        (
            SELECT 1 FROM dbo.registration_prepayments rp
            JOIN dbo.payments p ON p.payment_id=rp.payment_id AND p.status='SUCCEEDED'
            OUTER APPLY (SELECT COALESCE(SUM(pr.amount),0) AS refunded
                FROM dbo.registration_refunds rr
                JOIN dbo.payment_refunds pr ON pr.payment_refund_id=rr.payment_refund_id AND pr.status='SUCCEEDED'
                WHERE rr.registration_prepayment_id=rp.registration_prepayment_id) x
            WHERE rp.encounter_id=@encounter_id AND p.amount>x.refunded
        ) THROW 53255,N'Hoàn tiền khám đã thu trước khi hủy lượt.',1;
        IF EXISTS (SELECT 1 FROM dbo.encounter_service_prepayments esp
                   JOIN dbo.encounter_services es ON es.encounter_service_id=esp.encounter_service_id
                   JOIN dbo.payments p ON p.payment_id=esp.payment_id AND p.status='SUCCEEDED'
                   WHERE es.encounter_id=@encounter_id)
            THROW 53255,N'Lượt khám có chỉ định đã thu tiền; cần xử lý hoàn tiền trước khi hủy.',1;
        IF EXISTS
        (
            SELECT 1 FROM dbo.dispensation_prepayments dp
            JOIN dbo.dispensations d ON d.dispensation_id=dp.dispensation_id
            JOIN dbo.prescriptions p ON p.prescription_id=d.prescription_id
            JOIN dbo.payments pay ON pay.payment_id=dp.payment_id AND pay.status='SUCCEEDED'
            OUTER APPLY (SELECT COALESCE(SUM(pr.amount),0) AS refunded FROM dbo.payment_refunds pr
                         WHERE pr.payment_id=pay.payment_id AND pr.status='SUCCEEDED') x
            WHERE p.encounter_id=@encounter_id AND pay.amount>x.refunded
        ) THROW 53255,N'Hoàn tiền thuốc đã thu trước khi hủy lượt.',1;

        UPDATE dbo.encounter_services
           SET status='CANCELLED',cancelled_by_user_id=@actor_user_id,
               cancelled_at_utc=SYSUTCDATETIME(),cancellation_reason=@reason
         WHERE encounter_id=@encounter_id AND status IN ('ORDERED','IN_PROGRESS');
        -- Đến đây mọi thuốc đã soạn đều đã đảo, nên phiên cấp còn mở là phiên rỗng.
        UPDATE d SET status='CANCELLED',cancelled_at_utc=SYSUTCDATETIME(),notes=@reason
        FROM dbo.dispensations d JOIN dbo.prescriptions p ON p.prescription_id=d.prescription_id
        WHERE p.encounter_id=@encounter_id AND d.status='DRAFT';
        UPDATE dbo.prescriptions
           SET status='CANCELLED',cancelled_by_user_id=@actor_user_id,
               cancelled_at_utc=SYSUTCDATETIME(),cancellation_reason=@reason,
               updated_at_utc=SYSUTCDATETIME()
         WHERE encounter_id=@encounter_id AND status IN ('DRAFT','ISSUED','PARTIALLY_DISPENSED');
        UPDATE dbo.invoices
           SET status='VOID',is_active_invoice=0,voided_at_utc=SYSUTCDATETIME(),
               voided_by_user_id=@actor_user_id,void_reason=@reason,updated_at_utc=SYSUTCDATETIME()
         WHERE encounter_id=@encounter_id AND status='DRAFT';
        UPDATE dbo.encounter_staff_assignments SET ended_at_utc=SYSUTCDATETIME()
         WHERE encounter_id=@encounter_id AND ended_at_utc IS NULL;
        UPDATE dbo.queue_tickets SET status='CANCELLED',completed_at_utc=SYSUTCDATETIME()
         WHERE encounter_id=@encounter_id AND status IN ('WAITING','CALLED','SERVING','SKIPPED');
        UPDATE dbo.appointment_slots SET walk_in_encounter_id=NULL,updated_at_utc=SYSUTCDATETIME()
         WHERE walk_in_encounter_id=@encounter_id;
        DECLARE @appointment_cancelled bit=0;
        IF @appointment_id IS NOT NULL
        BEGIN
            UPDATE dbo.appointments
               SET status='CANCELLED',occupies_slot=0,cancelled_by_user_id=@actor_user_id,
                   cancelled_at_utc=SYSUTCDATETIME(),cancellation_reason=@reason,
                   cancellation_source='STAFF',hold_expires_at_utc=NULL,updated_at_utc=SYSUTCDATETIME()
             WHERE appointment_id=@appointment_id AND status IN ('CHECKED_IN','IN_PROGRESS');
            IF @@ROWCOUNT=1 SET @appointment_cancelled=1;
        END;
        UPDATE dbo.encounters
           SET status='CANCELLED',occupies_appointment=0,is_in_progress=0,
               cancelled_at_utc=SYSUTCDATETIME(),cancelled_by_user_id=@actor_user_id,
               cancellation_reason=@reason,updated_at_utc=SYSUTCDATETIME()
         WHERE encounter_id=@encounter_id;

        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        VALUES('ENCOUNTER',CONVERT(varchar(36),@encounter_public_id),'ENCOUNTER_CANCELLED',
          CONCAT(N'{"encounterPublicId":"',CONVERT(varchar(36),@encounter_public_id),N'"}'));
        IF @appointment_cancelled=1
        BEGIN
            DECLARE @appointment_public_id uniqueidentifier=(SELECT public_id FROM dbo.appointments WHERE appointment_id=@appointment_id);
            INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
            VALUES('APPOINTMENT',CONVERT(varchar(36),@appointment_public_id),'APPOINTMENT_CANCELLED',
              CONCAT(N'{"appointmentPublicId":"',CONVERT(varchar(36),@appointment_public_id),N'"}'));
        END;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@encounter_public_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"reason":"',STRING_ESCAPE(@reason,'json'),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'ENCOUNTER_CANCELLED',
             'ENCOUNTER',@entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO
