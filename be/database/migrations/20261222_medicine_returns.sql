SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
-- Thuốc bệnh nhân trả lại sau khi đã giao. Hóa đơn đã phát hành không đổi; credit_amount là phần ghi giảm.
IF OBJECT_ID(N'dbo.medicine_returns', N'U') IS NULL
    CREATE TABLE dbo.medicine_returns
    (
        medicine_return_id    bigint IDENTITY(1,1) NOT NULL,
        public_id             uniqueidentifier NOT NULL CONSTRAINT DF_medicine_returns_public_id DEFAULT NEWID(),
        dispensation_item_id  bigint NOT NULL,
        quantity              decimal(18,3) NOT NULL,
        amount                decimal(19,2) NOT NULL,
        invoice_id            bigint NULL,
        return_location_id    bigint NOT NULL,
        inventory_movement_id bigint NOT NULL,
        reason                nvarchar(500) NOT NULL,
        idempotency_key       uniqueidentifier NOT NULL,
        returned_by_user_id   bigint NOT NULL,
        returned_at_utc       datetime2(3) NOT NULL CONSTRAINT DF_medicine_returns_time DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_medicine_returns PRIMARY KEY CLUSTERED (medicine_return_id),
        CONSTRAINT UQ_medicine_returns_public_id UNIQUE (public_id),
        CONSTRAINT UQ_medicine_returns_idempotency UNIQUE (idempotency_key),
        CONSTRAINT UQ_medicine_returns_movement UNIQUE (inventory_movement_id),
        CONSTRAINT FK_medicine_returns_item FOREIGN KEY (dispensation_item_id)
            REFERENCES dbo.dispensation_items(dispensation_item_id),
        CONSTRAINT FK_medicine_returns_invoice FOREIGN KEY (invoice_id) REFERENCES dbo.invoices(invoice_id),
        CONSTRAINT FK_medicine_returns_location FOREIGN KEY (return_location_id)
            REFERENCES dbo.inventory_locations(inventory_location_id),
        CONSTRAINT FK_medicine_returns_movement FOREIGN KEY (inventory_movement_id)
            REFERENCES dbo.inventory_movements(inventory_movement_id),
        CONSTRAINT FK_medicine_returns_user FOREIGN KEY (returned_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT CK_medicine_returns_quantity CHECK (quantity > 0),
        CONSTRAINT CK_medicine_returns_amount CHECK (amount >= 0),
        INDEX IX_medicine_returns_item (dispensation_item_id),
        INDEX IX_medicine_returns_invoice (invoice_id)
    );
GO
CREATE OR ALTER TRIGGER dbo.trg_medicine_returns_append_only
ON dbo.medicine_returns
AFTER UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    THROW 52067, N'Phiếu trả thuốc là append-only.', 1;
END;
GO
CREATE OR ALTER FUNCTION dbo.fn_net_dispensed_quantity(@dispensation_item_id bigint)
RETURNS decimal(18,3)
AS
BEGIN
    -- Số lượng bệnh nhân còn giữ: đã cấp trừ các lần trả sau khi giao.
    RETURN (SELECT di.quantity FROM dbo.dispensation_items di WHERE di.dispensation_item_id=@dispensation_item_id)
         - COALESCE((SELECT SUM(mr.quantity) FROM dbo.medicine_returns mr WHERE mr.dispensation_item_id=@dispensation_item_id),0);
END;
GO
CREATE OR ALTER VIEW dbo.v_invoice_balances
AS
SELECT
    i.invoice_id,
    i.invoice_number,
    i.encounter_id,
    i.patient_id,
    i.branch_id,
    i.status,
    i.patient_payable_amount,
    CONVERT(decimal(19,2), COALESCE(pa.paid_amount, 0)) AS paid_amount,
    CONVERT(decimal(19,2), COALESCE(ra.refunded_amount, 0)) AS refunded_amount,
    CONVERT(decimal(19,2), COALESCE(cr.credit_amount, 0)) AS credit_amount,
    CONVERT(decimal(19,2), CASE WHEN net.amount > 0 THEN net.amount ELSE 0 END) AS balance_due,
    -- Trả thuốc sau phát hành làm khách trả dư; phần dư phải hoàn, không phải nợ âm.
    CONVERT(decimal(19,2), CASE WHEN net.amount < 0 THEN -net.amount ELSE 0 END) AS refund_due
FROM dbo.invoices i
OUTER APPLY
(
    SELECT SUM(x.allocated_amount) AS paid_amount
    FROM dbo.payment_allocations x
    JOIN dbo.payments p ON p.payment_id = x.payment_id AND p.status = 'SUCCEEDED'
    WHERE x.invoice_id = i.invoice_id
) pa
OUTER APPLY
(
    SELECT SUM(x.refunded_amount) AS refunded_amount
    FROM dbo.refund_allocations x
    JOIN dbo.payment_refunds pr ON pr.payment_refund_id = x.payment_refund_id
                                AND pr.status = 'SUCCEEDED'
    JOIN dbo.payment_allocations alloc ON alloc.payment_allocation_id = x.payment_allocation_id
    WHERE alloc.invoice_id = i.invoice_id
) ra
OUTER APPLY
(
    SELECT SUM(mr.amount) AS credit_amount FROM dbo.medicine_returns mr WHERE mr.invoice_id = i.invoice_id
) cr
CROSS APPLY
(
    SELECT i.patient_payable_amount - COALESCE(cr.credit_amount, 0) - COALESCE(pa.paid_amount, 0)
           + COALESCE(ra.refunded_amount, 0) AS amount
) net;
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
        IF EXISTS (SELECT 1 FROM dbo.dispensations WITH (UPDLOCK,HOLDLOCK)
                   WHERE dispensation_id=@dispensation_id AND handed_over_at_utc IS NOT NULL)
            THROW 54130,N'Thuốc đã giao cho bệnh nhân; dùng nghiệp vụ trả thuốc sau giao.',1;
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
CREATE OR ALTER PROCEDURE dbo.sp_clinic_get_prescription
    @actor_user_id bigint,@prescription_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @prescription_id bigint,@branch_id bigint,@doctor_user_id bigint;
    SELECT @prescription_id=p.prescription_id,@branch_id=p.branch_id,@doctor_user_id=e.user_id
    FROM dbo.prescriptions p JOIN dbo.doctors d ON d.doctor_id=p.doctor_id
    JOIN dbo.employees e ON e.employee_id=d.employee_id WHERE p.public_id=@prescription_public_id;
    IF @prescription_id IS NULL THROW 53903,N'Đơn thuốc không tồn tại.',1;
    EXEC dbo.sp_assert_actor @actor_user_id;
    IF NOT EXISTS (SELECT 1 FROM dbo.v_clinic_principal_v1 q WHERE q.user_id=@actor_user_id
       AND (q.role_branch_id IS NULL OR q.role_branch_id=@branch_id)
       AND (q.permission_code='PHARMACY_DISPENSE' OR q.permission_code='INVENTORY_MANAGE'
            OR (q.permission_code='PRESCRIPTIONS_WRITE' AND @doctor_user_id=@actor_user_id)))
        THROW 51002,N'Không có quyền xem đơn thuốc này.',1;
    SELECT CONVERT(varchar(36),p.public_id) AS publicId,p.prescription_code AS code,p.status,
           CONVERT(varchar(36),e.public_id) AS encounterPublicId,CONVERT(varchar(36),pat.public_id) AS patientPublicId,
           pat.patient_code AS patientCode,pat.full_name AS patientName,
           pat.date_of_birth AS patientDateOfBirth,pat.gender AS patientGender,
           pat.phone AS patientPhone,pat.address_line AS patientAddressLine,
           pat.health_insurance_no AS patientHealthInsuranceNo,
           CONVERT(varchar(36),b.public_id) AS branchPublicId,b.branch_code AS branchCode,
           b.branch_name AS branchName,b.timezone_name AS timezoneName,
           b.medical_license_no AS branchMedicalLicenseNo,b.phone AS branchPhone,b.email AS branchEmail,
           b.address_line AS branchAddressLine,b.ward AS branchWard,b.district AS branchDistrict,
           b.province AS branchProvince,
           CONVERT(varchar(36),doc.public_id) AS prescriberPublicId,emp.full_name AS prescriberFullName,
           doc.medical_license_no AS prescriberMedicalLicenseNo,doc.academic_title AS prescriberAcademicTitle,
           p.issued_at_utc AS issuedAtUtc,p.valid_until AS validUntil,
           p.clinical_notes AS clinicalNotes,p.general_instructions AS generalInstructions,
           (SELECT COUNT(*) FROM dbo.prescription_items pi WHERE pi.prescription_id=p.prescription_id) AS itemCount
    FROM dbo.prescriptions p JOIN dbo.encounters e ON e.encounter_id=p.encounter_id
    JOIN dbo.patients pat ON pat.patient_id=p.patient_id
    JOIN dbo.branches b ON b.branch_id=p.branch_id
    JOIN dbo.doctors doc ON doc.doctor_id=p.doctor_id
    JOIN dbo.employees emp ON emp.employee_id=doc.employee_id
    WHERE p.prescription_id=@prescription_id;
    SELECT CONVERT(varchar(36),pi.public_id) AS publicId,CONVERT(varchar(36),m.public_id) AS medicinePublicId,
           pi.medicine_name_snapshot AS medicineName,pi.strength_snapshot AS strength,
           pi.dosage_form_snapshot AS dosageForm,pi.route_snapshot AS route,
           CONVERT(varchar(30),pi.prescribed_quantity) AS prescribedQuantity,
           CONVERT(varchar(30),pi.dispensed_quantity) AS dispensedQuantity,
           pi.dose,pi.frequency,pi.duration_days AS durationDays,
           pi.timing_instruction AS timingInstruction,pi.usage_instruction AS usageInstruction,
           pi.allergy_override_reason AS allergyOverrideReason,
           JSON_QUERY(COALESCE((SELECT a.canonical_name AS allergenName
               FROM dbo.medicine_allergens ma JOIN dbo.allergens a ON a.allergen_id=ma.allergen_id
               WHERE ma.medicine_id=pi.medicine_id AND ma.is_active=1 AND a.is_active=1
               ORDER BY a.canonical_name FOR JSON PATH),N'[]')) AS allergensJson
    FROM dbo.prescription_items pi JOIN dbo.medicines m ON m.medicine_id=pi.medicine_id
    WHERE pi.prescription_id=@prescription_id ORDER BY pi.sort_order,pi.prescription_item_id;
    SELECT CONVERT(varchar(36),d.public_id) AS publicId,d.dispensation_code AS code,d.status,
           CONVERT(varchar(36),l.public_id) AS locationPublicId,d.opened_at_utc AS openedAtUtc,
           d.completed_at_utc AS completedAtUtc,d.handed_over_at_utc AS handedOverAtUtc
    FROM dbo.dispensations d JOIN dbo.inventory_locations l ON l.inventory_location_id=d.inventory_location_id
    WHERE d.prescription_id=@prescription_id ORDER BY d.opened_at_utc DESC;
    SELECT CONVERT(varchar(36),di.public_id) AS publicId,CONVERT(varchar(36),d.public_id) AS dispensationPublicId,
           CONVERT(varchar(36),pi.public_id) AS prescriptionItemPublicId,
           CONVERT(varchar(36),mb.public_id) AS batchPublicId,
           mb.batch_number AS batchNumber,CONVERT(varchar(30),di.quantity) AS quantity,
           CONVERT(varchar(30),di.unit_price_snapshot) AS unitPrice,
           di.dispensed_at_utc AS dispensedAtUtc,CONVERT(bit,CASE WHEN r.dispensation_item_id IS NULL THEN 0 ELSE 1 END) AS reversed,
           di.allergy_override_reason AS allergyOverrideReason,
           CONVERT(varchar(30),di.quantity-dbo.fn_net_dispensed_quantity(di.dispensation_item_id)) AS returnedQuantity
    FROM dbo.dispensation_items di JOIN dbo.dispensations d ON d.dispensation_id=di.dispensation_id
    JOIN dbo.prescription_items pi ON pi.prescription_item_id=di.prescription_item_id
    JOIN dbo.medicine_batches mb ON mb.medicine_batch_id=di.medicine_batch_id
    LEFT JOIN dbo.dispensation_item_reversals r ON r.dispensation_item_id=di.dispensation_item_id
    WHERE d.prescription_id=@prescription_id ORDER BY di.dispensed_at_utc DESC;
    SELECT a.allergen_name AS allergenName,a.severity,a.reaction
    FROM dbo.patient_allergies a
    JOIN dbo.v_patient_identity_members am ON am.patient_id=a.patient_id
    JOIN dbo.v_patient_identity_members pm ON pm.canonical_patient_id=am.canonical_patient_id
    JOIN dbo.prescriptions p ON p.patient_id=pm.patient_id
    WHERE p.prescription_id=@prescription_id AND a.is_active=1 AND a.allergy_type='DRUG';
    SELECT CONVERT(varchar(36),pi.public_id) AS prescriptionItemPublicId,
           CONVERT(varchar(36),m.public_id) AS medicinePublicId,
           pi.medicine_name_snapshot AS medicineName,a.canonical_name AS allergenName,
           pa.severity,pa.reaction,pi.allergy_override_reason AS prescribingOverrideReason
    FROM dbo.prescriptions p
    JOIN dbo.prescription_items pi ON pi.prescription_id=p.prescription_id
    JOIN dbo.medicines m ON m.medicine_id=pi.medicine_id
    JOIN dbo.medicine_allergens ma ON ma.medicine_id=m.medicine_id AND ma.is_active=1
    JOIN dbo.allergens a ON a.allergen_id=ma.allergen_id AND a.is_active=1
    JOIN dbo.v_patient_identity_members pm ON pm.patient_id=p.patient_id
    JOIN dbo.v_patient_identity_members am ON am.canonical_patient_id=pm.canonical_patient_id
    JOIN dbo.patient_allergies pa ON pa.patient_id=am.patient_id AND pa.is_active=1
      AND pa.allergy_type='DRUG'
      AND (pa.allergen_id=a.allergen_id OR (pa.allergen_id IS NULL AND TRIM(pa.allergen_name)=a.canonical_name))
    WHERE p.prescription_id=@prescription_id
    ORDER BY pi.sort_order,pi.prescription_item_id,
      CASE pa.severity WHEN 'SEVERE' THEN 0 WHEN 'MODERATE' THEN 1 WHEN 'MILD' THEN 2 ELSE 3 END,
      a.canonical_name;
END;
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
               pi.medicine_name_snapshot,dbo.fn_net_dispensed_quantity(di.dispensation_item_id),di.unit_price_snapshot,0,0
        FROM dbo.dispensation_items di
        JOIN dbo.prescription_items pi ON pi.prescription_item_id=di.prescription_item_id
        JOIN dbo.prescriptions p ON p.prescription_id=pi.prescription_id
        JOIN dbo.medicines m ON m.medicine_id=pi.medicine_id
        WHERE p.encounter_id=@encounter_id AND dbo.fn_net_dispensed_quantity(di.dispensation_item_id)>0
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
CREATE OR ALTER PROCEDURE dbo.sp_record_invoice_payment
    @actor_user_id bigint,
    @invoice_id bigint,
    @amount decimal(19,2),
    @payment_method varchar(20),
    @external_transaction_id nvarchar(150)=NULL,
    @idempotency_key uniqueidentifier,
    @notes nvarchar(500)=NULL,
    @payment_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @amount<=0 THROW 53408,N'Số tiền thanh toán phải lớn hơn 0.',1;
    DECLARE @branch_id bigint;
    SELECT @branch_id=branch_id FROM dbo.invoices WHERE invoice_id=@invoice_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'PAYMENT_COLLECT',@branch_id;
    DECLARE @request_hash binary(32)=HASHBYTES('SHA2_256',CONCAT(
        @invoice_id,'|',@amount,'|',@payment_method,'|',COALESCE(@external_transaction_id,N'')));

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @old_hash binary(32),@old_status varchar(20),@old_resource bigint;
        SELECT @old_hash=request_hash,@old_status=status,@old_resource=resource_id
        FROM dbo.idempotency_requests WITH (UPDLOCK,HOLDLOCK)
        WHERE actor_user_id=@actor_user_id AND operation_code='RECORD_PAYMENT'
          AND idempotency_key=@idempotency_key;
        IF @old_hash IS NOT NULL
        BEGIN
            IF @old_hash<>@request_hash THROW 53409,N'Idempotency key đã dùng với payload khác.',1;
            IF @old_status='COMPLETED' BEGIN SET @payment_id=@old_resource; COMMIT TRANSACTION; RETURN; END;
            THROW 53410,N'Yêu cầu thanh toán đang được xử lý.',1;
        END;
        INSERT dbo.idempotency_requests
            (actor_user_id,operation_code,idempotency_key,request_hash,status,expires_at_utc)
        VALUES (@actor_user_id,'RECORD_PAYMENT',@idempotency_key,@request_hash,'PROCESSING',DATEADD(DAY,30,SYSUTCDATETIME()));

        DECLARE @lock_result int,@resource nvarchar(255)=CONCAT(N'invoice-payment:',@invoice_id);
        EXEC @lock_result=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',
             @LockOwner='Transaction',@LockTimeout=10000;
        IF @lock_result<0 THROW 53411,N'Không thể khóa thanh toán hóa đơn.',1;
        DECLARE @status varchar(20),@patient_id bigint,@payable decimal(19,2),
                @paid decimal(19,2),@refunded decimal(19,2),@due decimal(19,2);
        SELECT @status=status,@patient_id=patient_id,@payable=patient_payable_amount
        FROM dbo.invoices WITH (UPDLOCK,HOLDLOCK) WHERE invoice_id=@invoice_id;
        IF @status NOT IN ('ISSUED','PARTIALLY_PAID')
            THROW 53412,N'Hóa đơn không ở trạng thái cho phép thu tiền.',1;
        SELECT @paid=COALESCE(SUM(pa.allocated_amount),0)
        FROM dbo.payment_allocations pa JOIN dbo.payments p ON p.payment_id=pa.payment_id
        WHERE pa.invoice_id=@invoice_id AND p.status='SUCCEEDED';
        SELECT @refunded=COALESCE(SUM(ra.refunded_amount),0)
        FROM dbo.refund_allocations ra
        JOIN dbo.payment_refunds pr ON pr.payment_refund_id=ra.payment_refund_id AND pr.status='SUCCEEDED'
        JOIN dbo.payment_allocations pa ON pa.payment_allocation_id=ra.payment_allocation_id
        WHERE pa.invoice_id=@invoice_id;
        SET @due=@payable-COALESCE(@paid,0)+COALESCE(@refunded,0)
            -COALESCE((SELECT SUM(amount) FROM dbo.medicine_returns WITH (UPDLOCK,HOLDLOCK) WHERE invoice_id=@invoice_id),0);
        IF @amount>@due THROW 53413,N'Số tiền thu vượt dư nợ hóa đơn.',1;

        DECLARE @business_date date,@payment_number varchar(40);
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        EXEC dbo.sp_next_document_number @branch_id,'PAYMENT',@business_date,'TT',@payment_number OUTPUT;
        INSERT dbo.payments
            (payment_number,branch_id,patient_id,amount,payment_method,status,
             external_transaction_id,idempotency_key,received_by_user_id,notes)
        VALUES
            (@payment_number,@branch_id,@patient_id,@amount,@payment_method,'SUCCEEDED',
             @external_transaction_id,@idempotency_key,@actor_user_id,@notes);
        SET @payment_id=SCOPE_IDENTITY();
        INSERT dbo.payment_allocations(payment_id,invoice_id,allocated_amount)
        VALUES (@payment_id,@invoice_id,@amount);
        SET @due=@due-@amount;
        UPDATE dbo.invoices SET status=CASE WHEN @due=0 THEN 'PAID' ELSE 'PARTIALLY_PAID' END,
               updated_at_utc=SYSUTCDATETIME() WHERE invoice_id=@invoice_id;
        UPDATE dbo.idempotency_requests
           SET status='COMPLETED',resource_type='PAYMENT',resource_id=@payment_id,
               response_json=CONCAT(N'{"payment_id":',@payment_id,N'}'),completed_at_utc=SYSUTCDATETIME()
         WHERE actor_user_id=@actor_user_id AND operation_code='RECORD_PAYMENT'
           AND idempotency_key=@idempotency_key;

        DECLARE @payment_public_id uniqueidentifier=(SELECT public_id FROM dbo.payments WHERE payment_id=@payment_id),
                @invoice_public_id uniqueidentifier=(SELECT public_id FROM dbo.invoices WHERE invoice_id=@invoice_id);
        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        VALUES('PAYMENT',CONVERT(varchar(36),@payment_public_id),'PAYMENT_RECORDED',
          CONCAT(N'{"paymentPublicId":"',CONVERT(varchar(36),@payment_public_id),
            N'","invoicePublicId":"',CONVERT(varchar(36),@invoice_public_id),
            N'","amount":"',CONVERT(varchar(30),@amount),N'"}'));
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@payment_public_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"invoicePublicId":"',CONVERT(varchar(36),@invoice_public_id),
          N'","amount":"',CONVERT(varchar(30),@amount),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'PAYMENT_RECORDED','PAYMENT',
             @entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO
CREATE OR ALTER PROCEDURE dbo.sp_refund_payment_allocation
    @actor_user_id bigint,
    @payment_allocation_id bigint,
    @amount decimal(19,2),
    @refund_method varchar(20),
    @external_transaction_id nvarchar(150)=NULL,
    @idempotency_key uniqueidentifier,
    @reason nvarchar(500),
    @payment_refund_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @amount<=0 THROW 53414,N'Số tiền hoàn phải lớn hơn 0.',1;
    IF NULLIF(LTRIM(RTRIM(@reason)),N'') IS NULL THROW 53415,N'Bắt buộc nhập lý do hoàn tiền.',1;
    DECLARE @branch_id bigint;
    SELECT @branch_id=i.branch_id
    FROM dbo.payment_allocations pa JOIN dbo.invoices i ON i.invoice_id=pa.invoice_id
    WHERE pa.payment_allocation_id=@payment_allocation_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'PAYMENT_REFUND',@branch_id;
    DECLARE @request_hash binary(32)=HASHBYTES('SHA2_256',CONCAT(
        @payment_allocation_id,'|',@amount,'|',@refund_method,'|',
        COALESCE(@external_transaction_id,N''),'|',@reason));

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @old_hash binary(32),@old_status varchar(20),@old_resource bigint;
        SELECT @old_hash=request_hash,@old_status=status,@old_resource=resource_id
        FROM dbo.idempotency_requests WITH (UPDLOCK,HOLDLOCK)
        WHERE actor_user_id=@actor_user_id AND operation_code='REFUND_PAYMENT'
          AND idempotency_key=@idempotency_key;
        IF @old_hash IS NOT NULL
        BEGIN
            IF @old_hash<>@request_hash THROW 53416,N'Idempotency key đã dùng với payload khác.',1;
            IF @old_status='COMPLETED' BEGIN SET @payment_refund_id=@old_resource; COMMIT TRANSACTION; RETURN; END;
            THROW 53417,N'Yêu cầu hoàn tiền đang được xử lý.',1;
        END;
        INSERT dbo.idempotency_requests
            (actor_user_id,operation_code,idempotency_key,request_hash,status,expires_at_utc)
        VALUES (@actor_user_id,'REFUND_PAYMENT',@idempotency_key,@request_hash,'PROCESSING',DATEADD(DAY,30,SYSUTCDATETIME()));

        DECLARE @payment_id bigint,@invoice_id bigint,@allocated decimal(19,2),
                @patient_id bigint,@payment_status varchar(20),@refunded decimal(19,2);
        SELECT @payment_id=pa.payment_id,@invoice_id=pa.invoice_id,@allocated=pa.allocated_amount,
               @patient_id=p.patient_id,@payment_status=p.status
        FROM dbo.payment_allocations pa WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.payments p WITH (UPDLOCK,HOLDLOCK) ON p.payment_id=pa.payment_id
        WHERE pa.payment_allocation_id=@payment_allocation_id;
        IF @payment_status<>'SUCCEEDED' THROW 53418,N'Thanh toán gốc không thành công.',1;
        DECLARE @lock_result int,@resource nvarchar(255)=CONCAT(N'invoice-payment:',@invoice_id);
        EXEC @lock_result=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',
             @LockOwner='Transaction',@LockTimeout=10000;
        IF @lock_result<0 THROW 53419,N'Không thể khóa hoàn tiền hóa đơn.',1;
        SELECT @refunded=COALESCE(SUM(ra.refunded_amount),0)
        FROM dbo.refund_allocations ra
        JOIN dbo.payment_refunds pr ON pr.payment_refund_id=ra.payment_refund_id AND pr.status='SUCCEEDED'
        WHERE ra.payment_allocation_id=@payment_allocation_id;
        IF @amount>@allocated-COALESCE(@refunded,0)
            THROW 53420,N'Số tiền hoàn vượt số còn có thể hoàn của phân bổ.',1;

        DECLARE @business_date date,@refund_number varchar(40);
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        EXEC dbo.sp_next_document_number @branch_id,'REFUND',@business_date,'HT',@refund_number OUTPUT;
        INSERT dbo.payment_refunds
            (refund_number,payment_id,amount,refund_method,status,external_transaction_id,
             idempotency_key,reason,refunded_by_user_id)
        VALUES
            (@refund_number,@payment_id,@amount,@refund_method,'SUCCEEDED',@external_transaction_id,
             @idempotency_key,@reason,@actor_user_id);
        SET @payment_refund_id=SCOPE_IDENTITY();
        INSERT dbo.refund_allocations(payment_refund_id,payment_allocation_id,refunded_amount)
        VALUES (@payment_refund_id,@payment_allocation_id,@amount);

        DECLARE @balance_due decimal(19,2),@net_paid decimal(19,2);
        SELECT @balance_due=balance_due,@net_paid=paid_amount-refunded_amount FROM dbo.v_invoice_balances WHERE invoice_id=@invoice_id;
        UPDATE dbo.invoices
           SET status=CASE WHEN @balance_due>0 AND @net_paid=0 THEN 'ISSUED'
                           WHEN @balance_due>0 THEN 'PARTIALLY_PAID' ELSE 'PAID' END,
               updated_at_utc=SYSUTCDATETIME()
         WHERE invoice_id=@invoice_id;
        UPDATE dbo.idempotency_requests
           SET status='COMPLETED',resource_type='PAYMENT_REFUND',resource_id=@payment_refund_id,
               response_json=CONCAT(N'{"payment_refund_id":',@payment_refund_id,N'}'),
               completed_at_utc=SYSUTCDATETIME()
         WHERE actor_user_id=@actor_user_id AND operation_code='REFUND_PAYMENT'
           AND idempotency_key=@idempotency_key;

        DECLARE @refund_public_id uniqueidentifier=(SELECT public_id FROM dbo.payment_refunds WHERE payment_refund_id=@payment_refund_id),
                @invoice_public_id uniqueidentifier=(SELECT public_id FROM dbo.invoices WHERE invoice_id=@invoice_id);
        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        VALUES('PAYMENT_REFUND',CONVERT(varchar(36),@refund_public_id),'PAYMENT_REFUNDED',
          CONCAT(N'{"refundPublicId":"',CONVERT(varchar(36),@refund_public_id),
            N'","invoicePublicId":"',CONVERT(varchar(36),@invoice_public_id),
            N'","amount":"',CONVERT(varchar(30),@amount),N'"}'));
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@refund_public_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"invoicePublicId":"',CONVERT(varchar(36),@invoice_public_id),
          N'","amount":"',CONVERT(varchar(30),@amount),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'PAYMENT_REFUNDED','PAYMENT_REFUND',
             @entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_revenue_report
    @actor_user_id bigint,@branch_public_id uniqueidentifier,@from_date date,@to_date date
AS
BEGIN
    SET NOCOUNT ON;
    IF @from_date IS NULL OR @to_date IS NULL OR @to_date<@from_date OR DATEDIFF(DAY,@from_date,@to_date)>366
      THROW 54100,N'Khoảng báo cáo không hợp lệ hoặc vượt quá 366 ngày.',1;
    DECLARE @branch_id bigint,@timezone sysname,@from_utc datetime2(3),@to_utc datetime2(3);
    SELECT @branch_id=branch_id,@timezone=timezone_name FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1;
    IF @branch_id IS NULL THROW 54101,N'Không tìm thấy chi nhánh báo cáo.',1;
    EXEC dbo.sp_assert_permission @actor_user_id=@actor_user_id,@permission_code='REPORTS_VIEW',@branch_id=@branch_id;
    IF NOT EXISTS(
      SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id=ur.role_id AND r.is_active=1
      LEFT JOIN dbo.role_permissions rp ON rp.role_id=r.role_id LEFT JOIN dbo.permissions p ON p.permission_id=rp.permission_id
      WHERE ur.user_id=@actor_user_id AND ur.is_active=1 AND ur.valid_from_utc<=SYSUTCDATETIME()
        AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME()) AND (ur.branch_id IS NULL OR ur.branch_id=@branch_id)
        AND (r.role_code IN ('ADMIN','MANAGER') OR p.permission_code='BILLING_MANAGE'))
      THROW 54102,N'Không có quyền xem báo cáo doanh thu.',1;
    SET @from_utc=CONVERT(datetime2(3),(CONVERT(datetime2(0),@from_date) AT TIME ZONE @timezone) AT TIME ZONE 'UTC');
    SET @to_utc=CONVERT(datetime2(3),(CONVERT(datetime2(0),DATEADD(DAY,1,@to_date)) AT TIME ZONE @timezone) AT TIME ZONE 'UTC');

    DECLARE @invoiced decimal(19,2)=COALESCE((SELECT SUM(patient_payable_amount) FROM dbo.invoices
      WHERE branch_id=@branch_id AND status<>'VOID' AND issued_at_utc>=@from_utc AND issued_at_utc<@to_utc),0)
      -- Ghi giảm do trả thuốc tính vào ngày trả, giống cách tính tiền hoàn.
      -COALESCE((SELECT SUM(mr.amount) FROM dbo.medicine_returns mr JOIN dbo.invoices i ON i.invoice_id=mr.invoice_id
      WHERE i.branch_id=@branch_id AND i.status<>'VOID' AND mr.returned_at_utc>=@from_utc AND mr.returned_at_utc<@to_utc),0),
      @collected decimal(19,2)=COALESCE((SELECT SUM(amount) FROM dbo.payments
      WHERE branch_id=@branch_id AND status='SUCCEEDED' AND paid_at_utc>=@from_utc AND paid_at_utc<@to_utc),0),
      @refunded decimal(19,2)=COALESCE((SELECT SUM(r.amount) FROM dbo.payment_refunds r JOIN dbo.payments p ON p.payment_id=r.payment_id
      WHERE p.branch_id=@branch_id AND r.status='SUCCEEDED' AND r.refunded_at_utc>=@from_utc AND r.refunded_at_utc<@to_utc),0);
    SELECT @invoiced AS invoicedAmount,@collected AS collectedAmount,@refunded AS refundedAmount,
      CONVERT(decimal(19,2),@collected-@refunded) AS netCollectedAmount;

    ;WITH financial_events AS
    (
      SELECT CONVERT(date,(p.paid_at_utc AT TIME ZONE 'UTC') AT TIME ZONE @timezone) AS business_date,
        p.payment_method AS method,p.amount AS collected,CONVERT(decimal(19,2),0) AS refunded
      FROM dbo.payments p WHERE p.branch_id=@branch_id AND p.status='SUCCEEDED' AND p.paid_at_utc>=@from_utc AND p.paid_at_utc<@to_utc
      UNION ALL
      SELECT CONVERT(date,(r.refunded_at_utc AT TIME ZONE 'UTC') AT TIME ZONE @timezone),r.refund_method,
        CONVERT(decimal(19,2),0),r.amount
      FROM dbo.payment_refunds r JOIN dbo.payments p ON p.payment_id=r.payment_id
      WHERE p.branch_id=@branch_id AND r.status='SUCCEEDED' AND r.refunded_at_utc>=@from_utc AND r.refunded_at_utc<@to_utc
    )
    SELECT business_date AS [date],method,SUM(collected) AS collectedAmount,SUM(refunded) AS refundedAmount,
      CONVERT(decimal(19,2),SUM(collected)-SUM(refunded)) AS netCollectedAmount
    FROM financial_events GROUP BY business_date,method ORDER BY business_date,method;
