/* Requires 20261106_clinical_service_prepayment.sql. Safe to reapply. */
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
IF OBJECT_ID(N'dbo.encounter_service_prepayments', N'U') IS NULL
    THROW 53810,N'Cần triển khai luồng thu tiền dịch vụ chỉ định trước.',1;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_record_service_prepayment
    @actor_user_id bigint,@encounter_service_public_id uniqueidentifier,
    @payment_method varchar(20),@external_transaction_id nvarchar(150)=NULL,
    @idempotency_key uniqueidentifier,@payment_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET @payment_public_id=NULL;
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
              @existing_method varchar(20),@existing_transaction_id nvarchar(150),@existing_actor_id bigint;
      -- Lock the globally unique payment key before locking the order. A retry must
      -- refer to the same order, operator and payment details, even after completion.
      SELECT @existing_payment_id=p.public_id,@existing_service_id=esp.encounter_service_id,
             @existing_method=p.payment_method,@existing_transaction_id=p.external_transaction_id,
             @existing_actor_id=p.received_by_user_id
      FROM dbo.payments p WITH (UPDLOCK,HOLDLOCK)
      LEFT JOIN dbo.encounter_service_prepayments esp ON esp.payment_id=p.payment_id
      WHERE p.idempotency_key=@idempotency_key;
      IF @existing_payment_id IS NOT NULL
      BEGIN
        IF @existing_service_id IS NULL OR @existing_service_id<>@service_id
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
      IF EXISTS (SELECT 1 FROM dbo.encounter_service_prepayments WHERE encounter_service_id=@service_id)
          THROW 53822,N'Chỉ định này đã được thu tiền.',1;
      IF @encounter_status<>'IN_PROGRESS' OR @service_status NOT IN ('ORDERED','IN_PROGRESS')
        OR @requires_prepayment<>1 OR @amount<=0
          THROW 53823,N'Chỉ định không còn ở trạng thái chờ thu.',1;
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
