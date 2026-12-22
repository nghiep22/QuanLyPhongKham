SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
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
                   OUTER APPLY (SELECT SUM(pr.amount) AS amount FROM dbo.payment_refunds pr
            WHERE pr.payment_id=p.payment_id AND pr.status='SUCCEEDED') service_refunds
                   WHERE es.encounter_id=@encounter_id AND p.amount>COALESCE(service_refunds.amount,0))
            THROW 53255,N'Lượt khám có chỉ định đã thu tiền; cần hủy chỉ định và hoàn tiền trước khi hủy lượt.',1;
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
        SELECT @prepaid=@prepaid+COALESCE(SUM(p.amount-COALESCE(service_refunds.amount,0)),0)
        FROM dbo.encounter_service_prepayments esp WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.encounter_services es ON es.encounter_service_id=esp.encounter_service_id
        JOIN dbo.payments p ON p.payment_id=esp.payment_id AND p.status='SUCCEEDED'
        OUTER APPLY (SELECT SUM(pr.amount) AS amount FROM dbo.payment_refunds pr
            WHERE pr.payment_id=p.payment_id AND pr.status='SUCCEEDED') service_refunds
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
        SELECT esp.payment_id,@invoice_id,p.amount-COALESCE(service_refunds.amount,0)
        FROM dbo.encounter_service_prepayments esp
        JOIN dbo.encounter_services es ON es.encounter_service_id=esp.encounter_service_id
        JOIN dbo.payments p ON p.payment_id=esp.payment_id AND p.status='SUCCEEDED'
        OUTER APPLY (SELECT SUM(pr.amount) AS amount FROM dbo.payment_refunds pr
            WHERE pr.payment_id=p.payment_id AND pr.status='SUCCEEDED') service_refunds
        WHERE es.encounter_id=@encounter_id AND esp.applied_invoice_id IS NULL
          AND p.amount>COALESCE(service_refunds.amount,0);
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
CREATE OR ALTER PROCEDURE dbo.sp_clinic_get_invoice
    @actor_user_id bigint,@invoice_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @invoice_id bigint,@branch_id bigint;
    SELECT @invoice_id=invoice_id,@branch_id=branch_id FROM dbo.invoices WHERE public_id=@invoice_public_id;
    IF @invoice_id IS NULL THROW 54002,N'Hóa đơn không tồn tại.',1;
    EXEC dbo.sp_assert_actor @actor_user_id;
    IF NOT EXISTS (SELECT 1 FROM dbo.v_clinic_principal_v1 p WHERE p.user_id=@actor_user_id
       AND p.permission_code IN ('BILLING_MANAGE','PAYMENT_COLLECT','PAYMENT_REFUND')
       AND (p.role_branch_id IS NULL OR p.role_branch_id=@branch_id))
        THROW 51002,N'Không có quyền đọc hóa đơn tại chi nhánh.',1;

    SELECT CONVERT(varchar(36),i.public_id) AS publicId,i.invoice_number AS number,i.status,
           CONVERT(varchar(36),e.public_id) AS encounterPublicId,e.encounter_code AS encounterCode,
           CONVERT(varchar(36),pat.public_id) AS patientPublicId,pat.patient_code AS patientCode,
           pat.full_name AS patientName,CONVERT(varchar(36),old.public_id) AS supersedesInvoicePublicId,
           'VND' AS currency,CONVERT(varchar(30),i.subtotal_amount) AS subtotalAmount,
           CONVERT(varchar(30),i.discount_amount) AS discountAmount,
           CONVERT(varchar(30),i.tax_amount) AS taxAmount,
           CONVERT(varchar(30),i.total_amount) AS totalAmount,
           CONVERT(varchar(30),i.insurance_amount) AS insuranceAmount,
           CONVERT(varchar(30),i.patient_payable_amount) AS patientPayableAmount,
           CONVERT(varchar(30),bal.paid_amount) AS paidAmount,
           CONVERT(varchar(30),bal.refunded_amount) AS refundedAmount,
           CONVERT(varchar(30),bal.balance_due) AS balanceDue,
           CONVERT(varchar(30),CASE WHEN i.status='DRAFT' THEN prepaid.amount ELSE 0 END) AS unappliedPrepaymentAmount,
           CONVERT(varchar(30),CASE WHEN i.status='DRAFT' THEN
               CASE WHEN bal.balance_due>prepaid.amount THEN bal.balance_due-prepaid.amount ELSE 0 END
               ELSE bal.balance_due END) AS estimatedBalanceDue,
           i.issued_at_utc AS issuedAtUtc,i.due_at_utc AS dueAtUtc,i.voided_at_utc AS voidedAtUtc,
           i.void_reason AS voidReason,i.created_at_utc AS createdAtUtc
    FROM dbo.invoices i JOIN dbo.encounters e ON e.encounter_id=i.encounter_id
    JOIN dbo.patients pat ON pat.patient_id=i.patient_id
    JOIN dbo.v_invoice_balances bal ON bal.invoice_id=i.invoice_id
    LEFT JOIN dbo.invoices old ON old.invoice_id=i.supersedes_invoice_id
    OUTER APPLY (SELECT COALESCE(SUM(funds.amount),0) AS amount FROM (
        SELECT p.amount-COALESCE(refunds.amount,0) AS amount
        FROM dbo.registration_prepayments rp JOIN dbo.payments p ON p.payment_id=rp.payment_id AND p.status='SUCCEEDED'
        OUTER APPLY (SELECT SUM(pr.amount) AS amount FROM dbo.registration_refunds rr
            JOIN dbo.payment_refunds pr ON pr.payment_refund_id=rr.payment_refund_id AND pr.status='SUCCEEDED'
            WHERE rr.registration_prepayment_id=rp.registration_prepayment_id) refunds
        WHERE rp.encounter_id=i.encounter_id AND rp.applied_invoice_id IS NULL
        UNION ALL
        SELECT p.amount-COALESCE(service_refunds.amount,0) FROM dbo.encounter_service_prepayments esp
        JOIN dbo.encounter_services es ON es.encounter_service_id=esp.encounter_service_id
        JOIN dbo.payments p ON p.payment_id=esp.payment_id AND p.status='SUCCEEDED'
        OUTER APPLY (SELECT SUM(pr.amount) AS amount FROM dbo.payment_refunds pr
            WHERE pr.payment_id=p.payment_id AND pr.status='SUCCEEDED') service_refunds
        WHERE es.encounter_id=i.encounter_id AND esp.applied_invoice_id IS NULL
        UNION ALL
        SELECT p.amount-COALESCE(refunds.amount,0)
        FROM dbo.dispensation_prepayments dp JOIN dbo.dispensations d ON d.dispensation_id=dp.dispensation_id
        JOIN dbo.prescriptions rx ON rx.prescription_id=d.prescription_id
        JOIN dbo.payments p ON p.payment_id=dp.payment_id AND p.status='SUCCEEDED'
        OUTER APPLY(SELECT SUM(pr.amount) AS amount FROM dbo.payment_refunds pr
          WHERE pr.payment_id=p.payment_id AND pr.status='SUCCEEDED') refunds
        WHERE rx.encounter_id=i.encounter_id AND dp.applied_invoice_id IS NULL
    ) funds) prepaid
    WHERE i.invoice_id=@invoice_id;

    SELECT CONVERT(varchar(36),ii.public_id) AS publicId,ii.item_type AS type,
           ii.item_code_snapshot AS code,ii.item_name_snapshot AS name,
           CONVERT(varchar(30),ii.quantity) AS quantity,CONVERT(varchar(30),ii.unit_price) AS unitPrice,
           CONVERT(varchar(30),ii.discount_amount) AS discountAmount,
           CONVERT(varchar(30),ii.tax_rate_percent) AS taxRatePercent,
           CONVERT(varchar(30),ii.line_total) AS lineTotal
    FROM dbo.invoice_items ii WHERE ii.invoice_id=@invoice_id ORDER BY ii.invoice_item_id;

    SELECT CONVERT(varchar(36),pa.public_id) AS publicId,
           CONVERT(varchar(36),p.public_id) AS paymentPublicId,p.payment_number AS number,
           CONVERT(varchar(30),pa.allocated_amount) AS amount,p.payment_method AS method,p.status,
           p.external_transaction_id AS externalTransactionId,p.paid_at_utc AS paidAtUtc,
           CONVERT(varchar(30),pa.allocated_amount-COALESCE(r.refunded,0)) AS refundableAmount
    FROM dbo.payment_allocations pa JOIN dbo.payments p ON p.payment_id=pa.payment_id
    OUTER APPLY (SELECT SUM(ra.refunded_amount) AS refunded
      FROM dbo.refund_allocations ra JOIN dbo.payment_refunds pr ON pr.payment_refund_id=ra.payment_refund_id
       AND pr.status='SUCCEEDED' WHERE ra.payment_allocation_id=pa.payment_allocation_id) r
    WHERE pa.invoice_id=@invoice_id ORDER BY pa.payment_allocation_id;

    SELECT CONVERT(varchar(36),pr.public_id) AS publicId,
           CONVERT(varchar(36),ra.public_id) AS allocationPublicId,
           CONVERT(varchar(36),pa.public_id) AS paymentAllocationPublicId,
           pr.refund_number AS number,CONVERT(varchar(30),ra.refunded_amount) AS amount,
           pr.refund_method AS method,pr.status,pr.reason,pr.refunded_at_utc AS refundedAtUtc
    FROM dbo.refund_allocations ra JOIN dbo.payment_refunds pr ON pr.payment_refund_id=ra.payment_refund_id
    JOIN dbo.payment_allocations pa ON pa.payment_allocation_id=ra.payment_allocation_id
    WHERE pa.invoice_id=@invoice_id ORDER BY pr.refunded_at_utc,pr.payment_refund_id;