END;
GO
CREATE OR ALTER VIEW dbo.v_dispensation_payment_status
AS
SELECT d.dispensation_id,d.prescription_id,d.branch_id,d.status,d.handed_over_at_utc,d.handed_over_by_user_id,
  COALESCE(lines.amount,0) AS amount,COALESCE(funds.amount,0) AS paid_amount,
  COALESCE(lines.amount,0)-COALESCE(funds.amount,0) AS balance_due,
  last_receipt.receipt_number,last_receipt.payment_id,last_receipt.created_at_utc AS paid_at_utc,
  CAST(CASE WHEN lines.line_count>0 AND (d.handed_over_at_utc IS NOT NULL OR COALESCE(lines.amount,0)=COALESCE(funds.amount,0))
    AND (last_receipt.receipt_number IS NOT NULL OR invoice.invoice_number IS NOT NULL) THEN 1 ELSE 0 END AS bit) AS payment_cleared,
  invoice.invoice_number AS paid_invoice_number
FROM dbo.dispensations d
JOIN dbo.prescriptions rx ON rx.prescription_id=d.prescription_id
OUTER APPLY (SELECT SUM(ROUND(dbo.fn_net_dispensed_quantity(di.dispensation_item_id)*di.unit_price_snapshot,2)) AS amount,COUNT_BIG(*) AS line_count
  FROM dbo.dispensation_items di WHERE di.dispensation_id=d.dispensation_id
    AND NOT EXISTS(SELECT 1 FROM dbo.dispensation_item_reversals r WHERE r.dispensation_item_id=di.dispensation_item_id)) lines
