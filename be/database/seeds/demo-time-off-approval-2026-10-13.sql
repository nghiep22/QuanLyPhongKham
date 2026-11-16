USE PrivateClinicManagement;
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE @branch_id bigint = (SELECT branch_id FROM dbo.branches WHERE branch_code='MAIN' AND is_active=1);
DECLARE @branch_public_id uniqueidentifier = (SELECT public_id FROM dbo.branches WHERE branch_id=@branch_id);
DECLARE @timezone_name sysname = (SELECT timezone_name FROM dbo.branches WHERE branch_id=@branch_id);
DECLARE @service_date date = '2026-10-13';
DECLARE @local_start time(0) = '08:00';
DECLARE @local_end time(0) = '14:00';
DECLARE @starts_utc datetime2(3) = CONVERT(datetime2(3),
    DATEADD(MINUTE, DATEDIFF(MINUTE, CONVERT(time(0),'00:00'), @local_start), CONVERT(datetime2(0),@service_date))
    AT TIME ZONE @timezone_name AT TIME ZONE 'UTC');
DECLARE @ends_utc datetime2(3) = CONVERT(datetime2(3),
    DATEADD(MINUTE, DATEDIFF(MINUTE, CONVERT(time(0),'00:00'), @local_end), CONVERT(datetime2(0),@service_date))
    AT TIME ZONE @timezone_name AT TIME ZONE 'UTC');

DECLARE @candidates TABLE (username nvarchar(80) PRIMARY KEY, user_id bigint, doctor_id bigint);
INSERT @candidates(username,user_id,doctor_id)
SELECT u.username,u.user_id,d.doctor_id
FROM dbo.users u
JOIN dbo.employees e ON e.user_id=u.user_id AND e.employee_type='DOCTOR'
JOIN dbo.doctors d ON d.employee_id=e.employee_id
WHERE u.username IN (N'd26.doctor.03',N'd26.doctor.04',N'd26.doctor.05')
  AND u.status='ACTIVE' AND e.is_active=1 AND e.employment_status='ACTIVE' AND d.is_active=1;

IF @branch_id IS NULL OR (SELECT COUNT(*) FROM @candidates)<>3
    THROW 53740,N'Thiếu chi nhánh hoặc tài khoản bác sĩ mẫu.',1;
IF @starts_utc<=SYSUTCDATETIME()
    THROW 53752,N'Ngày thử báo bận đã qua.',1;
IF EXISTS (
    SELECT 1 FROM @candidates c
    WHERE NOT EXISTS (
        SELECT 1 FROM dbo.doctor_time_off t
        WHERE t.doctor_id=c.doctor_id AND t.status IN ('PENDING','APPROVED')
          AND t.starts_at_utc<@ends_utc AND t.ends_at_utc>@starts_utc)
      AND (NOT EXISTS (
        SELECT 1 FROM dbo.appointment_slots s
        JOIN dbo.doctor_working_schedules w ON w.working_schedule_id=s.working_schedule_id
        WHERE s.doctor_id=c.doctor_id AND s.branch_id=@branch_id AND s.service_date_local=@service_date
          AND s.start_time_local>=@local_start AND s.end_time_local<=@local_end
          AND s.status='OPEN' AND w.workflow_status='PUBLISHED')
       OR EXISTS (
        SELECT 1 FROM dbo.appointments a
        WHERE a.doctor_id=c.doctor_id AND a.branch_id=@branch_id AND a.occupies_slot=1
          AND a.scheduled_start_utc<@ends_utc AND a.scheduled_end_utc>@starts_utc)))
    THROW 52009,N'Một bác sĩ không có slot trống hoặc đã có lịch hẹn trùng.',1;

BEGIN TRANSACTION;
DECLARE @username nvarchar(80), @user_id bigint, @doctor_id bigint, @created_id uniqueidentifier;
DECLARE candidates CURSOR LOCAL FAST_FORWARD FOR
    SELECT username,user_id,doctor_id FROM @candidates ORDER BY username;
OPEN candidates;
FETCH NEXT FROM candidates INTO @username,@user_id,@doctor_id;
WHILE @@FETCH_STATUS=0
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM dbo.doctor_time_off t
        WHERE t.doctor_id=@doctor_id AND t.status IN ('PENDING','APPROVED')
          AND t.starts_at_utc<@ends_utc AND t.ends_at_utc>@starts_utc)
    BEGIN
        EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@user_id;
        EXEC dbo.sp_clinic_request_time_off
            @actor_user_id=@user_id,@branch_public_id=@branch_public_id,
            @service_date_local=@service_date,@local_start_time=@local_start,@local_end_time=@local_end,
            @reason=N'Dữ liệu thử duyệt nghỉ: chưa có lịch hẹn trùng ca',
            @time_off_public_id=@created_id OUTPUT;
    END;
    FETCH NEXT FROM candidates INTO @username,@user_id,@doctor_id;
END;
CLOSE candidates;
DEALLOCATE candidates;
EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=NULL;
COMMIT TRANSACTION;

SELECT c.username,e.full_name AS doctorName,CONVERT(varchar(36),t.public_id) AS timeOffPublicId,
       t.status,CONVERT(varchar(10),t.starts_at_utc AT TIME ZONE 'UTC' AT TIME ZONE @timezone_name,23) AS serviceDate,
       (SELECT COUNT(*) FROM dbo.appointments a WHERE a.doctor_id=c.doctor_id AND a.branch_id=@branch_id
           AND a.occupies_slot=1 AND a.scheduled_start_utc<t.ends_at_utc
           AND a.scheduled_end_utc>t.starts_at_utc) AS appointmentConflictCount
FROM @candidates c
JOIN dbo.employees e ON e.user_id=c.user_id
JOIN dbo.doctor_time_off t ON t.doctor_id=c.doctor_id AND t.branch_id=@branch_id
    AND t.starts_at_utc=@starts_utc AND t.ends_at_utc=@ends_utc
WHERE t.status IN ('PENDING','APPROVED')
ORDER BY c.username;
GO
