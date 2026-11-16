SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET ARITHABORT ON;
SET NUMERIC_ROUNDABORT OFF;
SET XACT_ABORT ON;

DECLARE @error_number int=NULL;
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
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    DECLARE @code varchar(40),@encounter_id bigint,@order_id bigint,@result_id bigint;
    EXEC dbo.sp_next_document_number @branch_id,'ENCOUNTER',@business_date,'LK',@code OUTPUT;
    INSERT dbo.encounters(encounter_code,branch_id,patient_id,attending_doctor_id,room_id,
      encounter_source,status,arrived_at_utc,created_by_user_id)
    VALUES(@code,@branch_id,@patient_id,@doctor_id,@room_id,'WALK_IN','WAITING',SYSUTCDATETIME(),@admin_id);
    SET @encounter_id=SCOPE_IDENTITY();
    UPDATE dbo.encounters SET status='IN_PROGRESS',is_in_progress=1,
      started_at_utc=SYSUTCDATETIME() WHERE encounter_id=@encounter_id;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@doctor_user_id;
    EXEC dbo.sp_order_encounter_service @actor_user_id=@doctor_user_id,@encounter_id=@encounter_id,
      @service_id=@service_id,@quantity=1,@encounter_service_id=@order_id OUTPUT,@requires_prepayment=1;
    EXEC dbo.sp_finalize_service_result @actor_user_id=@doctor_user_id,
      @encounter_service_id=@order_id,@summary=N'Kết quả chưa thu tiền',@service_result_id=@result_id OUTPUT;
    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    SET @error_number=ERROR_NUMBER();
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
END CATCH;
IF @error_number<>53271 THROW 55981,N'Không chặn chốt kết quả dịch vụ chưa thanh toán.',1;
SELECT 'PASS' AS clinical_service_prepayment_gate_test;
