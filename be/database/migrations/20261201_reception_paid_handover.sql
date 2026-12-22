-- Reception collects medication charges before the patient may receive prepared medicines.
-- Preparation keeps the existing batch-price snapshots and stock ledger intact.
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER FUNCTION dbo.fn_clinic_service_payment_number(@service_id bigint)
RETURNS varchar(40)
AS
BEGIN
  DECLARE @encounter_id bigint,@amount decimal(19,2),@number varchar(40);
  SELECT @encounter_id=encounter_id,@amount=line_amount FROM dbo.encounter_services WHERE encounter_service_id=@service_id;
  SELECT TOP(1) @number=p.payment_number FROM dbo.payments p
  OUTER APPLY(SELECT SUM(pr.amount) AS amount FROM dbo.payment_refunds pr WHERE pr.payment_id=p.payment_id AND pr.status='SUCCEEDED') refunds
  WHERE p.status='SUCCEEDED' AND p.amount-COALESCE(refunds.amount,0)>=@amount AND (
    EXISTS(SELECT 1 FROM dbo.encounter_service_prepayments esp WHERE esp.encounter_service_id=@service_id AND esp.payment_id=p.payment_id)
    OR (@service_id=(SELECT MIN(encounter_service_id) FROM dbo.encounter_services WHERE encounter_id=@encounter_id)
      AND EXISTS(SELECT 1 FROM dbo.registration_prepayments rp WHERE rp.encounter_id=@encounter_id AND rp.payment_id=p.payment_id)))
  ORDER BY p.payment_id;
  IF @number IS NULL SELECT TOP(1) @number=i.invoice_number FROM dbo.invoices i JOIN dbo.v_invoice_balances bal ON bal.invoice_id=i.invoice_id
    WHERE i.encounter_id=@encounter_id AND i.is_active_invoice=1 AND i.status='PAID' AND bal.balance_due=0;
  RETURN @number;
END;
GO
IF COL_LENGTH('dbo.dispensations','handed_over_at_utc') IS NULL
  ALTER TABLE dbo.dispensations ADD handed_over_at_utc datetime2(3) NULL,
    handed_over_by_user_id bigint NULL REFERENCES dbo.users(user_id);
GO
IF OBJECT_ID('dbo.dispensation_prepayments','U') IS NULL
BEGIN
  CREATE TABLE dbo.dispensation_prepayments (
    receipt_id bigint IDENTITY PRIMARY KEY, dispensation_id bigint NOT NULL REFERENCES dbo.dispensations(dispensation_id),
    payment_id bigint NULL REFERENCES dbo.payments(payment_id), receipt_number varchar(40) NOT NULL UNIQUE,
    amount decimal(19,2) NOT NULL CHECK(amount>=0), received_by_user_id bigint NOT NULL REFERENCES dbo.users(user_id),
    idempotency_key uniqueidentifier NOT NULL UNIQUE, request_hash binary(32) NOT NULL,
    created_at_utc datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME(),
    applied_invoice_id bigint NULL REFERENCES dbo.invoices(invoice_id)
  );
  CREATE UNIQUE INDEX UX_dispensation_prepayments_payment ON dbo.dispensation_prepayments(payment_id) WHERE payment_id IS NOT NULL;
END;
GO
CREATE OR ALTER VIEW dbo.v_dispensation_payment_status
AS
SELECT d.dispensation_id,d.prescription_id,d.branch_id,d.status,d.handed_over_at_utc,d.handed_over_by_user_id,
  COALESCE(lines.amount,0) AS amount,COALESCE(funds.amount,0) AS paid_amount,
  COALESCE(lines.amount,0)-COALESCE(funds.amount,0) AS balance_due,
  last_receipt.receipt_number,last_receipt.payment_id,last_receipt.created_at_utc AS paid_at_utc,
  CAST(CASE WHEN lines.line_count>0 AND COALESCE(lines.amount,0)=COALESCE(funds.amount,0)
    AND (last_receipt.receipt_number IS NOT NULL OR invoice.invoice_number IS NOT NULL) THEN 1 ELSE 0 END AS bit) AS payment_cleared,
  invoice.invoice_number AS paid_invoice_number