END;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_cancel_service_order
    @actor_user_id bigint,@encounter_public_id uniqueidentifier,@service_public_id uniqueidentifier,
    @expected_row_ver varbinary(8),@reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    SET @reason=TRIM(@reason);
    IF LEN(COALESCE(@reason,N''))<10 OR @expected_row_ver IS NULL
        THROW 53229,N'Lý do hủy chỉ định phải có ít nhất 10 ký tự.',1;
    DECLARE @encounter_id bigint,@branch_id bigint,@doctor_user_id bigint,@service_id bigint;
    SELECT @encounter_id=e.encounter_id,@branch_id=e.branch_id,@doctor_user_id=emp.user_id
    FROM dbo.encounters e JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id WHERE e.public_id=@encounter_public_id;
    IF @encounter_id IS NULL THROW 53802,N'Lượt khám không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    IF @doctor_user_id IS NULL OR @doctor_user_id<>@actor_user_id
        THROW 53226,N'Chỉ bác sĩ phụ trách được hủy chỉ định.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @lock int,@resource nvarchar(255)=CONCAT(N'encounter-billing:',@encounter_id);
        EXEC @lock=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @lock<0 THROW 53282,N'Lượt khám đang được nhà thuốc hoặc thu ngân xử lý; hãy thử lại.',1;
        DECLARE @status varchar(20),@type varchar(30),@encounter_status varchar(20),@row_ver binary(8);
        SELECT @service_id=es.encounter_service_id,@status=es.status,@type=es.service_type_snapshot,
               @encounter_status=e.status,@row_ver=e.row_ver
        FROM dbo.encounter_services es WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.encounters e WITH (UPDLOCK,HOLDLOCK) ON e.encounter_id=es.encounter_id
        WHERE es.public_id=@service_public_id AND es.encounter_id=@encounter_id;
        IF @service_id IS NULL THROW 53803,N'Chỉ định không thuộc lượt khám.',1;
        -- Gửi lại sau khi mất phản hồi: đã hủy thì coi như xong, không ghi audit lần hai.
        IF @status='CANCELLED' BEGIN COMMIT TRANSACTION; RETURN; END;
        IF @encounter_status<>'IN_PROGRESS' THROW 53227,N'Chỉ được hủy chỉ định khi đang khám.',1;
        IF @row_ver<>@expected_row_ver THROW 53930,N'Hồ sơ đã thay đổi. Tải lại để đối chiếu.',1;
        IF @type='CONSULTATION' OR @status NOT IN ('ORDERED','IN_PROGRESS')
           OR EXISTS (SELECT 1 FROM dbo.service_results WHERE encounter_service_id=@service_id)
            THROW 53283,N'Chỉ hủy được chỉ định chưa có kết quả; không hủy riêng công khám.',1;
        -- Dịch vụ thu cùng phí tiếp nhận không có khoản thu riêng để hoàn theo chỉ định.
        IF dbo.fn_clinic_service_payment_number(@service_id) IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM dbo.encounter_service_prepayments WHERE encounter_service_id=@service_id)
            THROW 53284,N'Dịch vụ đã thu cùng phí tiếp nhận; cần hoàn phí tiếp nhận trước.',1;
        UPDATE dbo.encounter_services
           SET status='CANCELLED',cancelled_by_user_id=@actor_user_id,
               cancelled_at_utc=SYSUTCDATETIME(),cancellation_reason=@reason
         WHERE encounter_service_id=@service_id;
        UPDATE dbo.encounters SET updated_at_utc=SYSUTCDATETIME() WHERE encounter_id=@encounter_id;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@service_public_id),
                @audit_json nvarchar(max)=CONCAT(N'{"reason":"',STRING_ESCAPE(@reason,'json'),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'SERVICE_ORDER_CANCELLED',
             'ENCOUNTER_SERVICE',@entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_service_refunds
    @actor_user_id bigint,@branch_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1);
    IF @branch_id IS NULL THROW 54001,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'PAYMENT_REFUND',@branch_id;
    -- Khoản chờ hoàn cũ nhất lên đầu; khoản đã hoàn giữ một ngày để đối chiếu.
    SELECT CONVERT(varchar(36),es.public_id) AS publicId,e.encounter_code AS encounterCode,
           pat.patient_code AS patientCode,pat.full_name AS patientName,
           es.service_code_snapshot AS serviceCode,es.service_name_snapshot AS serviceName,
           es.cancellation_reason AS cancellationReason,es.cancelled_at_utc AS cancelledAtUtc,
           p.payment_number AS paymentNumber,p.payment_method AS paymentMethod,p.paid_at_utc AS paidAtUtc,
           CONVERT(varchar(30),p.amount) AS paidAmount,CONVERT(varchar(30),p.amount-r.refunded) AS refundableAmount,
           last_refund.refund_number AS refundNumber,last_refund.refunded_at_utc AS refundedAtUtc
    FROM dbo.encounter_service_prepayments esp
    JOIN dbo.encounter_services es ON es.encounter_service_id=esp.encounter_service_id AND es.status='CANCELLED'
    JOIN dbo.encounters e ON e.encounter_id=es.encounter_id AND e.branch_id=@branch_id
    JOIN dbo.patients pat ON pat.patient_id=e.patient_id
    JOIN dbo.payments p ON p.payment_id=esp.payment_id AND p.status='SUCCEEDED'
    CROSS APPLY (SELECT COALESCE(SUM(pr.amount),0) AS refunded FROM dbo.payment_refunds pr
                 WHERE pr.payment_id=p.payment_id AND pr.status='SUCCEEDED') r
    OUTER APPLY (SELECT TOP(1) pr.refund_number,pr.refunded_at_utc FROM dbo.payment_refunds pr
                 WHERE pr.payment_id=p.payment_id AND pr.status='SUCCEEDED' ORDER BY pr.payment_refund_id DESC) last_refund
    WHERE (p.amount>r.refunded AND esp.applied_invoice_id IS NULL)
       OR (p.amount<=r.refunded AND last_refund.refunded_at_utc>=DATEADD(DAY,-1,SYSUTCDATETIME()))
    ORDER BY CASE WHEN p.amount>r.refunded THEN 0 ELSE 1 END,es.cancelled_at_utc,es.encounter_service_id;
