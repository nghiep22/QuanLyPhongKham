USE PrivateClinicManagement;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_schedule_slots_by_date
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier,
    @service_date_local date
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint = (SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1);
    IF @branch_id IS NULL THROW 53740,N'Chi nhánh không tồn tại hoặc đã ngừng hoạt động.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'SCHEDULES_MANAGE',@branch_id;

    SELECT CONVERT(varchar(36),s.public_id) AS publicId,
           CONVERT(varchar(36),w.public_id) AS schedulePublicId,
           CONVERT(varchar(36),d.public_id) AS doctorPublicId,
           e.full_name AS doctorName,
           CONVERT(varchar(36),r.public_id) AS roomPublicId,
           r.room_name AS roomName,
           s.service_date_local AS serviceDateLocal,
           CONVERT(char(5),s.start_time_local,108) AS startTimeLocal,
           CONVERT(char(5),s.end_time_local,108) AS endTimeLocal,
           s.status,
           s.blocked_reason AS blockedReason
    FROM dbo.appointment_slots s
    JOIN dbo.doctor_working_schedules w ON w.working_schedule_id=s.working_schedule_id
    JOIN dbo.doctors d ON d.doctor_id=s.doctor_id
    JOIN dbo.employees e ON e.employee_id=d.employee_id
    JOIN dbo.rooms r ON r.room_id=s.room_id
    WHERE s.branch_id=@branch_id AND s.service_date_local=@service_date_local
    ORDER BY s.start_time_local,e.full_name,r.room_name;
END;
GO

GRANT EXECUTE ON OBJECT::dbo.sp_clinic_list_schedule_slots_by_date TO clinic_api_executor;
GO
