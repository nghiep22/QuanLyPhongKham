SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET XACT_ABORT ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET ARITHABORT ON;
SET NUMERIC_ROUNDABORT OFF;
BEGIN TRY
    BEGIN TRANSACTION;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE branch_code='MAIN'),
            @admin_id bigint=(SELECT TOP(1) u.user_id FROM dbo.users u
                JOIN dbo.user_roles ur ON ur.user_id=u.user_id AND ur.is_active=1
                JOIN dbo.roles r ON r.role_id=ur.role_id AND r.role_code='ADMIN'
                WHERE u.status='ACTIVE' ORDER BY u.user_id),
            @doctor_user_id bigint=(SELECT user_id FROM dbo.users WHERE username_normalized='d26.doctor.08'),
            @patient_id bigint=(SELECT patient_id FROM dbo.patients WHERE patient_code='D26-PAT-001'),
            @service_id bigint=(SELECT service_id FROM dbo.services WHERE service_code='D26-SVC-20'),
            @doctor_id bigint,@room_id bigint,@business_date date;
    SELECT @doctor_id=d.doctor_id,@room_id=r.room_id
    FROM dbo.users u JOIN dbo.employees emp ON emp.user_id=u.user_id
    JOIN dbo.doctors d ON d.employee_id=emp.employee_id
    JOIN dbo.rooms r ON r.branch_id=@branch_id AND r.room_code='D26-CONS-20'
    WHERE u.user_id=@doctor_user_id;
    IF @admin_id IS NULL OR @doctor_id IS NULL OR @patient_id IS NULL OR @service_id IS NULL
        THROW 55980,N'Chạy seed clinic-showcase-data trước.',1;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    DECLARE @code varchar(40),@encounter_id bigint,@order_id bigint,@diagnosis_id bigint,
            @result_id bigint,@payment_id uniqueidentifier,@replayed uniqueidentifier,
            @invoice_id bigint,@payment_key uniqueidentifier=NEWID();
    EXEC dbo.sp_next_document_number @branch_id,'ENCOUNTER',@business_date,'LK',@code OUTPUT;
    INSERT dbo.encounters(encounter_code,branch_id,patient_id,attending_doctor_id,room_id,
      encounter_source,status,arrived_at_utc,created_by_user_id)
    VALUES(@code,@branch_id,@patient_id,@doctor_id,@room_id,'WALK_IN','WAITING',
      SYSUTCDATETIME(),@admin_id);
    SET @encounter_id=SCOPE_IDENTITY();
    UPDATE dbo.encounters SET status='IN_PROGRESS',is_in_progress=1,
      started_at_utc=SYSUTCDATETIME() WHERE encounter_id=@encounter_id;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@doctor_user_id;
    EXEC dbo.sp_add_encounter_diagnosis @actor_user_id=@doctor_user_id,@encounter_id=@encounter_id,
      @diagnosis_code='R69',@diagnosis_name=N'Chẩn đoán kiểm thử thanh toán',
      @diagnosis_type='FINAL',@is_primary=1,@encounter_diagnosis_id=@diagnosis_id OUTPUT;
    EXEC dbo.sp_order_encounter_service @actor_user_id=@doctor_user_id,@encounter_id=@encounter_id,
      @service_id=@service_id,@quantity=1,@encounter_service_id=@order_id OUTPUT,@requires_prepayment=1;
    IF NOT EXISTS(SELECT 1 FROM dbo.encounter_services WHERE encounter_service_id=@order_id AND requires_prepayment=1)
        THROW 55981,N'Chỉ định chưa được đánh dấu cần thu tiền.',1;
    DECLARE @order_public_id uniqueidentifier=(SELECT public_id FROM dbo.encounter_services WHERE encounter_service_id=@order_id);
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;
    EXEC dbo.sp_clinic_record_service_prepayment @actor_user_id=@admin_id,
      @encounter_service_public_id=@order_public_id,@payment_method='CASH',
      @idempotency_key=@payment_key,@payment_public_id=@payment_id OUTPUT;
    EXEC dbo.sp_clinic_record_service_prepayment @actor_user_id=@admin_id,
      @encounter_service_public_id=@order_public_id,@payment_method='CASH',
      @idempotency_key=@payment_key,@payment_public_id=@replayed OUTPUT;
    IF @payment_id<>@replayed THROW 55982,N'Thu tiền retry tạo giao dịch mới.',1;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@doctor_user_id;
    EXEC dbo.sp_finalize_service_result @actor_user_id=@doctor_user_id,
      @encounter_service_id=@order_id,@summary=N'Kết quả thử sau thu tiền',@service_result_id=@result_id OUTPUT;
    EXEC dbo.sp_complete_encounter @actor_user_id=@doctor_user_id,@encounter_id=@encounter_id;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;
    EXEC dbo.sp_create_invoice @actor_user_id=@admin_id,@encounter_id=@encounter_id,@invoice_id=@invoice_id OUTPUT;
    EXEC dbo.sp_issue_invoice @actor_user_id=@admin_id,@invoice_id=@invoice_id;
    IF NOT EXISTS (SELECT 1 FROM dbo.encounter_service_prepayments esp
                   JOIN dbo.payment_allocations pa ON pa.payment_id=esp.payment_id AND pa.invoice_id=@invoice_id
                   WHERE esp.encounter_service_id=@order_id AND esp.applied_invoice_id=@invoice_id)
        THROW 55983,N'Tiền dịch vụ chưa được đối trừ vào hóa đơn.',1;
    ROLLBACK TRANSACTION;
    SELECT 'PASS' AS clinical_service_prepayment_test;
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
