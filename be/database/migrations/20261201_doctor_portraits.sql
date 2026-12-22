-- Persist doctor portraits in workforce profiles and serve only publicly listed doctors.
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

IF COL_LENGTH(N'dbo.doctors', N'portrait_jpeg') IS NULL
    ALTER TABLE dbo.doctors ADD portrait_jpeg varbinary(max) NULL;
GO

CREATE OR ALTER VIEW dbo.v_public_doctors_v1
AS
SELECT
    d.public_id AS doctor_public_id,
    e.full_name,
    d.academic_title,
    d.biography,
    d.default_slot_minutes,
    b.public_id AS branch_public_id,
    b.branch_name,
    sp.public_id AS specialty_public_id,
    sp.specialty_name,
    svc.public_id AS service_public_id,
    CASE WHEN d.portrait_jpeg IS NOT NULL THEN CONVERT(varchar(16),CONVERT(binary(8),d.row_ver),2) END AS portrait_version
FROM dbo.doctors d
JOIN dbo.employees e ON e.employee_id = d.employee_id AND e.employment_status = 'ACTIVE'
JOIN dbo.users u ON u.user_id = e.user_id AND u.status = 'ACTIVE' AND u.deleted_at_utc IS NULL
JOIN dbo.doctor_branch_assignments dba
  ON dba.doctor_id = d.doctor_id
 AND dba.is_active = 1
JOIN dbo.branches b
  ON b.branch_id = dba.branch_id
 AND b.is_active = 1
 AND dba.effective_from <= CONVERT(date, (SYSUTCDATETIME() AT TIME ZONE 'UTC') AT TIME ZONE b.timezone_name)
 AND (dba.effective_to IS NULL OR dba.effective_to >= CONVERT(date, (SYSUTCDATETIME() AT TIME ZONE 'UTC') AT TIME ZONE b.timezone_name))
LEFT JOIN dbo.doctor_specialties ds ON ds.doctor_id = d.doctor_id
LEFT JOIN dbo.specialties sp ON sp.specialty_id = ds.specialty_id AND sp.is_active = 1
LEFT JOIN dbo.doctor_services dsvc ON dsvc.doctor_id = d.doctor_id AND dsvc.is_active = 1
LEFT JOIN dbo.services svc
  ON svc.service_id = dsvc.service_id
 AND svc.is_active = 1
 AND EXISTS
     (SELECT 1 FROM dbo.v_public_services_v1 ps
      WHERE ps.branch_public_id=b.public_id AND ps.service_public_id=svc.public_id)
WHERE d.is_active = 1 AND d.accepts_online_booking = 1 AND svc.public_id IS NOT NULL;
GO