OUTER APPLY (SELECT SUM(p.amount-COALESCE(refunds.amount,0)) AS amount
  FROM dbo.dispensation_prepayments dp LEFT JOIN dbo.payments p ON p.payment_id=dp.payment_id AND p.status='SUCCEEDED'
  OUTER APPLY (SELECT SUM(pr.amount) AS amount FROM dbo.payment_refunds pr WHERE pr.payment_id=p.payment_id AND pr.status='SUCCEEDED') refunds
  WHERE dp.dispensation_id=d.dispensation_id) funds
OUTER APPLY (SELECT TOP(1) dp.receipt_number,dp.payment_id,dp.created_at_utc FROM dbo.dispensation_prepayments dp
  WHERE dp.dispensation_id=d.dispensation_id ORDER BY dp.receipt_id DESC) last_receipt
OUTER APPLY (SELECT TOP(1) i.invoice_number FROM dbo.invoices i JOIN dbo.v_invoice_balances bal ON bal.invoice_id=i.invoice_id
  WHERE i.encounter_id=rx.encounter_id AND i.is_active_invoice=1 AND i.status='PAID' AND bal.balance_due=0) invoice;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_medicine_payments
  @actor_user_id bigint,@branch_public_id uniqueidentifier,@prescription_public_id uniqueidentifier=NULL
