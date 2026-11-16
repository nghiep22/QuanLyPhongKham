USE PrivateClinicManagement;
GO
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO

-- Doctor-only accounts may see and act on appointments assigned to them.
-- Reception staff and management retain branch-wide operations.
DELETE rp FROM dbo.role_permissions rp
JOIN dbo.roles r ON r.role_id = rp.role_id AND r.role_code = 'DOCTOR'
JOIN dbo.permissions p ON p.permission_id = rp.permission_id AND p.permission_code = 'QUEUE_MANAGE';
GO
CREATE OR ALTER PROCEDURE dbo.sp_assert_appointment_access
    @actor_user_id bigint,
    @appointment_id bigint,
    @allow_patient_self bit = 1
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_actor @actor_user_id;

    DECLARE @branch_id bigint, @patient_id bigint, @doctor_only bit = 0;
    SELECT @branch_id = branch_id, @patient_id = patient_id
    FROM dbo.appointments WHERE appointment_id = @appointment_id;
    IF @branch_id IS NULL THROW 53100, N'Lịch hẹn không tồn tại.', 1;

    IF EXISTS (SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id = ur.role_id
               WHERE ur.user_id = @actor_user_id AND r.role_code = 'DOCTOR' AND ur.is_active = 1
                 AND ur.valid_from_utc <= SYSUTCDATETIME()
                 AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc > SYSUTCDATETIME())
                 AND (ur.branch_id IS NULL OR ur.branch_id = @branch_id))
       AND NOT EXISTS (SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id = ur.role_id
                       WHERE ur.user_id = @actor_user_id AND r.role_code IN ('ADMIN','MANAGER','RECEPTIONIST')
                         AND ur.is_active = 1 AND ur.valid_from_utc <= SYSUTCDATETIME()
                         AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc > SYSUTCDATETIME())
                         AND (ur.branch_id IS NULL OR ur.branch_id = @branch_id))
        SET @doctor_only = 1;

    IF EXISTS
    (
        SELECT 1
        FROM dbo.user_roles ur
        JOIN dbo.roles r ON r.role_id = ur.role_id AND r.is_active = 1
        LEFT JOIN dbo.role_permissions rp ON rp.role_id = r.role_id
        LEFT JOIN dbo.permissions p ON p.permission_id = rp.permission_id
        WHERE ur.user_id = @actor_user_id AND ur.is_active = 1
          AND ur.valid_from_utc <= SYSUTCDATETIME()
          AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc > SYSUTCDATETIME())
          AND (ur.branch_id IS NULL OR ur.branch_id = @branch_id)
          AND (r.role_code = 'ADMIN' OR p.permission_code = 'APPOINTMENTS_MANAGE')
          AND (@doctor_only = 0 OR EXISTS
              (SELECT 1 FROM dbo.appointments a JOIN dbo.doctors d ON d.doctor_id = a.doctor_id
               JOIN dbo.employees emp ON emp.employee_id = d.employee_id
               WHERE a.appointment_id = @appointment_id AND emp.user_id = @actor_user_id))
    )
        RETURN;

    IF @allow_patient_self = 1
       AND EXISTS
       (
           SELECT 1 FROM dbo.user_patient_access
           WHERE user_id = @actor_user_id AND patient_id =
             (SELECT canonical_patient_id FROM dbo.v_patient_identity_members WHERE patient_id=@patient_id)
             AND status = 'ACTIVE' AND is_booking_allowed = 1 AND revoked_at_utc IS NULL
       )
       AND EXISTS
       (
           SELECT 1
           FROM dbo.user_roles ur
           JOIN dbo.roles r ON r.role_id = ur.role_id AND r.is_active = 1
           LEFT JOIN dbo.role_permissions rp ON rp.role_id = r.role_id
           LEFT JOIN dbo.permissions p ON p.permission_id = rp.permission_id
           WHERE ur.user_id = @actor_user_id AND ur.is_active = 1
             AND ur.valid_from_utc <= SYSUTCDATETIME()
             AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc > SYSUTCDATETIME())
             AND (ur.branch_id IS NULL OR ur.branch_id = @branch_id)
             AND (r.role_code = 'ADMIN' OR p.permission_code = 'APPOINTMENTS_SELF')
       )
        RETURN;

    THROW 53101, N'Không có quyền thao tác lịch hẹn này.', 1;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_admin_appointments
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier,
    @service_date_local date,
    @status varchar(20)=NULL,
    @query nvarchar(100)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id),
            @doctor_only bit = 0, @doctor_id bigint;
    IF @branch_id IS NULL THROW 53740,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'APPOINTMENTS_MANAGE',@branch_id;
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
    SELECT TOP(200) CONVERT(varchar(36),a.public_id) AS publicId,a.appointment_code AS code,a.status,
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
    WHERE a.branch_id=@branch_id AND sl.service_date_local=@service_date_local
      AND (@doctor_only = 0 OR a.doctor_id = @doctor_id)
      AND (@status IS NULL OR a.status=@status)
      AND (@query IS NULL OR a.appointment_code LIKE '%'+CONVERT(varchar(100),@query)+'%'
           OR p.patient_code LIKE '%'+CONVERT(varchar(100),@query)+'%' OR p.full_name LIKE N'%'+@query+N'%')
    ORDER BY a.scheduled_start_utc,a.appointment_id;
END;
GO