CREATE OR ALTER PROCEDURE dbo.sp_get_public_doctor_portrait
    @doctor_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SELECT d.portrait_jpeg AS portraitJpeg
    FROM dbo.doctors d
    WHERE d.public_id=@doctor_public_id AND d.portrait_jpeg IS NOT NULL
      AND EXISTS(SELECT 1 FROM dbo.v_public_doctors_v1 p WHERE p.doctor_public_id=d.public_id);
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_update_staff_account
    @actor_user_id bigint,
    @target_user_id bigint,
    @email varchar(254)=NULL,
    @phone varchar(20)=NULL,
    @full_name nvarchar(200),
    @date_of_birth date=NULL,
    @gender varchar(10)=NULL,
    @address_line nvarchar(300)=NULL,
    @hire_date date,
    @employment_status varchar(20),
    @termination_date date=NULL,
    @medical_license_no nvarchar(100)=NULL,
    @license_issued_date date=NULL,
    @license_expiry_date date=NULL,
    @academic_title nvarchar(100)=NULL,
    @biography nvarchar(max)=NULL,
    @default_slot_minutes smallint=NULL,
    @accepts_online_booking bit=NULL,
    @expected_employee_row_ver binary(8),
    @expected_doctor_row_ver binary(8)=NULL,
    @set_portrait bit=0,
    @portrait_jpeg varbinary(max)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF NULLIF(LTRIM(RTRIM(@full_name)),N'') IS NULL
        THROW 53039,N'Họ tên nhân viên là bắt buộc.',1;
    IF @date_of_birth IS NOT NULL AND @date_of_birth>=CONVERT(date,SYSUTCDATETIME())
        THROW 53036,N'Ngày sinh phải ở trong quá khứ.',1;
    IF @employment_status NOT IN ('ACTIVE','ON_LEAVE','SUSPENDED','TERMINATED')
        THROW 53040,N'Trạng thái nhân sự không hợp lệ.',1;
    IF (@employment_status='TERMINATED' AND @termination_date IS NULL)
       OR (@termination_date IS NOT NULL AND @termination_date<@hire_date)
        THROW 53041,N'Ngày nghỉ việc không hợp lệ.',1;

    DECLARE @employee_id bigint,@doctor_id bigint,@branch_id bigint,@employee_type varchar(30),
            @current_employment_status varchar(20);
    SELECT @employee_id=e.employee_id,@branch_id=e.primary_branch_id,@employee_type=e.employee_type,
           @doctor_id=d.doctor_id,@current_employment_status=e.employment_status
    FROM dbo.employees e
    LEFT JOIN dbo.doctors d ON d.employee_id=e.employee_id
    WHERE e.user_id=@target_user_id;
    IF @employee_id IS NULL THROW 53042,N'Tài khoản nhân viên không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'USERS_MANAGE',@branch_id;
    IF @set_portrait=1 AND (@doctor_id IS NULL OR DATALENGTH(@portrait_jpeg) NOT BETWEEN 128 AND 307200)
        THROW 53039,N'Ảnh bác sĩ không hợp lệ.',1;
    IF @current_employment_status='TERMINATED' AND @employment_status<>'TERMINATED'
        THROW 53058,N'Không thể khôi phục hồ sơ nhân viên đã nghỉ việc; hãy tạo quy trình tái tuyển dụng riêng.',1;

    IF @employee_type='DOCTOR'
    BEGIN
        IF NULLIF(LTRIM(RTRIM(@medical_license_no)),N'') IS NULL
           OR @default_slot_minutes NOT BETWEEN 5 AND 240
           OR (@license_expiry_date IS NOT NULL AND @license_issued_date IS NOT NULL
               AND @license_expiry_date<@license_issued_date)
            THROW 53038,N'Thông tin hành nghề bác sĩ không hợp lệ.',1;
        IF @expected_doctor_row_ver IS NULL
            THROW 53043,N'Phiên bản hồ sơ bác sĩ là bắt buộc.',1;
    END;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @target_is_global_admin bit=IIF(EXISTS
        (
            SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id=ur.role_id
            WHERE ur.user_id=@target_user_id AND r.role_code='ADMIN' AND ur.branch_id IS NULL
              AND ur.is_active=1
        ),1,0);
        IF @target_is_global_admin=1 AND NOT EXISTS
        (
            SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id=ur.role_id
            WHERE ur.user_id=@actor_user_id AND r.role_code='ADMIN' AND ur.branch_id IS NULL
              AND ur.is_active=1 AND ur.valid_from_utc<=SYSUTCDATETIME()
              AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
        ) THROW 51002,N'Chỉ Admin toàn cục được cập nhật hồ sơ của Admin toàn cục.',1;
        IF @actor_user_id=@target_user_id AND @employment_status IN ('SUSPENDED','TERMINATED')
            THROW 53048,N'Không được tự đình chỉ hoặc kết thúc hồ sơ đang đăng nhập.',1;
        IF @target_is_global_admin=1 AND @employment_status IN ('SUSPENDED','TERMINATED')
        BEGIN
            DECLARE @admin_lock_result int;
            EXEC @admin_lock_result=sys.sp_getapplock @Resource=N'security:global-admin',
                @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
            IF @admin_lock_result<0 THROW 53059,N'Không thể khóa tài nguyên bảo vệ Admin toàn cục.',1;
            IF NOT EXISTS
            (
                SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id=ur.role_id
                JOIN dbo.users u ON u.user_id=ur.user_id
                WHERE ur.user_id<>@target_user_id AND r.role_code='ADMIN' AND ur.branch_id IS NULL
                  AND ur.is_active=1 AND ur.valid_from_utc<=SYSUTCDATETIME()
                  AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
                  AND u.status='ACTIVE' AND u.deleted_at_utc IS NULL
            ) THROW 53050,N'Không được đình chỉ Admin toàn cục cuối cùng.',1;
        END;
        UPDATE dbo.employees WITH (UPDLOCK)
           SET full_name=@full_name,date_of_birth=@date_of_birth,gender=@gender,
               phone=@phone,email=@email,address_line=@address_line,hire_date=@hire_date,
               employment_status=@employment_status,
               termination_date=IIF(@employment_status='TERMINATED',@termination_date,NULL),
               is_active=IIF(@employment_status IN ('SUSPENDED','TERMINATED'),0,1),
               updated_at_utc=SYSUTCDATETIME()
         WHERE employee_id=@employee_id AND row_ver=@expected_employee_row_ver;
        IF @@ROWCOUNT=0 THROW 53044,N'Hồ sơ nhân viên đã được người khác cập nhật.',1;

        UPDATE dbo.users
           SET display_name=@full_name,email=@email,phone=@phone,
               status=IIF(@employment_status IN ('SUSPENDED','TERMINATED'),'DISABLED',status),
               token_version=IIF(@employment_status IN ('SUSPENDED','TERMINATED'),token_version+1,token_version),
               updated_at_utc=SYSUTCDATETIME()
         WHERE user_id=@target_user_id;

        IF @doctor_id IS NOT NULL
        BEGIN
            UPDATE dbo.doctors WITH (UPDLOCK)
               SET medical_license_no=@medical_license_no,license_issued_date=@license_issued_date,
                   license_expiry_date=@license_expiry_date,academic_title=@academic_title,
                   biography=@biography,default_slot_minutes=@default_slot_minutes,
                   accepts_online_booking=@accepts_online_booking,
                   portrait_jpeg=CASE WHEN @set_portrait=1 THEN @portrait_jpeg ELSE portrait_jpeg END,
                   is_active=IIF(@employment_status IN ('SUSPENDED','TERMINATED'),0,1),
                   updated_at_utc=SYSUTCDATETIME()
             WHERE doctor_id=@doctor_id AND row_ver=@expected_doctor_row_ver;
            IF @@ROWCOUNT=0 THROW 53045,N'Hồ sơ bác sĩ đã được người khác cập nhật.',1;
        END;

        IF @employment_status IN ('SUSPENDED','TERMINATED')
            UPDATE dbo.user_sessions SET revoked_at_utc=COALESCE(revoked_at_utc,SYSUTCDATETIME()),
                revocation_reason=COALESCE(revocation_reason,'ACCOUNT_CHANGED')
            WHERE user_id=@target_user_id AND revoked_at_utc IS NULL;

        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@employee_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"employmentStatus":"',@employment_status,N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'STAFF_ACCOUNT_UPDATED','EMPLOYEE',
            @entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

GRANT EXECUTE ON OBJECT::dbo.sp_get_public_doctor_portrait TO clinic_api_executor;
GO