AS
BEGIN
  SET NOCOUNT ON;
  DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),@full_access bit=0;
  EXEC dbo.sp_assert_actor @actor_user_id;
  IF @branch_id IS NULL THROW 54101,N'Chi nhánh không tồn tại.',1;
  IF EXISTS(SELECT 1 FROM dbo.v_clinic_principal_v1 p WHERE p.user_id=@actor_user_id
    AND p.permission_code IN('ENCOUNTERS_CREATE','PHARMACY_DISPENSE') AND (p.role_branch_id IS NULL OR p.role_branch_id=@branch_id)) SET @full_access=1;
  IF @full_access=0 AND NOT EXISTS(SELECT 1 FROM dbo.v_clinic_principal_v1 p WHERE p.user_id=@actor_user_id
    AND p.permission_code='PRESCRIPTIONS_WRITE' AND (p.role_branch_id IS NULL OR p.role_branch_id=@branch_id))
    THROW 51002,N'Không có quyền đọc phiếu thanh toán thuốc tại chi nhánh.',1;
  SELECT CONVERT(varchar(36),COALESCE(d.public_id,rx.public_id)) AS publicId,
    CONVERT(varchar(36),d.public_id) AS dispensationPublicId,CONVERT(varchar(36),rx.public_id) AS prescriptionPublicId,
    rx.prescription_code AS prescriptionCode,d.dispensation_code AS dispensationCode,
    CONVERT(varchar(36),e.public_id) AS encounterPublicId,e.encounter_code AS encounterCode,
    pat.patient_code AS patientCode,pat.full_name AS patientName,
    CASE WHEN rx.status IN('EXPIRED','CANCELLED') THEN rx.status WHEN d.dispensation_id IS NULL THEN 'WAITING_PREPARATION' ELSE d.status END AS preparationStatus,
    CONVERT(varchar(30),COALESCE(ps.amount,0)) AS amount,
    CONVERT(varchar(30),CASE WHEN ps.paid_invoice_number IS NOT NULL THEN ps.amount ELSE COALESCE(ps.paid_amount,0) END) AS paidAmount,
    CONVERT(varchar(30),CASE WHEN ps.paid_invoice_number IS NOT NULL OR ps.handed_over_at_utc IS NOT NULL THEN 0 ELSE COALESCE(ps.balance_due,0) END) AS balanceDue,
    COALESCE(ps.receipt_number,ps.paid_invoice_number) AS paymentNumber,CONVERT(varchar(36),p.public_id) AS paymentPublicId,
    CONVERT(varchar(30),COALESCE(p.amount,0)-COALESCE((SELECT SUM(pr.amount) FROM dbo.payment_refunds pr WHERE pr.payment_id=p.payment_id AND pr.status='SUCCEEDED'),0)) AS refundableAmount,
    CAST(CASE WHEN ps.handed_over_at_utc IS NULL AND p.payment_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM dbo.payment_allocations pa WHERE pa.payment_id=p.payment_id) THEN 1 ELSE 0 END AS bit) AS refundAllowed,
    ps.paid_at_utc AS paidAtUtc,ps.handed_over_at_utc AS handedOverAtUtc,
    CAST(CASE WHEN ps.payment_cleared=1 OR ps.paid_invoice_number IS NOT NULL THEN 1 ELSE 0 END AS bit) AS paymentCleared,
    JSON_QUERY(COALESCE((SELECT pi.medicine_name_snapshot AS medicineName,mb.batch_number AS batchNumber,
      CONVERT(varchar(30),di.quantity) AS quantity,CONVERT(varchar(30),di.unit_price_snapshot) AS unitPrice
      FROM dbo.dispensation_items di JOIN dbo.prescription_items pi ON pi.prescription_item_id=di.prescription_item_id
      JOIN dbo.medicine_batches mb ON mb.medicine_batch_id=di.medicine_batch_id
      WHERE di.dispensation_id=d.dispensation_id AND NOT EXISTS(SELECT 1 FROM dbo.dispensation_item_reversals r WHERE r.dispensation_item_id=di.dispensation_item_id)
      ORDER BY di.dispensation_item_id FOR JSON PATH),N'[]')) AS itemsJson
  FROM dbo.prescriptions rx JOIN dbo.encounters e ON e.encounter_id=rx.encounter_id
  JOIN dbo.patients pat ON pat.patient_id=rx.patient_id JOIN dbo.doctors doc ON doc.doctor_id=rx.doctor_id
  JOIN dbo.employees emp ON emp.employee_id=doc.employee_id
  LEFT JOIN dbo.dispensations d ON d.prescription_id=rx.prescription_id AND d.status<>'CANCELLED'
  LEFT JOIN dbo.v_dispensation_payment_status ps ON ps.dispensation_id=d.dispensation_id
  LEFT JOIN dbo.payments p ON p.payment_id=ps.payment_id
  WHERE rx.branch_id=@branch_id AND (rx.status IN('ISSUED','PARTIALLY_DISPENSED','DISPENSED')
    OR (rx.status IN('EXPIRED','CANCELLED') AND EXISTS(SELECT 1 FROM dbo.dispensation_prepayments dp WHERE dp.dispensation_id=d.dispensation_id)))
    AND (@prescription_public_id IS NULL OR rx.public_id=@prescription_public_id) AND (@full_access=1 OR emp.user_id=@actor_user_id)
  ORDER BY CASE WHEN ps.handed_over_at_utc IS NULL THEN 0 ELSE 1 END,rx.created_at_utc DESC,d.dispensation_id DESC;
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
               pi.medicine_name_snapshot,dbo.fn_net_dispensed_quantity(di.dispensation_item_id),di.unit_price_snapshot,0,0
        FROM dbo.dispensation_items di WITH (HOLDLOCK)
        JOIN dbo.prescription_items pi ON pi.prescription_item_id=di.prescription_item_id
        JOIN dbo.prescriptions p ON p.prescription_id=pi.prescription_id
        JOIN dbo.medicines m ON m.medicine_id=pi.medicine_id
        WHERE p.encounter_id=@encounter_id AND dbo.fn_net_dispensed_quantity(di.dispensation_item_id)>0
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
            WHERE p.encounter_id=@encounter_id AND dbo.fn_net_dispensed_quantity(di.dispensation_item_id)>0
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
           CONVERT(varchar(30),bal.credit_amount) AS creditAmount,CONVERT(varchar(30),bal.refund_due) AS refundDueAmount,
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
CREATE OR ALTER FUNCTION dbo.fn_medicine_return_refund(@dispensation_id bigint)
RETURNS TABLE
AS
-- Khoản tiền còn phải hoàn do trả thuốc và phiếu thu dùng để hoàn. Tính từ số dư thật nên không hoàn thừa.
RETURN
(
    -- Chưa lên hóa đơn: phần tiền thuốc đã thu vượt giá trị thuốc còn giữ.
    SELECT CONVERT(bigint,NULL) AS invoice_id,CONVERT(bigint,NULL) AS payment_allocation_id,src.payment_id,
           CONVERT(decimal(19,2),IIF(src.remaining<-ps.balance_due,src.remaining,-ps.balance_due)) AS amount
    FROM dbo.v_dispensation_payment_status ps
    CROSS APPLY
    (
        SELECT TOP(1) p.payment_id,p.amount-COALESCE(r.refunded,0) AS remaining
        FROM dbo.dispensation_prepayments dp JOIN dbo.payments p ON p.payment_id=dp.payment_id AND p.status='SUCCEEDED'
        OUTER APPLY (SELECT SUM(pr.amount) AS refunded FROM dbo.payment_refunds pr
                     WHERE pr.payment_id=p.payment_id AND pr.status='SUCCEEDED') r
        WHERE dp.dispensation_id=ps.dispensation_id AND dp.applied_invoice_id IS NULL AND p.amount>COALESCE(r.refunded,0)
        ORDER BY dp.receipt_id DESC
    ) src
    WHERE ps.dispensation_id=@dispensation_id AND ps.handed_over_at_utc IS NOT NULL AND ps.balance_due<0
      AND EXISTS (SELECT 1 FROM dbo.medicine_returns mr JOIN dbo.dispensation_items di
                  ON di.dispensation_item_id=mr.dispensation_item_id WHERE di.dispensation_id=ps.dispensation_id)
    UNION ALL
    -- Đã lên hóa đơn: phần bệnh nhân trả dư sau ghi giảm; ưu tiên hoàn trên phiếu thu tiền thuốc.
    SELECT bal.invoice_id,src.payment_allocation_id,src.payment_id,
           CONVERT(decimal(19,2),IIF(src.remaining<bal.refund_due,src.remaining,bal.refund_due))
    FROM dbo.v_invoice_balances bal
    CROSS APPLY
    (
        SELECT TOP(1) pa.payment_allocation_id,pa.payment_id,pa.allocated_amount-COALESCE(r.refunded,0) AS remaining
        FROM dbo.payment_allocations pa JOIN dbo.payments p ON p.payment_id=pa.payment_id AND p.status='SUCCEEDED'
        OUTER APPLY (SELECT SUM(ra.refunded_amount) AS refunded FROM dbo.refund_allocations ra
                     JOIN dbo.payment_refunds pr ON pr.payment_refund_id=ra.payment_refund_id AND pr.status='SUCCEEDED'
                     WHERE ra.payment_allocation_id=pa.payment_allocation_id) r
        WHERE pa.invoice_id=bal.invoice_id AND pa.allocated_amount>COALESCE(r.refunded,0)
        ORDER BY CASE WHEN EXISTS (SELECT 1 FROM dbo.dispensation_prepayments dp
                      WHERE dp.payment_id=pa.payment_id AND dp.dispensation_id=@dispensation_id) THEN 0 ELSE 1 END,
                 pa.payment_allocation_id DESC
    ) src
    WHERE bal.status<>'VOID' AND bal.refund_due>0
      AND EXISTS (SELECT 1 FROM dbo.medicine_returns mr JOIN dbo.dispensation_items di
                  ON di.dispensation_item_id=mr.dispensation_item_id
                  WHERE di.dispensation_id=@dispensation_id AND mr.invoice_id=bal.invoice_id)
);
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_return_medicine
    @actor_user_id bigint,@dispensation_item_public_id uniqueidentifier,@quantity decimal(18,3),
    @return_location_public_id uniqueidentifier,@reason nvarchar(500),@idempotency_key uniqueidentifier,
    @return_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    SET @reason=TRIM(@reason); SET @return_public_id=NULL;
    IF @quantity IS NULL OR @quantity<=0 OR @idempotency_key IS NULL OR LEN(COALESCE(@reason,N''))<10
        THROW 54121,N'Cần số lượng trả lớn hơn 0 và lý do từ 10 ký tự.',1;
    DECLARE @item_id bigint,@dispensation_id bigint,@branch_id bigint,@encounter_id bigint,@batch_id bigint,
            @medicine_id bigint,@location_id bigint,@unit_price decimal(19,2);
    SELECT @item_id=di.dispensation_item_id,@dispensation_id=d.dispensation_id,@branch_id=d.branch_id,
           @encounter_id=rx.encounter_id,@batch_id=mb.medicine_batch_id,@medicine_id=mb.medicine_id,
           @unit_price=di.unit_price_snapshot
    FROM dbo.dispensation_items di JOIN dbo.dispensations d ON d.dispensation_id=di.dispensation_id
    JOIN dbo.prescriptions rx ON rx.prescription_id=d.prescription_id
    JOIN dbo.medicine_batches mb ON mb.medicine_batch_id=di.medicine_batch_id
    WHERE di.public_id=@dispensation_item_public_id;
    IF @item_id IS NULL THROW 54122,N'Dòng thuốc đã cấp không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'PHARMACY_DISPENSE',@branch_id;
    -- Không kiểm soát được bảo quản sau khi giao nên thuốc trả luôn vào cách ly.
    SELECT @location_id=inventory_location_id FROM dbo.inventory_locations
    WHERE public_id=@return_location_public_id AND branch_id=@branch_id AND is_active=1 AND location_type='QUARANTINE';
    IF @location_id IS NULL THROW 54126,N'Thuốc đã giao phải trả vào khu cách ly của chi nhánh.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        -- Cùng thứ tự khóa với đảo cấp phát: tồn kho rồi mới tới tính tiền.
        DECLARE @lock int,@resource nvarchar(255)=CONCAT(N'pharmacy-stock:',@location_id,N':',@medicine_id);
        EXEC @lock=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @lock<0 THROW 54103,N'Đang xử lý tồn kho. Thử lại.',1;
        SET @resource=CONCAT(N'encounter-billing:',@encounter_id);
        EXEC @lock=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @lock<0 THROW 54103,N'Đang xử lý khoản thu của lượt khám. Thử lại.',1;
        IF EXISTS (SELECT 1 FROM dbo.medicine_returns WITH (UPDLOCK,HOLDLOCK) WHERE idempotency_key=@idempotency_key)
        BEGIN
            SELECT @return_public_id=public_id FROM dbo.medicine_returns
            WHERE idempotency_key=@idempotency_key AND dispensation_item_id=@item_id AND quantity=@quantity
              AND return_location_id=@location_id AND reason=@reason AND returned_by_user_id=@actor_user_id;
            IF @return_public_id IS NULL THROW 54127,N'Khóa thử lại đã dùng với dữ liệu khác.',1;
            COMMIT TRANSACTION; RETURN;
        END;
        IF NOT EXISTS (SELECT 1 FROM dbo.dispensations WITH (UPDLOCK,HOLDLOCK)
                       WHERE dispensation_id=@dispensation_id AND handed_over_at_utc IS NOT NULL)
           OR EXISTS (SELECT 1 FROM dbo.dispensation_item_reversals WHERE dispensation_item_id=@item_id)
            THROW 54123,N'Chỉ nhận trả thuốc đã giao cho bệnh nhân.',1;
        DECLARE @held decimal(18,3)=dbo.fn_net_dispensed_quantity(@item_id);
        IF @quantity>@held THROW 54124,N'Số lượng trả vượt số bệnh nhân còn giữ.',1;
        DECLARE @invoice_id bigint,@invoice_status varchar(20),@insurance decimal(19,2),@total decimal(19,2);
        SELECT @invoice_id=i.invoice_id,@invoice_status=i.status,@insurance=i.insurance_amount,@total=i.total_amount
        FROM dbo.invoice_items ii JOIN dbo.invoices i WITH (UPDLOCK,HOLDLOCK) ON i.invoice_id=ii.invoice_id
        WHERE ii.dispensation_item_id=@item_id AND i.is_active_invoice=1;
        -- Làm tròn theo phần còn giữ để khớp dòng hóa đơn nháp khi trả nhiều lần.
        DECLARE @amount decimal(19,2)=ROUND(@held*@unit_price,2)-ROUND((@held-@quantity)*@unit_price,2);
        IF @invoice_status='DRAFT'
        BEGIN
            IF @insurance>0 AND @insurance>@total-@amount
                THROW 53432,N'Phần bảo hiểm trên hóa đơn nháp lớn hơn tổng tiền sau khi trả thuốc; thu ngân cần giảm phần bảo hiểm trước.',1;
        END
        ELSE IF @invoice_id IS NOT NULL
        BEGIN
            SET @resource=CONCAT(N'invoice-payment:',@invoice_id);
            EXEC @lock=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
            IF @lock<0 THROW 54103,N'Đang xử lý thanh toán hóa đơn. Thử lại.',1;
            -- Chỉ lưu tổng tiền bảo hiểm nên không biết phần của từng thuốc để ghi giảm.
            IF @insurance>0 THROW 54125,N'Hóa đơn có phần bảo hiểm; cần xử lý trả thuốc riêng.',1;
        END;
        DECLARE @balance_after decimal(18,3),@movement_id bigint;
        UPDATE dbo.inventory_balances WITH (UPDLOCK,HOLDLOCK)
           SET quantity_on_hand=quantity_on_hand+@quantity,last_movement_at_utc=SYSUTCDATETIME(),
               @balance_after=quantity_on_hand+@quantity
         WHERE inventory_location_id=@location_id AND medicine_batch_id=@batch_id;
        IF @@ROWCOUNT=0
        BEGIN
            SET @balance_after=@quantity;
            INSERT dbo.inventory_balances(inventory_location_id,medicine_batch_id,quantity_on_hand,quantity_reserved,last_movement_at_utc)
            VALUES(@location_id,@batch_id,@quantity,0,SYSUTCDATETIME());
        END;
        INSERT dbo.inventory_movements(inventory_location_id,medicine_batch_id,movement_type,quantity_delta,balance_after,
            reference_type,reference_id,dispensation_item_id,reason,performed_by_user_id,request_id)
        VALUES(@location_id,@batch_id,'RETURN_TO_STOCK',@quantity,@balance_after,'MEDICINE_RETURN',@item_id,@item_id,
            @reason,@actor_user_id,TRY_CONVERT(uniqueidentifier,SESSION_CONTEXT(N'request_id')));
        SET @movement_id=SCOPE_IDENTITY();
        SET @return_public_id=NEWID();
        INSERT dbo.medicine_returns(public_id,dispensation_item_id,quantity,amount,invoice_id,return_location_id,
            inventory_movement_id,reason,idempotency_key,returned_by_user_id)
        VALUES(@return_public_id,@item_id,@quantity,@amount,IIF(@invoice_status='DRAFT',NULL,@invoice_id),@location_id,
            @movement_id,@reason,@idempotency_key,@actor_user_id);
        IF @invoice_status='DRAFT'
        BEGIN
            IF @quantity=@held DELETE dbo.invoice_items WHERE invoice_id=@invoice_id AND dispensation_item_id=@item_id;
            ELSE UPDATE dbo.invoice_items SET quantity=@held-@quantity WHERE invoice_id=@invoice_id AND dispensation_item_id=@item_id;
        END
        ELSE IF @invoice_id IS NOT NULL
            UPDATE i SET status='PAID',updated_at_utc=SYSUTCDATETIME()
            FROM dbo.invoices i JOIN dbo.v_invoice_balances bal ON bal.invoice_id=i.invoice_id
            WHERE i.invoice_id=@invoice_id AND i.status IN ('ISSUED','PARTIALLY_PAID') AND bal.balance_due=0;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@return_public_id),
                @audit_json nvarchar(max)=CONCAT(N'{"dispensationItemPublicId":"',CONVERT(varchar(36),@dispensation_item_public_id),
                    N'","quantity":"',@quantity,N'","amount":"',@amount,N'","reason":"',STRING_ESCAPE(@reason,'json'),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'MEDICINE_RETURNED','MEDICINE_RETURN',@entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_medicine_return_refunds
    @actor_user_id bigint,@branch_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1);
    IF @branch_id IS NULL THROW 54001,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'PAYMENT_REFUND',@branch_id;
    WITH returned AS
    (
        SELECT di.dispensation_id,mr.invoice_id,MAX(mr.returned_at_utc) AS returned_at_utc
        FROM dbo.medicine_returns mr JOIN dbo.dispensation_items di ON di.dispensation_item_id=mr.dispensation_item_id
        JOIN dbo.dispensations d ON d.dispensation_id=di.dispensation_id AND d.branch_id=@branch_id
        GROUP BY di.dispensation_id,mr.invoice_id
    ), due AS
    (
        -- Hai phiên cấp trên cùng hóa đơn chỉ hiện một dòng hoàn.
        SELECT returned.dispensation_id,returned.returned_at_utc,src.*,
               ROW_NUMBER() OVER (PARTITION BY COALESCE(src.invoice_id,-returned.dispensation_id)
                                  ORDER BY returned.dispensation_id DESC,returned.returned_at_utc DESC) AS rn
        FROM returned CROSS APPLY dbo.fn_medicine_return_refund(returned.dispensation_id) src
    )
    SELECT CONVERT(varchar(36),d.public_id) AS publicId,e.encounter_code AS encounterCode,
           pat.patient_code AS patientCode,pat.full_name AS patientName,
           (SELECT STRING_AGG(CONVERT(nvarchar(max),CONCAT(pi.medicine_name_snapshot,N' × ',CONVERT(float,mr.quantity))),N', ')
            FROM dbo.medicine_returns mr JOIN dbo.dispensation_items di ON di.dispensation_item_id=mr.dispensation_item_id
            JOIN dbo.prescription_items pi ON pi.prescription_item_id=di.prescription_item_id
            WHERE di.dispensation_id=due.dispensation_id) AS returnedItems,
           due.returned_at_utc AS returnedAtUtc,inv.invoice_number AS invoiceNumber,
           p.payment_number AS paymentNumber,p.payment_method AS paymentMethod,CONVERT(varchar(30),due.amount) AS refundableAmount
    FROM due JOIN dbo.dispensations d ON d.dispensation_id=due.dispensation_id
    JOIN dbo.prescriptions rx ON rx.prescription_id=d.prescription_id JOIN dbo.encounters e ON e.encounter_id=rx.encounter_id
    JOIN dbo.patients pat ON pat.patient_id=rx.patient_id JOIN dbo.payments p ON p.payment_id=due.payment_id
    LEFT JOIN dbo.invoices inv ON inv.invoice_id=due.invoice_id
    WHERE due.rn=1 ORDER BY due.returned_at_utc,d.dispensation_id;
