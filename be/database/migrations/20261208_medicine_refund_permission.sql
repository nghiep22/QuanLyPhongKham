SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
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
  EXEC dbo.sp_assert_permission @actor_user_id,'PAYMENT_REFUND',@branch_id;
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