FROM dbo.dispensations d
JOIN dbo.prescriptions rx ON rx.prescription_id=d.prescription_id
OUTER APPLY (SELECT SUM(ROUND(di.quantity*di.unit_price_snapshot,2)) AS amount,COUNT_BIG(*) AS line_count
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
    CONVERT(varchar(30),CASE WHEN ps.paid_invoice_number IS NOT NULL THEN 0 ELSE COALESCE(ps.balance_due,0) END) AS balanceDue,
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
CREATE OR ALTER PROCEDURE dbo.sp_clinic_pay_medicine_at_reception
  @actor_user_id bigint,@dispensation_public_id uniqueidentifier,@expected_amount decimal(19,2),
  @payment_method varchar(20),@external_transaction_id nvarchar(150)=NULL,@idempotency_key uniqueidentifier
AS
BEGIN
  SET NOCOUNT ON; SET XACT_ABORT ON;
  DECLARE @id bigint,@branch_id bigint,@patient_id bigint,@encounter_id bigint,@rx_id bigint;
  SELECT @id=d.dispensation_id,@branch_id=d.branch_id,@patient_id=rx.patient_id,@encounter_id=rx.encounter_id,@rx_id=rx.prescription_id
    FROM dbo.dispensations d JOIN dbo.prescriptions rx ON rx.prescription_id=d.prescription_id WHERE d.public_id=@dispensation_public_id;
  IF @id IS NULL THROW 54101,N'Phiên soạn thuốc không tồn tại.',1;
  EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CREATE',@branch_id;
  SET @external_transaction_id=NULLIF(TRIM(@external_transaction_id),N'');
  IF @idempotency_key IS NULL OR @expected_amount<0 OR @expected_amount IS NULL
    OR @payment_method NOT IN('CASH','CARD','BANK_TRANSFER','EWALLET','OTHER')
    OR (@payment_method<>'CASH' AND @external_transaction_id IS NULL) THROW 54102,N'Thông tin thanh toán không hợp lệ.',1;
  DECLARE @hash binary(32)=HASHBYTES('SHA2_256',CONCAT(@dispensation_public_id,'|',@actor_user_id,'|',@expected_amount,'|',@payment_method,'|',@external_transaction_id)),
    @old_hash binary(32),@amount decimal(19,2),@paid decimal(19,2),@status varchar(20),@receipt varchar(40),@payment_id bigint,@lock int;
  BEGIN TRY
    BEGIN TRANSACTION;
    DECLARE @resource nvarchar(255)=CONCAT('encounter-billing:',@encounter_id);
    EXEC @lock=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
    IF @lock<0 THROW 54103,N'Đang xử lý khoản thu của lượt khám. Thử lại.',1;
    SELECT @old_hash=request_hash FROM dbo.dispensation_prepayments WITH(UPDLOCK,HOLDLOCK) WHERE idempotency_key=@idempotency_key;
    IF @old_hash IS NOT NULL
    BEGIN
      IF @old_hash<>@hash THROW 54104,N'Khóa thử lại đã dùng với dữ liệu khác.',1;
      COMMIT TRANSACTION; RETURN;
    END;
    IF EXISTS(SELECT 1 FROM dbo.payments WITH(UPDLOCK,HOLDLOCK) WHERE idempotency_key=@idempotency_key)
      THROW 54104,N'Khóa thanh toán đã được sử dụng.',1;
    IF EXISTS(SELECT 1 FROM dbo.invoices WHERE encounter_id=@encounter_id AND is_active_invoice=1 AND status<>'DRAFT')
      THROW 54105,N'Hóa đơn đã phát hành. Đối chiếu thanh toán hóa đơn hiện có, không thu thêm khoản ứng trước.',1;
    DECLARE @business_date date;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    IF EXISTS(SELECT 1 FROM dbo.prescriptions WHERE prescription_id=@rx_id AND (status IN('CANCELLED','EXPIRED') OR valid_until<@business_date))
      THROW 54105,N'Đơn thuốc đã hủy hoặc hết hạn. Không được thu tiền.',1;
    SELECT @status=status FROM dbo.dispensations WITH(UPDLOCK,HOLDLOCK) WHERE dispensation_id=@id;
    IF @status<>'COMPLETED' THROW 54105,N'Nhà thuốc chưa soạn xong. Chưa thể thu tiền.',1;
    IF NOT EXISTS(SELECT 1 FROM dbo.dispensation_items di WHERE di.dispensation_id=@id
      AND NOT EXISTS(SELECT 1 FROM dbo.dispensation_item_reversals r WHERE r.dispensation_item_id=di.dispensation_item_id))
      THROW 54105,N'Phiếu soạn không còn thuốc hiệu lực. Không được thu tiền.',1;
    SELECT @amount=amount,@paid=paid_amount FROM dbo.v_dispensation_payment_status WHERE dispensation_id=@id;
    IF EXISTS(SELECT 1 FROM dbo.dispensations WHERE dispensation_id=@id AND handed_over_at_utc IS NOT NULL)
      THROW 54105,N'Thuốc đã giao. Không được thu thêm cho phiên này.',1;
    IF EXISTS(SELECT 1 FROM dbo.v_dispensation_payment_status WHERE dispensation_id=@id AND payment_cleared=1)
      THROW 54106,N'Đã thanh toán. Tải lại và in phiếu thu.',1;
    SET @amount=@amount-@paid;
    IF @amount<0 OR @amount<>@expected_amount THROW 54107,N'Số tiền đã thay đổi. Đối chiếu lại trước khi thu.',1;
    DECLARE @business_day date;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_day OUTPUT;
    EXEC dbo.sp_next_document_number @branch_id,'PAYMENT',@business_day,'TT',@receipt OUTPUT;
    IF @amount>0
    BEGIN
      INSERT dbo.payments(payment_number,branch_id,patient_id,amount,payment_method,status,external_transaction_id,idempotency_key,received_by_user_id,notes)
      VALUES(@receipt,@branch_id,@patient_id,@amount,@payment_method,'SUCCEEDED',@external_transaction_id,@idempotency_key,@actor_user_id,N'Thu tiền thuốc tại lễ tân trước khi giao thuốc');
      SET @payment_id=SCOPE_IDENTITY();
    END;
    INSERT dbo.dispensation_prepayments(dispensation_id,payment_id,receipt_number,amount,received_by_user_id,idempotency_key,request_hash)
      VALUES(@id,@payment_id,@receipt,@amount,@actor_user_id,@idempotency_key,@hash);
    DECLARE @entity varchar(100)=CONVERT(varchar(36),@dispensation_public_id),
      @audit nvarchar(max)=CONCAT(N'{"receiptNumber":"',@receipt,N'","amount":"',@amount,N'"}');
    EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'MEDICINE_PAYMENT_RECEIVED','DISPENSATION',@entity,NULL,@audit;
    COMMIT TRANSACTION;
  END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_handover_medicine
  @actor_user_id bigint,@dispensation_public_id uniqueidentifier,@payment_receipt_checked bit,@receipt_number varchar(40),@allergy_override_reason nvarchar(500)=NULL
AS
BEGIN
  SET NOCOUNT ON; SET XACT_ABORT ON;
  DECLARE @id bigint,@branch_id bigint,@encounter_id bigint,@rx_id bigint;
  SELECT @id=d.dispensation_id,@branch_id=d.branch_id,@encounter_id=rx.encounter_id,@rx_id=rx.prescription_id
    FROM dbo.dispensations d JOIN dbo.prescriptions rx ON rx.prescription_id=d.prescription_id WHERE d.public_id=@dispensation_public_id;
  IF @id IS NULL THROW 54101,N'Phiên soạn thuốc không tồn tại.',1;
  EXEC dbo.sp_assert_permission @actor_user_id,'PHARMACY_DISPENSE',@branch_id;
  IF COALESCE(@payment_receipt_checked,0)<>1 OR NULLIF(TRIM(@receipt_number),'') IS NULL
    THROW 54108,N'Cần đối chiếu phiếu có dấu đỏ đã thanh toán tại lễ tân.',1;
  BEGIN TRY
    BEGIN TRANSACTION;
    DECLARE @lock int,@resource nvarchar(255)=CONCAT('encounter-billing:',@encounter_id),@business_date date;
    EXEC @lock=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
    IF @lock<0 THROW 54103,N'Đang xử lý thanh toán. Thử lại.',1;
    IF EXISTS(SELECT 1 FROM dbo.dispensations WITH(UPDLOCK,HOLDLOCK) WHERE dispensation_id=@id AND handed_over_at_utc IS NOT NULL)
    BEGIN COMMIT TRANSACTION; RETURN; END;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    IF EXISTS(SELECT 1 FROM dbo.prescriptions WITH(UPDLOCK,HOLDLOCK) WHERE prescription_id=@rx_id AND (status IN('CANCELLED','EXPIRED') OR valid_until<@business_date))
      THROW 54105,N'Đơn đã hết hạn hoặc bị hủy. Không thể giao thuốc.',1;
    IF NOT EXISTS(SELECT 1 FROM dbo.dispensation_items di WHERE di.dispensation_id=@id
      AND NOT EXISTS(SELECT 1 FROM dbo.dispensation_item_reversals r WHERE r.dispensation_item_id=di.dispensation_item_id))
      THROW 54105,N'Phiếu soạn không còn thuốc hiệu lực. Không thể giao thuốc.',1;
    IF NOT EXISTS(SELECT 1 FROM dbo.v_dispensation_payment_status WITH(HOLDLOCK) WHERE dispensation_id=@id AND status='COMPLETED'
      AND ((payment_cleared=1 AND receipt_number=@receipt_number) OR paid_invoice_number=@receipt_number))
      THROW 54109,N'Chưa đủ tiền thuốc hoặc phiếu không khớp. Bệnh nhân cần thanh toán tại lễ tân và lấy dấu đỏ trước khi nhận thuốc.',1;
    IF EXISTS(SELECT 1 FROM dbo.dispensation_items di JOIN dbo.medicine_batches mb ON mb.medicine_batch_id=di.medicine_batch_id
      WHERE di.dispensation_id=@id AND NOT EXISTS(SELECT 1 FROM dbo.dispensation_item_reversals r WHERE r.dispensation_item_id=di.dispensation_item_id)
      AND (mb.status<>'AVAILABLE' OR mb.expiry_date<=@business_date))
      THROW 54111,N'Lô thuốc đã hết hạn hoặc bị thu hồi sau khi soạn. Không giao thuốc; đối chiếu hoàn tiền và soạn lại.',1;
    IF EXISTS(SELECT 1 FROM dbo.dispensation_items di JOIN dbo.prescription_items pi ON pi.prescription_item_id=di.prescription_item_id
      JOIN dbo.prescriptions rx ON rx.prescription_id=pi.prescription_id
      JOIN dbo.medicine_allergens ma ON ma.medicine_id=pi.medicine_id AND ma.is_active=1
      JOIN dbo.allergens a ON a.allergen_id=ma.allergen_id AND a.is_active=1
      JOIN dbo.patient_allergies pa ON pa.patient_id IN(SELECT patient_id FROM dbo.v_patient_identity_members WHERE canonical_patient_id=
        (SELECT canonical_patient_id FROM dbo.v_patient_identity_members WHERE patient_id=rx.patient_id))
        AND pa.is_active=1 AND pa.allergy_type='DRUG' AND (pa.allergen_id=a.allergen_id OR (pa.allergen_id IS NULL AND TRIM(pa.allergen_name)=a.canonical_name))
      WHERE di.dispensation_id=@id AND NOT EXISTS(SELECT 1 FROM dbo.dispensation_item_reversals r WHERE r.dispensation_item_id=di.dispensation_item_id))
    BEGIN
      IF LEN(TRIM(COALESCE(@allergy_override_reason,N'')))<10 THROW 54112,N'Cần xác nhận lại cảnh báo dị ứng trước khi giao thuốc.',1;
      EXEC dbo.sp_assert_permission @actor_user_id,'PHARMACY_ALLERGY_OVERRIDE',@branch_id;
    END;
    UPDATE dbo.dispensations SET handed_over_at_utc=SYSUTCDATETIME(),handed_over_by_user_id=@actor_user_id WHERE dispensation_id=@id;
    DECLARE @entity varchar(100)=CONVERT(varchar(36),@dispensation_public_id),@audit nvarchar(max)=CONCAT(N'{"receiptNumber":"',STRING_ESCAPE(@receipt_number,'json'),N'","paymentReceiptChecked":true}');
    IF NULLIF(TRIM(@allergy_override_reason),N'') IS NOT NULL SET @audit=JSON_MODIFY(@audit,'$.allergyOverrideReason',@allergy_override_reason);
    EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'MEDICINE_HANDED_OVER','DISPENSATION',@entity,NULL,@audit;
    COMMIT TRANSACTION;
  END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_refund_medicine_prepayment
  @actor_user_id bigint,@dispensation_public_id uniqueidentifier,@payment_public_id uniqueidentifier,
  @amount decimal(19,2),@refund_method varchar(20),@external_transaction_id nvarchar(150)=NULL,
  @reason nvarchar(500),@idempotency_key uniqueidentifier
AS
BEGIN
  SET NOCOUNT ON; SET XACT_ABORT ON;
  DECLARE @id bigint,@branch_id bigint,@encounter_id bigint,@payment_id bigint,@paid decimal(19,2),@refunded decimal(19,2),@lock int;
  SELECT @id=d.dispensation_id,@branch_id=d.branch_id,@encounter_id=rx.encounter_id FROM dbo.dispensations d
    JOIN dbo.prescriptions rx ON rx.prescription_id=d.prescription_id WHERE d.public_id=@dispensation_public_id;
  IF @id IS NULL THROW 54101,N'Phiên soạn thuốc không tồn tại.',1;
  EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CREATE',@branch_id;
  IF @amount<=0 OR @idempotency_key IS NULL OR LEN(TRIM(COALESCE(@reason,N'')))<10
    OR @refund_method NOT IN('CASH','CARD','BANK_TRANSFER','EWALLET','OTHER')
    OR (@refund_method<>'CASH' AND NULLIF(TRIM(@external_transaction_id),N'') IS NULL) THROW 54102,N'Thông tin hoàn tiền không hợp lệ.',1;
  BEGIN TRY
    BEGIN TRANSACTION;
    DECLARE @resource nvarchar(255)=CONCAT('encounter-billing:',@encounter_id);
    EXEC @lock=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
    IF @lock<0 THROW 54103,N'Đang xử lý khoản thu. Thử lại.',1;
    SELECT @payment_id=p.payment_id,@paid=p.amount FROM dbo.dispensation_prepayments dp
      JOIN dbo.payments p ON p.payment_id=dp.payment_id AND p.status='SUCCEEDED'
      WHERE dp.dispensation_id=@id AND p.public_id=@payment_public_id;
    IF @payment_id IS NULL THROW 54101,N'Không tìm thấy khoản thu thuốc của phiên này.',1;
    IF EXISTS(SELECT 1 FROM dbo.payment_refunds WITH(UPDLOCK,HOLDLOCK) WHERE idempotency_key=@idempotency_key)
    BEGIN
      IF NOT EXISTS(SELECT 1 FROM dbo.payment_refunds WHERE idempotency_key=@idempotency_key AND payment_id=@payment_id
        AND amount=@amount AND refund_method=@refund_method AND COALESCE(external_transaction_id,N'')=COALESCE(@external_transaction_id,N'')
        AND reason=@reason AND refunded_by_user_id=@actor_user_id) THROW 54104,N'Khóa thử lại đã dùng với dữ liệu khác.',1;
      COMMIT TRANSACTION; RETURN;
    END;
    IF EXISTS(SELECT 1 FROM dbo.dispensations WHERE dispensation_id=@id AND handed_over_at_utc IS NOT NULL)
      OR EXISTS(SELECT 1 FROM dbo.payment_allocations WHERE payment_id=@payment_id)
      THROW 54105,N'Thuốc đã giao hoặc khoản thu đã đối trừ vào hóa đơn. Xử lý trả thuốc và hoàn tiền theo hóa đơn.',1;
    SELECT @refunded=COALESCE(SUM(amount),0) FROM dbo.payment_refunds WHERE payment_id=@payment_id AND status='SUCCEEDED';
    IF @amount>@paid-@refunded THROW 54110,N'Số tiền hoàn vượt số còn được hoàn.',1;
    DECLARE @business_date date,@number varchar(40);
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    EXEC dbo.sp_next_document_number @branch_id,'REFUND',@business_date,'HT',@number OUTPUT;
    INSERT dbo.payment_refunds(refund_number,payment_id,amount,refund_method,status,external_transaction_id,idempotency_key,reason,refunded_by_user_id)
      VALUES(@number,@payment_id,@amount,@refund_method,'SUCCEEDED',NULLIF(TRIM(@external_transaction_id),N''),@idempotency_key,@reason,@actor_user_id);
    DECLARE @entity varchar(100)=CONVERT(varchar(36),@payment_public_id);
    EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'MEDICINE_PREPAYMENT_REFUNDED','PAYMENT',@entity;
    COMMIT TRANSACTION;
  END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_start_encounter
  @actor_user_id bigint,@encounter_public_id uniqueidentifier,@room_public_id uniqueidentifier=NULL,
  @queue_bypass_reason nvarchar(500)=NULL,@payment_receipt_checked bit=0
AS
BEGIN
  SET NOCOUNT ON; SET XACT_ABORT ON;
  DECLARE @encounter_id bigint=(SELECT encounter_id FROM dbo.encounters WHERE public_id=@encounter_public_id),
    @room_id bigint=(SELECT room_id FROM dbo.rooms WHERE public_id=@room_public_id),@service_id bigint,@amount decimal(19,2),@paid decimal(19,2)=0,@lock int;
  IF @encounter_id IS NULL THROW 53802,N'Lượt khám không tồn tại.',1;
  IF @room_public_id IS NOT NULL AND @room_id IS NULL THROW 53804,N'Phòng không tồn tại.',1;
  BEGIN TRY
    BEGIN TRANSACTION;
    DECLARE @resource nvarchar(255)=CONCAT('encounter-billing:',@encounter_id);
    EXEC @lock=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
    IF @lock<0 THROW 54103,N'Đang đối chiếu thanh toán. Thử lại.',1;
    EXEC dbo.sp_start_encounter @actor_user_id=@actor_user_id,@encounter_id=@encounter_id,@room_id=@room_id,@queue_bypass_reason=@queue_bypass_reason;
    IF COALESCE(@payment_receipt_checked,0)<>1 THROW 54108,N'Cần đối chiếu phiếu có dấu đỏ đã thanh toán trước khi khám.',1;
    SELECT TOP(1) @service_id=encounter_service_id,@amount=line_amount FROM dbo.encounter_services
      WHERE encounter_id=@encounter_id AND status<>'CANCELLED' ORDER BY encounter_service_id;
    IF @service_id IS NULL THROW 54109,N'Không tìm thấy dịch vụ cần đối chiếu thanh toán.',1;
    SELECT @paid=COALESCE(SUM(p.amount-COALESCE(refunds.amount,0)),0) FROM (
      SELECT payment_id FROM dbo.registration_prepayments WHERE encounter_id=@encounter_id
      UNION SELECT payment_id FROM dbo.encounter_service_prepayments WHERE encounter_service_id=@service_id
    ) funds JOIN dbo.payments p WITH(UPDLOCK,HOLDLOCK) ON p.payment_id=funds.payment_id AND p.status='SUCCEEDED'
    OUTER APPLY(SELECT SUM(pr.amount) AS amount FROM dbo.payment_refunds pr WITH(HOLDLOCK) WHERE pr.payment_id=p.payment_id AND pr.status='SUCCEEDED') refunds;
    IF @paid<@amount AND NOT EXISTS(SELECT 1 FROM dbo.invoices i JOIN dbo.v_invoice_balances bal ON bal.invoice_id=i.invoice_id
      WHERE i.encounter_id=@encounter_id AND i.is_active_invoice=1 AND i.status='PAID' AND bal.balance_due=0)
      THROW 54109,N'Dịch vụ chưa thanh toán đủ. Bệnh nhân cần đến lễ tân thanh toán và lấy dấu đỏ trước khi khám.',1;
    COMMIT TRANSACTION;
  END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO
GRANT EXECUTE ON dbo.sp_clinic_list_medicine_payments TO clinic_api_executor;
GRANT EXECUTE ON dbo.sp_clinic_pay_medicine_at_reception TO clinic_api_executor;
GRANT EXECUTE ON dbo.sp_clinic_refund_medicine_prepayment TO clinic_api_executor;
GRANT EXECUTE ON dbo.sp_clinic_handover_medicine TO clinic_api_executor;
GO

-- Invoice integration for medication payments collected at reception.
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
        SELECT p.amount FROM dbo.encounter_service_prepayments esp
        JOIN dbo.encounter_services es ON es.encounter_service_id=esp.encounter_service_id
        JOIN dbo.payments p ON p.payment_id=esp.payment_id AND p.status='SUCCEEDED'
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

CREATE OR ALTER PROCEDURE dbo.sp_clinic_order_encounter_service
    @actor_user_id bigint,@encounter_public_id uniqueidentifier,@service_public_id uniqueidentifier,
    @quantity decimal(12,3)=1,@notes nvarchar(1000)=NULL,@encounter_service_public_id uniqueidentifier OUTPUT,
    @requires_prepayment bit=0
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    BEGIN TRY
    BEGIN TRANSACTION;
    DECLARE @encounter_id bigint=(SELECT encounter_id FROM dbo.encounters WHERE public_id=@encounter_public_id),
            @service_id bigint=(SELECT service_id FROM dbo.services WHERE public_id=@service_public_id),@encounter_service_id bigint;
    IF @encounter_id IS NULL THROW 53802,N'Lượt khám không tồn tại.',1;
    IF @service_id IS NULL THROW 53803,N'Dịch vụ không tồn tại.',1;
    EXEC dbo.sp_order_encounter_service @actor_user_id=@actor_user_id,@encounter_id=@encounter_id,
        @service_id=@service_id,@quantity=@quantity,@notes=@notes,@encounter_service_id=@encounter_service_id OUTPUT,
        @requires_prepayment=1;
    UPDATE dbo.encounter_services SET requires_prepayment=CASE WHEN line_amount>0 THEN 1 ELSE 0 END WHERE encounter_service_id=@encounter_service_id;
    SELECT @encounter_service_public_id=public_id FROM dbo.encounter_services WHERE encounter_service_id=@encounter_service_id;
    COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_service_prepayments
    @actor_user_id bigint,@branch_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1);
    IF @branch_id IS NULL THROW 53810,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    SELECT TOP (200) CONVERT(varchar(36),es.public_id) AS publicId,
           CONVERT(varchar(36),e.public_id) AS encounterPublicId,e.encounter_code AS encounterCode,
           p.full_name AS patientName,p.patient_code AS patientCode,
           es.service_name_snapshot AS serviceName,es.service_code_snapshot AS serviceCode,
           CONVERT(varchar(30),es.line_amount) AS amount,es.status,
           q.display_number AS displayNumber,d_emp.full_name AS doctorName,
           CONVERT(varchar(36),dest.public_id) AS destinationRoomPublicId,es.destination_room_name_snapshot AS destinationRoomName,
           es.destination_location_snapshot AS destinationRoomLocation,
           dbo.fn_clinic_service_payment_number(es.encounter_service_id) AS paymentNumber,pay.paid_at_utc AS paidAtUtc
    FROM dbo.encounter_services es
    LEFT JOIN dbo.rooms dest ON dest.room_id=es.destination_room_id
    JOIN dbo.encounters e ON e.encounter_id=es.encounter_id
    JOIN dbo.patients p ON p.patient_id=e.patient_id
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees d_emp ON d_emp.employee_id=d.employee_id
    LEFT JOIN dbo.queue_tickets q ON q.encounter_id=e.encounter_id
    LEFT JOIN dbo.encounter_service_prepayments esp ON esp.encounter_service_id=es.encounter_service_id
    LEFT JOIN dbo.payments pay ON pay.payment_id=esp.payment_id AND pay.status='SUCCEEDED'
    WHERE e.branch_id=@branch_id AND e.status IN ('IN_PROGRESS','COMPLETED','SIGNED') AND (es.requires_prepayment=1 OR (es.service_type_snapshot<>'CONSULTATION' AND es.line_amount>0 AND es.status IN('ORDERED','IN_PROGRESS')))
      AND es.status IN ('ORDERED','IN_PROGRESS','COMPLETED')
    ORDER BY CASE WHEN pay.payment_id IS NULL THEN 0 ELSE 1 END,es.ordered_at_utc DESC;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_record_service_prepayment
    @actor_user_id bigint,@encounter_service_public_id uniqueidentifier,
    @payment_method varchar(20),@external_transaction_id nvarchar(150)=NULL,
    @idempotency_key uniqueidentifier,@payment_public_id uniqueidentifier OUTPUT,
    @expected_amount decimal(19,2)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET @payment_public_id=NULL;
    IF @expected_amount<0 THROW 53810,N'Số tiền xác nhận không hợp lệ.',1;
    SET @external_transaction_id=NULLIF(TRIM(@external_transaction_id),N'');
    IF @payment_method NOT IN ('CASH','CARD','BANK_TRANSFER','EWALLET','OTHER')
      OR (@payment_method<>'CASH' AND @external_transaction_id IS NULL)
        THROW 53810,N'Phương thức thanh toán không hợp lệ.',1;
    DECLARE @branch_id bigint,@patient_id bigint,@service_id bigint,@encounter_status varchar(20),
            @service_status varchar(20),@amount decimal(19,2),@requires_prepayment bit;
    SELECT @service_id=es.encounter_service_id,@branch_id=e.branch_id,@patient_id=e.patient_id
    FROM dbo.encounter_services es JOIN dbo.encounters e ON e.encounter_id=es.encounter_id
    WHERE es.public_id=@encounter_service_public_id;
    IF @service_id IS NULL THROW 53803,N'Chỉ định không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    BEGIN TRY
      BEGIN TRANSACTION;
      DECLARE @existing_payment_id uniqueidentifier,@existing_service_id bigint,
              @existing_method varchar(20),@existing_transaction_id nvarchar(150),@existing_actor_id bigint,@existing_amount decimal(19,2);
      -- Lock the globally unique payment key before locking the order. A retry must
      -- refer to the same order, operator and payment details, even after completion.
      SELECT @existing_payment_id=p.public_id,@existing_service_id=esp.encounter_service_id,
             @existing_method=p.payment_method,@existing_transaction_id=p.external_transaction_id,
             @existing_actor_id=p.received_by_user_id,@existing_amount=p.amount
      FROM dbo.payments p WITH (UPDLOCK,HOLDLOCK)
      LEFT JOIN dbo.encounter_service_prepayments esp ON esp.payment_id=p.payment_id
      WHERE p.idempotency_key=@idempotency_key;
      IF @existing_payment_id IS NOT NULL
      BEGIN
        IF @existing_service_id IS NULL OR @existing_service_id<>@service_id
          OR (@expected_amount IS NOT NULL AND @expected_amount<>@existing_amount)
          OR @existing_method<>@payment_method OR @existing_actor_id<>@actor_user_id
          OR COALESCE(@existing_transaction_id,N'')<>COALESCE(@external_transaction_id,N'')
            THROW 53814,N'Khóa thu tiền đã dùng với dữ liệu khác.',1;
        SET @payment_public_id=@existing_payment_id;
        COMMIT TRANSACTION;
        RETURN;
      END;
      SELECT @service_status=es.status,@amount=es.line_amount,@requires_prepayment=es.requires_prepayment,
             @encounter_status=e.status
      FROM dbo.encounter_services es WITH (UPDLOCK,HOLDLOCK)
      JOIN dbo.encounters e WITH (UPDLOCK,HOLDLOCK) ON e.encounter_id=es.encounter_id
      WHERE es.encounter_service_id=@service_id;
      IF dbo.fn_clinic_service_payment_number(@service_id) IS NOT NULL
          THROW 53822,N'Chỉ định này đã được thu tiền.',1;
      IF @encounter_status<>'IN_PROGRESS' OR @service_status NOT IN ('ORDERED','IN_PROGRESS')
        OR (@requires_prepayment<>1 AND EXISTS(SELECT 1 FROM dbo.encounter_services WHERE encounter_service_id=@service_id AND service_type_snapshot='CONSULTATION')) OR @amount<=0
          THROW 53823,N'Chỉ định không còn ở trạng thái chờ thu.',1;
      IF @expected_amount IS NOT NULL AND @amount<>@expected_amount
          THROW 53824,N'Số tiền chỉ định đã thay đổi. Chưa ghi khoản thu.',1;
      DECLARE @business_date date,@payment_number varchar(40);
      EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
      EXEC dbo.sp_next_document_number @branch_id,'PAYMENT',@business_date,'TT',@payment_number OUTPUT;
      INSERT dbo.payments(payment_number,branch_id,patient_id,amount,payment_method,status,
          external_transaction_id,idempotency_key,received_by_user_id,notes)
      VALUES(@payment_number,@branch_id,@patient_id,@amount,@payment_method,'SUCCEEDED',
          @external_transaction_id,@idempotency_key,@actor_user_id,N'Thu tiền dịch vụ chỉ định trong lượt khám');
      DECLARE @payment_id bigint=SCOPE_IDENTITY();
      INSERT dbo.encounter_service_prepayments(encounter_service_id,payment_id) VALUES(@service_id,@payment_id);
      SELECT @payment_public_id=public_id FROM dbo.payments WHERE payment_id=@payment_id;
      EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'SERVICE_PREPAYMENT_RECORDED',
          'PAYMENT',@payment_public_id;
      COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_finalize_service_result
    @actor_user_id bigint,
    @encounter_service_id bigint,
    @summary nvarchar(max)=NULL,
    @conclusion nvarchar(max)=NULL,
    @result_json nvarchar(max)=NULL,
    @service_result_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @result_json IS NOT NULL AND ISJSON(@result_json)<>1
        THROW 53233,N'result_json không hợp lệ.',1;
    IF NULLIF(LTRIM(RTRIM(COALESCE(@summary,N''))),N'') IS NULL
       AND NULLIF(LTRIM(RTRIM(COALESCE(@conclusion,N''))),N'') IS NULL
       AND (@result_json IS NULL OR NOT EXISTS
       (
           SELECT 1 FROM OPENJSON(@result_json) value
           WHERE value.[type] IN (2,3)
              OR (value.[type]=1 AND NULLIF(LTRIM(RTRIM(value.value)),N'') IS NOT NULL)
              OR (value.[type] IN (4,5) AND EXISTS
                  (SELECT 1 FROM OPENJSON(value.value) nested
                   WHERE nested.[type] IN (2,3)
                      OR (nested.[type]=1 AND NULLIF(LTRIM(RTRIM(nested.value)),N'') IS NOT NULL)
                      OR nested.[type] IN (4,5)))
       ))
        THROW 53258,N'Kết quả FINAL không được để trống.',1;
    DECLARE @branch_id bigint,@doctor_user_id bigint,@service_type varchar(30);
    SELECT @branch_id=e.branch_id,@doctor_user_id=emp.user_id,@service_type=es.service_type_snapshot
    FROM dbo.encounter_services es JOIN dbo.encounters e ON e.encounter_id=es.encounter_id
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    WHERE es.encounter_service_id=@encounter_service_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    IF (@doctor_user_id IS NULL OR @actor_user_id<>@doctor_user_id) AND NOT EXISTS (
        SELECT 1 FROM dbo.employees emp WHERE emp.user_id=@actor_user_id
          AND emp.employee_type IN ('LAB_TECH','TECHNICIAN')
          AND @service_type IN ('LAB','IMAGING','PROCEDURE')
          AND emp.primary_branch_id=@branch_id AND emp.is_active=1 AND emp.employment_status='ACTIVE')
        THROW 53259,N'Chỉ bác sĩ phụ trách hoặc kỹ thuật viên chi nhánh được chốt kết quả.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @encounter_id bigint,@service_status varchar(20),@encounter_status varchar(20),
                @result_schema_json nvarchar(max);
        SELECT @encounter_id=es.encounter_id,@service_status=es.status,@encounter_status=e.status,
               @result_schema_json=es.result_schema_snapshot_json
        FROM dbo.encounter_services es WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.encounters e WITH (UPDLOCK,HOLDLOCK) ON e.encounter_id=es.encounter_id
        WHERE es.encounter_service_id=@encounter_service_id;
        IF @encounter_status<>'IN_PROGRESS' OR @service_status NOT IN ('ORDERED','IN_PROGRESS')
            THROW 53234,N'Lượt khám hoặc dịch vụ không cho phép chốt kết quả.',1;
        IF EXISTS(SELECT 1 FROM dbo.encounter_services WHERE encounter_service_id=@encounter_service_id AND line_amount>0)
          AND dbo.fn_clinic_service_payment_number(@encounter_service_id) IS NULL
            THROW 53271,N'Chỉ định cần được thu tiền tại quầy trước khi thực hiện.',1;
        IF EXISTS (SELECT 1 FROM dbo.service_results WHERE encounter_service_id=@encounter_service_id)
            THROW 53235,N'Dịch vụ đã có phiên bản kết quả.',1;
        EXEC dbo.sp_assert_service_result_schema @schema_json=@result_schema_json,
             @result_json=@result_json,@validate_result=1;

        INSERT dbo.service_results
            (encounter_service_id,result_version,status,summary,conclusion,result_json,
             entered_by_user_id,verified_by_user_id,verified_at_utc)
        VALUES
            (@encounter_service_id,1,'FINAL',@summary,@conclusion,@result_json,
             @actor_user_id,@actor_user_id,SYSUTCDATETIME());
        SET @service_result_id=SCOPE_IDENTITY();
        UPDATE dbo.encounter_services
           SET status='COMPLETED',performed_by_user_id=@actor_user_id,
               performed_at_utc=SYSUTCDATETIME()
         WHERE encounter_service_id=@encounter_service_id;
        DECLARE @entity_id varchar(100);
        SELECT @entity_id=CONVERT(varchar(36),public_id) FROM dbo.service_results WHERE service_result_id=@service_result_id;
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'SERVICE_RESULT_FINALIZED',
             'SERVICE_RESULT',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_get_encounter
    @actor_user_id bigint,
    @encounter_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @encounter_id bigint,@branch_id bigint,@doctor_user_id bigint,@doctor_id bigint;
    SELECT @encounter_id=e.encounter_id,@branch_id=e.branch_id,@doctor_id=e.attending_doctor_id,
           @doctor_user_id=emp.user_id
    FROM dbo.encounters e JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id WHERE e.public_id=@encounter_public_id;
    IF @encounter_id IS NULL THROW 53802,N'Lượt khám không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    IF @doctor_user_id IS NULL OR @doctor_user_id<>@actor_user_id
        THROW 53261,N'Chỉ bác sĩ phụ trách được đọc hồ sơ khám.',1;

    DECLARE @signature_schema varchar(30),@stored_signature_hash binary(32),
            @computed_signature_hash binary(32),@signature_is_verified bit=NULL;
    SELECT @signature_schema=canonical_schema_version,@stored_signature_hash=payload_sha256
    FROM dbo.encounter_signatures WHERE encounter_id=@encounter_id;
    IF @signature_schema IS NOT NULL
    BEGIN
        EXEC dbo.sp_compute_encounter_signature_hash @encounter_id=@encounter_id,
            @canonical_schema_version=@signature_schema,@payload_sha256=@computed_signature_hash OUTPUT;
        SET @signature_is_verified=IIF(@computed_signature_hash=@stored_signature_hash,1,0);
    END;

    SELECT CONVERT(varchar(36),e.public_id) AS publicId,e.encounter_code AS code,
           e.encounter_source AS source,e.status,e.arrived_at_utc AS arrivedAtUtc,
           e.started_at_utc AS startedAtUtc,e.completed_at_utc AS completedAtUtc,e.signed_at_utc AS signedAtUtc,
           release_state.released_at_utc AS patientReleasedAtUtc,release_user.display_name AS patientReleasedBy,
           e.chief_complaint AS chiefComplaint,e.history_of_present_illness AS historyOfPresentIllness,
           e.physical_examination AS physicalExamination,e.clinical_assessment AS clinicalAssessment,
           e.treatment_plan AS treatmentPlan,e.follow_up_instructions AS followUpInstructions,
           e.follow_up_date AS followUpDate,e.row_ver AS rowVersion,
           CONVERT(varchar(36),p.public_id) AS patientPublicId,p.patient_code AS patientCode,
           p.full_name AS patientName,p.date_of_birth AS patientDateOfBirth,p.gender AS patientGender,
           CONVERT(varchar(36),d.public_id) AS doctorPublicId,emp.full_name AS doctorName,
           CONVERT(varchar(36),r.public_id) AS roomPublicId,r.room_name AS roomName,dbo.fn_room_location(r.floor_no,r.location_description) AS roomLocation,
           qt.display_number AS queueDisplayNumber,qt.status AS queueStatus,
           sig.canonical_schema_version AS signatureSchemaVersion,sig.payload_sha256 AS signatureSha256,
           sig.signed_at_utc AS signatureSignedAtUtc,@signature_is_verified AS signatureIsVerified
    FROM dbo.encounters e JOIN dbo.patients p ON p.patient_id=e.patient_id
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    LEFT JOIN dbo.rooms r ON r.room_id=e.room_id
    LEFT JOIN dbo.queue_tickets qt ON qt.encounter_id=e.encounter_id
    LEFT JOIN dbo.encounter_signatures sig ON sig.encounter_id=e.encounter_id
    LEFT JOIN dbo.clinical_record_releases release_state ON release_state.encounter_id=e.encounter_id
    LEFT JOIN dbo.users release_user ON release_user.user_id=release_state.released_by_user_id
    WHERE e.encounter_id=@encounter_id;

    SELECT CONVERT(varchar(36),v.public_id) AS publicId,v.measured_at_utc AS measuredAtUtc,
           v.temperature_c AS temperatureC,v.pulse_bpm AS pulseBpm,v.respiratory_rate_bpm AS respiratoryRateBpm,
           v.systolic_bp_mmhg AS systolicBpMmhg,v.diastolic_bp_mmhg AS diastolicBpMmhg,
           v.spo2_percent AS spo2Percent,v.height_cm AS heightCm,v.weight_kg AS weightKg,v.bmi,
           v.pain_score AS painScore,v.notes,u.display_name AS measuredBy
    FROM dbo.encounter_vital_signs v JOIN dbo.users u ON u.user_id=v.measured_by_user_id
    WHERE v.encounter_id=@encounter_id ORDER BY v.measured_at_utc DESC,v.vital_sign_id DESC;

    SELECT CONVERT(varchar(36),dx.public_id) AS publicId,dx.diagnosis_code_snapshot AS code,
           dx.diagnosis_name_snapshot AS name,dx.diagnosis_type AS type,dx.is_primary AS isPrimary,
           dx.notes,dx.created_at_utc AS createdAtUtc,u.display_name AS recordedBy
    FROM dbo.encounter_diagnoses dx JOIN dbo.users u ON u.user_id=dx.recorded_by_user_id
    WHERE dx.encounter_id=@encounter_id ORDER BY dx.is_primary DESC,dx.created_at_utc,dx.encounter_diagnosis_id;

    SELECT CONVERT(varchar(36),es.public_id) AS publicId,CONVERT(varchar(36),svc.public_id) AS catalogPublicId,
           es.service_code_snapshot AS code,es.service_name_snapshot AS name,es.service_type_snapshot AS type,
           CONVERT(varchar(30),es.quantity) AS quantity,CONVERT(varchar(30),es.unit_price_snapshot) AS unitPrice,
           es.status,es.notes,CONVERT(varchar(36),dest.public_id) AS destinationRoomPublicId,
           es.destination_room_name_snapshot AS destinationRoomName,es.destination_location_snapshot AS destinationRoomLocation,
           es.requires_prepayment AS requiresPrepayment,
           dbo.fn_clinic_service_payment_number(es.encounter_service_id) AS prepaymentNumber,pay.paid_at_utc AS prepaidAtUtc,
           es.result_schema_snapshot_json AS resultSchemaJson,
           CONVERT(varchar(36),sr.public_id) AS resultPublicId,
           sr.result_version AS resultVersion,sr.status AS resultStatus,sr.summary AS resultSummary,
           sr.conclusion AS resultConclusion,sr.result_json AS resultJson,sr.verified_at_utc AS resultFinalizedAtUtc
    FROM dbo.encounter_services es JOIN dbo.services svc ON svc.service_id=es.service_id
    LEFT JOIN dbo.rooms dest ON dest.room_id=es.destination_room_id
    LEFT JOIN dbo.encounter_service_prepayments esp ON esp.encounter_service_id=es.encounter_service_id
    LEFT JOIN dbo.payments pay ON pay.payment_id=esp.payment_id AND pay.status='SUCCEEDED'
    OUTER APPLY (SELECT TOP(1) x.* FROM dbo.service_results x
        WHERE x.encounter_service_id=es.encounter_service_id ORDER BY x.result_version DESC) sr
    WHERE es.encounter_id=@encounter_id ORDER BY es.ordered_at_utc,es.encounter_service_id;

    SELECT CONVERT(varchar(36),a.public_id) AS publicId,a.amendment_no AS number,a.reason,
           a.amendment_content AS content,a.amendment_hash AS hash,a.amended_at_utc AS amendedAtUtc,
           u.display_name AS amendedBy
    FROM dbo.encounter_amendments a JOIN dbo.users u ON u.user_id=a.amended_by_user_id
    WHERE a.encounter_id=@encounter_id ORDER BY a.amendment_no;

    DECLARE @business_date date;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    SELECT CONVERT(varchar(36),svc.public_id) AS publicId,svc.service_code AS code,
           svc.service_name AS name,svc.service_type AS type,CONVERT(varchar(30),bp.price_amount) AS priceAmount,
           route.roomPublicId AS defaultRoomPublicId,route.roomName AS defaultRoomName,route.roomLocation AS defaultRoomLocation
    FROM dbo.services svc CROSS APPLY (SELECT TOP(1) p.price_amount FROM dbo.service_branch_prices p
        WHERE p.service_id=svc.service_id AND p.branch_id=@branch_id AND p.is_available=1
          AND p.effective_from<=@business_date AND (p.effective_to IS NULL OR p.effective_to>=@business_date)
        ORDER BY p.effective_from DESC) bp
    OUTER APPLY dbo.fn_service_default_room(@branch_id,svc.service_id) route
    WHERE svc.is_active=1 ORDER BY svc.service_name;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_care_workspace
    @actor_user_id bigint
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_actor @actor_user_id;
    DECLARE @branch_id bigint,@kind varchar(20);
    SELECT @branch_id=emp.primary_branch_id,@kind=emp.employee_type
    FROM dbo.employees emp JOIN dbo.branches b ON b.branch_id=emp.primary_branch_id AND b.is_active=1
    WHERE emp.user_id=@actor_user_id AND emp.is_active=1 AND emp.employment_status='ACTIVE'
      AND emp.employee_type IN ('NURSE','LAB_TECH','TECHNICIAN');
    IF @branch_id IS NULL THROW 53224,N'Không có phân công chăm sóc tại chi nhánh.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    IF NOT EXISTS (SELECT 1 FROM dbo.v_clinic_principal_v1 p WHERE p.user_id=@actor_user_id
        AND (p.role_branch_id IS NULL OR p.role_branch_id=@branch_id)
        AND ((@kind='NURSE' AND p.role_code='NURSE')
          OR (@kind IN ('LAB_TECH','TECHNICIAN') AND p.role_code='LAB_TECH')))
        THROW 53224,N'Vai trò không phù hợp phân công chăm sóc.',1;
    SELECT CASE WHEN @kind='NURSE' THEN 'NURSE' ELSE 'LAB_TECH' END AS role,
        CONVERT(varchar(36),public_id) AS branchPublicId,branch_name AS branchName
    FROM dbo.branches WHERE branch_id=@branch_id;

    SELECT CONVERT(varchar(36),e.public_id) AS publicId,e.encounter_code AS code,e.status,
        pat.patient_code AS patientCode,pat.full_name AS patientName,pat.date_of_birth AS dateOfBirth,
        pat.gender,r.room_name AS roomName,q.display_number AS displayNumber,
        (SELECT CONCAT(CONVERT(varchar(23),v.measured_at_utc,126),'Z') AS measuredAtUtc,v.temperature_c AS temperatureC,v.pulse_bpm AS pulseBpm,
            v.respiratory_rate_bpm AS respiratoryRateBpm,v.pain_score AS painScore,
            v.systolic_bp_mmhg AS systolicBpMmhg,v.diastolic_bp_mmhg AS diastolicBpMmhg,
            v.spo2_percent AS spo2Percent,v.height_cm AS heightCm,v.weight_kg AS weightKg,v.bmi,
            v.notes,emp.full_name AS measuredBy
         FROM dbo.encounter_vital_signs v JOIN dbo.employees emp ON emp.user_id=v.measured_by_user_id
         WHERE v.encounter_id=e.encounter_id ORDER BY v.measured_at_utc DESC,v.vital_sign_id DESC
         FOR JSON PATH,INCLUDE_NULL_VALUES) AS vitalSignsJson
    FROM dbo.encounters e JOIN dbo.patients pat ON pat.patient_id=e.patient_id
    LEFT JOIN dbo.rooms r ON r.room_id=e.room_id LEFT JOIN dbo.queue_tickets q ON q.encounter_id=e.encounter_id
    WHERE @kind='NURSE' AND e.branch_id=@branch_id AND e.status IN ('WAITING','IN_PROGRESS')
    ORDER BY e.arrived_at_utc,e.encounter_id;

    SELECT CONVERT(varchar(36),es.public_id) AS publicId,CONVERT(varchar(36),svc.public_id) AS catalogPublicId,
        es.service_code_snapshot AS code,es.service_name_snapshot AS name,es.service_type_snapshot AS type,
        CONVERT(varchar(30),es.quantity) AS quantity,CONVERT(varchar(30),es.unit_price_snapshot) AS unitPrice,
        CONVERT(varchar(36),dest.public_id) AS destinationRoomPublicId,es.destination_room_name_snapshot AS destinationRoomName,
        es.destination_location_snapshot AS destinationRoomLocation,
        es.status,es.notes,es.requires_prepayment AS requiresPrepayment,dbo.fn_clinic_service_payment_number(es.encounter_service_id) AS prepaymentNumber,
        p.paid_at_utc AS prepaidAtUtc,es.result_schema_snapshot_json AS resultSchemaJson,
        e.encounter_code AS encounterCode,pat.patient_code AS patientCode,pat.full_name AS patientName,
        pat.date_of_birth AS dateOfBirth,pat.gender,es.destination_room_name_snapshot AS roomName,q.display_number AS displayNumber
    FROM dbo.encounter_services es LEFT JOIN dbo.rooms dest ON dest.room_id=es.destination_room_id JOIN dbo.services svc ON svc.service_id=es.service_id JOIN dbo.encounters e ON e.encounter_id=es.encounter_id
    JOIN dbo.patients pat ON pat.patient_id=e.patient_id LEFT JOIN dbo.rooms r ON r.room_id=e.room_id
    LEFT JOIN dbo.queue_tickets q ON q.encounter_id=e.encounter_id
    LEFT JOIN dbo.encounter_service_prepayments esp ON esp.encounter_service_id=es.encounter_service_id
    LEFT JOIN dbo.payments p ON p.payment_id=esp.payment_id AND p.status='SUCCEEDED'
    WHERE @kind IN ('LAB_TECH','TECHNICIAN') AND e.branch_id=@branch_id AND e.status='IN_PROGRESS'
      AND es.status IN ('ORDERED','IN_PROGRESS') AND es.service_type_snapshot IN ('LAB','IMAGING','PROCEDURE')
    ORDER BY es.ordered_at_utc,es.encounter_service_id;
    DECLARE @entity_id varchar(100)=(SELECT CONVERT(varchar(36),public_id) FROM dbo.branches WHERE branch_id=@branch_id);
    EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'CARE_WORKSPACE_VIEWED','BRANCH',@entity_id;
END;
GO