END;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_refund_medicine_return
    @actor_user_id bigint,@dispensation_public_id uniqueidentifier,@amount decimal(19,2),@refund_method varchar(20),
    @external_transaction_id nvarchar(150)=NULL,@reason nvarchar(500),@idempotency_key uniqueidentifier,
    @refund_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @dispensation_id bigint,@branch_id bigint,@encounter_id bigint;
    SELECT @dispensation_id=d.dispensation_id,@branch_id=d.branch_id,@encounter_id=rx.encounter_id
    FROM dbo.dispensations d JOIN dbo.prescriptions rx ON rx.prescription_id=d.prescription_id
    WHERE d.public_id=@dispensation_public_id;
    IF @dispensation_id IS NULL THROW 54122,N'Phiên cấp thuốc không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'PAYMENT_REFUND',@branch_id;
    SET @reason=TRIM(@reason); SET @external_transaction_id=NULLIF(TRIM(@external_transaction_id),N''); SET @refund_public_id=NULL;
    IF @amount IS NULL OR @amount<=0 OR @idempotency_key IS NULL OR LEN(COALESCE(@reason,N''))<10
       OR @refund_method IS NULL OR @refund_method NOT IN ('CASH','CARD','BANK_TRANSFER','EWALLET','OTHER')
       OR (@refund_method<>'CASH' AND @external_transaction_id IS NULL)
        THROW 54121,N'Thông tin hoàn tiền không hợp lệ.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @lock int,@resource nvarchar(255)=CONCAT(N'encounter-billing:',@encounter_id);
        EXEC @lock=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @lock<0 THROW 54103,N'Đang xử lý khoản thu của lượt khám. Thử lại.',1;
        IF EXISTS (SELECT 1 FROM dbo.payment_refunds WITH (UPDLOCK,HOLDLOCK) WHERE idempotency_key=@idempotency_key)
        BEGIN
            SELECT @refund_public_id=pr.public_id FROM dbo.payment_refunds pr
            WHERE pr.idempotency_key=@idempotency_key AND pr.amount=@amount AND pr.refund_method=@refund_method
              AND COALESCE(pr.external_transaction_id,N'')=COALESCE(@external_transaction_id,N'')
              AND pr.reason=@reason AND pr.refunded_by_user_id=@actor_user_id
              AND (EXISTS (SELECT 1 FROM dbo.dispensation_prepayments dp
                           WHERE dp.payment_id=pr.payment_id AND dp.dispensation_id=@dispensation_id)
                   OR EXISTS (SELECT 1 FROM dbo.payment_allocations pa JOIN dbo.invoices i ON i.invoice_id=pa.invoice_id
                              WHERE pa.payment_id=pr.payment_id AND i.encounter_id=@encounter_id));
            IF @refund_public_id IS NULL THROW 54127,N'Khóa thử lại đã dùng với dữ liệu khác.',1;
            COMMIT TRANSACTION; RETURN;
        END;
        -- Khóa hóa đơn trước khi đọc số dư để không hoàn xen giữa một lần thu hoặc hoàn khác.
        DECLARE @locked_invoice bigint=(SELECT TOP(1) invoice_id FROM dbo.invoices WHERE encounter_id=@encounter_id AND is_active_invoice=1);
        IF @locked_invoice IS NOT NULL
        BEGIN
            SET @resource=CONCAT(N'invoice-payment:',@locked_invoice);
            EXEC @lock=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
            IF @lock<0 THROW 54103,N'Đang xử lý thanh toán hóa đơn. Thử lại.',1;
        END;
        DECLARE @allocation_id bigint,@payment_id bigint,@due decimal(19,2),@refund_id bigint;
        SELECT TOP(1) @allocation_id=payment_allocation_id,@payment_id=payment_id,@due=amount
        FROM dbo.fn_medicine_return_refund(@dispensation_id);
        IF @payment_id IS NULL THROW 54128,N'Không còn tiền phải hoàn cho lần trả thuốc này.',1;
        IF @amount<>@due THROW 54129,N'Số tiền phải hoàn đã thay đổi.',1;
        IF @allocation_id IS NOT NULL
            EXEC dbo.sp_refund_payment_allocation @actor_user_id,@allocation_id,@amount,@refund_method,
                 @external_transaction_id,@idempotency_key,@reason,@refund_id OUTPUT;
        ELSE
        BEGIN
            DECLARE @business_date date,@number varchar(40);
            EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
            EXEC dbo.sp_next_document_number @branch_id,'REFUND',@business_date,'HT',@number OUTPUT;
            INSERT dbo.payment_refunds(refund_number,payment_id,amount,refund_method,status,external_transaction_id,
                idempotency_key,reason,refunded_by_user_id)
            VALUES(@number,@payment_id,@amount,@refund_method,'SUCCEEDED',@external_transaction_id,
                @idempotency_key,@reason,@actor_user_id);
            SET @refund_id=SCOPE_IDENTITY();
        END;
        SELECT @refund_public_id=public_id FROM dbo.payment_refunds WHERE payment_refund_id=@refund_id;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@refund_public_id),
                @audit_json nvarchar(max)=CONCAT(N'{"dispensationPublicId":"',CONVERT(varchar(36),@dispensation_public_id),
                    N'","amount":"',@amount,N'","reason":"',STRING_ESCAPE(@reason,'json'),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'MEDICINE_RETURN_REFUNDED','PAYMENT_REFUND',@entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO
GRANT EXECUTE ON dbo.sp_clinic_return_medicine TO clinic_api_executor;
GRANT EXECUTE ON dbo.sp_clinic_list_medicine_return_refunds TO clinic_api_executor;
GRANT EXECUTE ON dbo.sp_clinic_refund_medicine_return TO clinic_api_executor;
GO
