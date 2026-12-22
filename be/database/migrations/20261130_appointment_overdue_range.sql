-- Apply before deploying appointment date-range filtering. Existing callers keep day filtering.
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_admin_appointments
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier,
    @service_date_local date,
    @status varchar(20)=NULL,
    @query nvarchar(100)=NULL,
    @service_date_to date=NULL,
    @overdue_only bit=0
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id),
            @doctor_only bit = 0, @doctor_id bigint;
    IF @branch_id IS NULL THROW 53740,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'APPOINTMENTS_MANAGE',@branch_id;
    SET @service_date_to=COALESCE(@service_date_to,@service_date_local);
    IF @service_date_local IS NULL OR @service_date_to<@service_date_local
       OR DATEDIFF(DAY,@service_date_local,@service_date_to)>30
        THROW 53700,N'Khoảng ngày tra cứu tối đa 31 ngày.',1;
    IF EXISTS (SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles role ON role.role_id = ur.role_id
               WHERE ur.user_id = @actor_user_id AND role.role_code = 'DOCTOR' AND ur.is_active = 1
                 AND ur.valid_from_utc <= SYSUTCDATETIME()
                 AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc > SYSUTCDATETIME())
                 AND (ur.branch_id IS NULL OR ur.branch_id = @branch_id))
       AND NOT EXISTS (SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles role ON role.role_id = ur.role_id
                       WHERE ur.user_id = @actor_user_id AND role.role_code IN ('ADMIN','MANAGER','RECEPTIONIST')
                         AND ur.is_active = 1 AND ur.valid_from_utc <= SYSUTCDATETIME()
                         AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc > SYSUTCDATETIME())
                         AND (ur.branch_id IS NULL OR ur.branch_id = @branch_id))
    BEGIN
        SET @doctor_only = 1;
        SELECT @doctor_id = d.doctor_id FROM dbo.doctors d
        JOIN dbo.employees emp ON emp.employee_id = d.employee_id WHERE emp.user_id = @actor_user_id;
    END;
    SELECT TOP(201) CONVERT(varchar(36),a.public_id) AS publicId,a.appointment_code AS code,a.status,
        a.booking_channel AS bookingChannel,a.scheduled_start_utc AS scheduledStartUtc,
        a.scheduled_end_utc AS scheduledEndUtc,a.hold_expires_at_utc AS holdExpiresAtUtc,
        a.chief_complaint AS chiefComplaint,a.patient_note AS patientNote,a.cancellation_reason AS cancellationReason,
        sl.service_date_local AS serviceDateLocal,CONVERT(char(5),sl.start_time_local,108) AS startTimeLocal,
        CONVERT(char(5),sl.end_time_local,108) AS endTimeLocal,CONVERT(varchar(36),sl.public_id) AS slotPublicId,
        CONVERT(varchar(36),b.public_id) AS branchPublicId,b.branch_name AS branchName,b.timezone_name AS timezoneName,
        CONVERT(varchar(36),p.public_id) AS patientPublicId,p.patient_code AS patientCode,p.full_name AS patientName,
        CONVERT(varchar(36),d.public_id) AS doctorPublicId,e.full_name AS doctorName,
        CONVERT(varchar(36),svc.public_id) AS servicePublicId,svc.service_code AS serviceCode,svc.service_name AS serviceName,
        r.room_name AS roomName,a.row_ver AS rowVersion
    FROM dbo.appointments a JOIN dbo.appointment_slots sl ON sl.slot_id=a.slot_id
    JOIN dbo.branches b ON b.branch_id=a.branch_id JOIN dbo.patients p ON p.patient_id=a.patient_id
    JOIN dbo.doctors d ON d.doctor_id=a.doctor_id JOIN dbo.employees e ON e.employee_id=d.employee_id
    JOIN dbo.services svc ON svc.service_id=a.service_id JOIN dbo.rooms r ON r.room_id=sl.room_id
    WHERE a.branch_id=@branch_id AND sl.service_date_local BETWEEN @service_date_local AND @service_date_to
      AND (@overdue_only=0 OR (a.status='CONFIRMED' AND a.scheduled_end_utc<=SYSUTCDATETIME()))
      AND (@doctor_only = 0 OR a.doctor_id = @doctor_id)
      AND (@status IS NULL OR a.status=@status)
      AND (@query IS NULL OR a.appointment_code LIKE '%'+CONVERT(varchar(100),@query)+'%'
           OR p.patient_code LIKE '%'+CONVERT(varchar(100),@query)+'%' OR p.full_name LIKE N'%'+@query+N'%')
    ORDER BY a.scheduled_start_utc,a.appointment_id;
END;
GO
