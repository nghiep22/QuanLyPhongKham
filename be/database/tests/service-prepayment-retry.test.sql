-- Requires clinic-showcase-data.sql. Every scenario rolls back its fixture.
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET ARITHABORT ON;
SET NUMERIC_ROUNDABORT OFF;

DECLARE @scenario int=1,@expected int,@actual int,@failure nvarchar(2048);
WHILE @scenario<=10
BEGIN
    SET @actual=0;
    SET @expected=CASE WHEN @scenario IN (2,3,6,7,9) THEN 53814 WHEN @scenario=8 THEN 53824 WHEN @scenario=4 THEN 53822 ELSE 0 END;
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
        DECLARE @code varchar(40),@encounter_id bigint,@order_id bigint,@second_order_id bigint,
                @result_id bigint,@payment_key uniqueidentifier=NEWID(),@payment_id uniqueidentifier,
                @second_payment_id uniqueidentifier,@order_public_id uniqueidentifier,@second_order_public_id uniqueidentifier;
        EXEC dbo.sp_next_document_number @branch_id,'ENCOUNTER',@business_date,'LK',@code OUTPUT;
        INSERT dbo.encounters(encounter_code,branch_id,patient_id,attending_doctor_id,room_id,
            encounter_source,status,arrived_at_utc,created_by_user_id)
        VALUES(@code,@branch_id,@patient_id,@doctor_id,@room_id,'WALK_IN','WAITING',SYSUTCDATETIME(),@admin_id);
        SET @encounter_id=SCOPE_IDENTITY();
        UPDATE dbo.encounters SET status='IN_PROGRESS',is_in_progress=1,started_at_utc=SYSUTCDATETIME()
        WHERE encounter_id=@encounter_id;
        EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@doctor_user_id;
        EXEC dbo.sp_order_encounter_service @actor_user_id=@doctor_user_id,@encounter_id=@encounter_id,
            @service_id=@service_id,@quantity=1,@encounter_service_id=@order_id OUTPUT,@requires_prepayment=1;
        SELECT @order_public_id=public_id FROM dbo.encounter_services WHERE encounter_service_id=@order_id;
        IF @scenario IN (1,3)
        BEGIN
            EXEC dbo.sp_order_encounter_service @actor_user_id=@doctor_user_id,@encounter_id=@encounter_id,
                @service_id=@service_id,@quantity=1,@encounter_service_id=@second_order_id OUTPUT,@requires_prepayment=1;
            SELECT @second_order_public_id=public_id FROM dbo.encounter_services WHERE encounter_service_id=@second_order_id;
        END;
        EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;
        SET @payment_id=CASE WHEN @scenario=1 THEN NEWID() ELSE NULL END;
        DECLARE @expected_amount decimal(19,2)=NULL;
        IF @scenario>=8 SELECT @expected_amount=line_amount FROM dbo.encounter_services WHERE encounter_service_id=@order_id;
        IF @scenario=8 SET @expected_amount+=1;
        DECLARE @method varchar(20)=CASE WHEN @scenario=6 THEN 'BANK_TRANSFER' ELSE 'CASH' END,
                @reference nvarchar(150)=CASE WHEN @scenario=6 THEN N'bank-original' ELSE NULL END;
        EXEC dbo.sp_clinic_record_service_prepayment @actor_user_id=@admin_id,
            @encounter_service_public_id=@order_public_id,@payment_method=@method,@external_transaction_id=@reference,@expected_amount=@expected_amount,
            @idempotency_key=@payment_key,@payment_public_id=@payment_id OUTPUT;
        IF NOT EXISTS(SELECT 1 FROM dbo.payments p JOIN dbo.encounter_service_prepayments esp ON esp.payment_id=p.payment_id
            WHERE p.public_id=@payment_id AND esp.encounter_service_id=@order_id)
            THROW 55984,N'Tham số OUTPUT cũ gây báo thu tiền thành công mà không ghi ledger.',1;

        SET @second_payment_id=@payment_id;
        IF @scenario=9 SET @expected_amount+=1;
        IF @scenario=2 BEGIN SET @method='CARD'; SET @reference=N'changed-method'; END;
        IF @scenario=6 SET @reference=N'changed-bank-reference';
        IF @scenario=7
        BEGIN
            INSERT dbo.users(username,password_hash,display_name,status)
            VALUES(CONCAT(N'retry-admin-',CONVERT(varchar(36),NEWID())),REPLICATE('x',60),N'Quầy thử thứ hai','ACTIVE');
            SET @admin_id=SCOPE_IDENTITY();
            INSERT dbo.user_roles(user_id,role_id,granted_by_user_id,is_active)
            SELECT @admin_id,role_id,@admin_id,1 FROM dbo.roles WHERE role_code='ADMIN';
            EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;
        END;
        IF @scenario IN (1,4) SET @payment_key=NEWID();
        IF @scenario IN (1,3) SET @order_public_id=@second_order_public_id;
        IF @scenario IN (5,10)
        BEGIN
            EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@doctor_user_id;
            EXEC dbo.sp_finalize_service_result @actor_user_id=@doctor_user_id,@encounter_service_id=@order_id,
                @summary=N'Kết quả sau thanh toán',@service_result_id=@result_id OUTPUT;
            EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;
        END;
        EXEC dbo.sp_clinic_record_service_prepayment @actor_user_id=@admin_id,
            @encounter_service_public_id=@order_public_id,@payment_method=@method,@external_transaction_id=@reference,@expected_amount=@expected_amount,
            @idempotency_key=@payment_key,@payment_public_id=@second_payment_id OUTPUT;
        IF @scenario=1 AND (@second_payment_id=@payment_id OR NOT EXISTS(
            SELECT 1 FROM dbo.encounter_service_prepayments WHERE encounter_service_id=@second_order_id))
            THROW 55984,N'Tham số OUTPUT cũ làm bỏ qua khoản thu của chỉ định mới.',1;
        IF @scenario=5 AND (@second_payment_id<>@payment_id OR
            (SELECT COUNT(*) FROM dbo.encounter_service_prepayments WHERE encounter_service_id=@order_id)<>1 OR
            (SELECT COUNT(*) FROM dbo.audit_logs WHERE action_code='SERVICE_PREPAYMENT_RECORDED'
                AND entity_id=CONVERT(varchar(36),@payment_id))<>1)
            THROW 55984,N'Retry sau hoàn tất không trả cùng khoản thu hoặc ghi trùng audit.',1;
        ROLLBACK TRANSACTION;
    END TRY
    BEGIN CATCH
        SET @actual=ERROR_NUMBER();
  IF @actual=53824 AND XACT_STATE()<>0 THROW 55984,N'Giá thay đổi phải rollback trọn giao dịch trước khi trả lỗi.',1;
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        IF @actual NOT IN (53814,53822,53824) THROW;
    END CATCH;
    IF @actual<>@expected
    BEGIN
        SET @failure=CONCAT(N'Service prepayment scenario ',@scenario,N': expected ',@expected,N', got ',@actual);
        THROW 55984,@failure,1;
    END;
    SELECT @scenario AS scenario,'PASS' AS service_prepayment_retry;
    SET @scenario+=1;
END;