END;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_refund_service_prepayment
    @actor_user_id bigint,@service_public_id uniqueidentifier,@amount decimal(19,2),
    @refund_method varchar(20),@external_transaction_id nvarchar(150)=NULL,@reason nvarchar(500),
    @idempotency_key uniqueidentifier,@refund_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    SET @refund_public_id=NULL;
    SELECT @external_transaction_id=NULLIF(TRIM(@external_transaction_id),N''),@reason=TRIM(@reason);
    IF @amount IS NULL OR @amount<=0 OR @idempotency_key IS NULL OR LEN(COALESCE(@reason,N''))<10
       OR @refund_method IS NULL OR @refund_method NOT IN ('CASH','CARD','BANK_TRANSFER','EWALLET','OTHER')
       OR (@refund_method<>'CASH' AND @external_transaction_id IS NULL)
        THROW 53415,N'Thông tin hoàn tiền không hợp lệ.',1;
    DECLARE @service_id bigint,@encounter_id bigint,@branch_id bigint,@payment_id bigint,@paid decimal(19,2);
    SELECT @service_id=es.encounter_service_id,@encounter_id=e.encounter_id,@branch_id=e.branch_id,
           @payment_id=p.payment_id,@paid=p.amount
    FROM dbo.encounter_services es JOIN dbo.encounters e ON e.encounter_id=es.encounter_id
    JOIN dbo.encounter_service_prepayments esp ON esp.encounter_service_id=es.encounter_service_id
    JOIN dbo.payments p ON p.payment_id=esp.payment_id AND p.status='SUCCEEDED'
    WHERE es.public_id=@service_public_id;
    IF @payment_id IS NULL THROW 54003,N'Không có khoản thu của chỉ định này.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'PAYMENT_REFUND',@branch_id;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @lock int,@resource nvarchar(255)=CONCAT(N'encounter-billing:',@encounter_id);
        EXEC @lock=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @lock<0 THROW 53419,N'Khoản thu đang được xử lý; hãy thử lại.',1;
        SELECT @refund_public_id=public_id FROM dbo.payment_refunds WITH (UPDLOCK,HOLDLOCK)
        WHERE idempotency_key=@idempotency_key;
        IF @refund_public_id IS NOT NULL
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM dbo.payment_refunds WHERE idempotency_key=@idempotency_key
                AND payment_id=@payment_id AND amount=@amount AND refund_method=@refund_method AND reason=@reason
                AND COALESCE(external_transaction_id,N'')=COALESCE(@external_transaction_id,N'')
                AND refunded_by_user_id=@actor_user_id)
                THROW 53416,N'Khóa hoàn tiền đã dùng với dữ liệu khác.',1;
            COMMIT TRANSACTION; RETURN;
        END;
        IF NOT EXISTS (SELECT 1 FROM dbo.encounter_services WITH (UPDLOCK,HOLDLOCK)
                       WHERE encounter_service_id=@service_id AND status='CANCELLED')
            THROW 53433,N'Chỉ hoàn tiền sau khi bác sĩ hủy chỉ định.',1;
        IF EXISTS (SELECT 1 FROM dbo.encounter_service_prepayments WITH (UPDLOCK,HOLDLOCK)
                   WHERE encounter_service_id=@service_id AND applied_invoice_id IS NOT NULL)
            THROW 53434,N'Khoản thu đã đối trừ vào hóa đơn; hoàn theo hóa đơn.',1;
        DECLARE @remaining decimal(19,2)=@paid-(SELECT COALESCE(SUM(amount),0) FROM dbo.payment_refunds WITH (UPDLOCK,HOLDLOCK)
                                                WHERE payment_id=@payment_id AND status='SUCCEEDED');
        IF @remaining<=0 THROW 53435,N'Khoản thu của chỉ định đã được hoàn.',1;
        -- Chỉ định đã hủy toàn bộ nên luôn hoàn hết phần còn lại.
        IF @amount<>@remaining THROW 53436,N'Số tiền hoàn phải đúng bằng số còn lại của chỉ định đã hủy.',1;
        DECLARE @business_date date,@number varchar(40);
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        EXEC dbo.sp_next_document_number @branch_id,'REFUND',@business_date,'HT',@number OUTPUT;
        INSERT dbo.payment_refunds(refund_number,payment_id,amount,refund_method,status,external_transaction_id,
            idempotency_key,reason,refunded_by_user_id)
        VALUES(@number,@payment_id,@amount,@refund_method,'SUCCEEDED',@external_transaction_id,
            @idempotency_key,@reason,@actor_user_id);
        SELECT @refund_public_id=public_id FROM dbo.payment_refunds WHERE payment_refund_id=SCOPE_IDENTITY();
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@refund_public_id),
                @audit_json nvarchar(max)=CONCAT(N'{"servicePublicId":"',CONVERT(varchar(36),@service_public_id),
                    N'","amount":"',CONVERT(varchar(30),@amount),N'","reason":"',STRING_ESCAPE(@reason,'json'),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'SERVICE_PREPAYMENT_REFUNDED',
             'PAYMENT_REFUND',@entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO
GRANT EXECUTE ON dbo.sp_clinic_cancel_service_order TO clinic_api_executor;
GRANT EXECUTE ON dbo.sp_clinic_list_service_refunds TO clinic_api_executor;
GRANT EXECUTE ON dbo.sp_clinic_refund_service_prepayment TO clinic_api_executor;
GO
