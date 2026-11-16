USE PrivateClinicManagement;
GO
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_doctor_queue_action
    @actor_user_id bigint,
    @encounter_public_id uniqueidentifier,
    @action varchar(10),
    @reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @action IS NULL OR @action NOT IN ('SKIP','RECALL')
       OR LEN(TRIM(COALESCE(@reason,N'')))<10 OR LEN(@reason)>500
        THROW 53760,N'Hành động hoặc lý do điều phối số không hợp lệ.',1;

    DECLARE @encounter_id bigint,@branch_id bigint,@doctor_id bigint,@actor_doctor_id bigint;
    SELECT @encounter_id=e.encounter_id,@branch_id=e.branch_id,@doctor_id=e.attending_doctor_id
    FROM dbo.encounters e WHERE e.public_id=@encounter_public_id;
    IF @encounter_id IS NULL THROW 53802,N'Lượt khám không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    SELECT @actor_doctor_id=d.doctor_id FROM dbo.doctors d
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    WHERE emp.user_id=@actor_user_id AND emp.is_active=1
      AND emp.employment_status='ACTIVE' AND d.is_active=1;
    IF @actor_doctor_id IS NULL OR @actor_doctor_id<>@doctor_id
        THROW 53261,N'Chỉ bác sĩ phụ trách được điều phối số này.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @encounter_status varchar(20),@ticket_status varchar(20),@ticket_id bigint,
                @ticket_public_id uniqueidentifier,@display_number varchar(20),
                @session_status varchar(20),@session_date date,@business_date date;
        SELECT @encounter_status=e.status,@doctor_id=e.attending_doctor_id
        FROM dbo.encounters e WITH (UPDLOCK,HOLDLOCK)
        WHERE e.encounter_id=@encounter_id;
        IF @doctor_id<>@actor_doctor_id
            THROW 53261,N'Lượt khám đã đổi bác sĩ phụ trách.',1;
        SELECT @ticket_id=qt.queue_ticket_id,@ticket_public_id=qt.public_id,
               @ticket_status=qt.status,@display_number=qt.display_number,
               @session_status=qs.status,@session_date=qs.queue_date_local
        FROM dbo.queue_tickets qt WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.queue_sessions qs ON qs.queue_session_id=qt.queue_session_id
        WHERE qt.encounter_id=@encounter_id AND qs.queue_type='GENERAL';
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        IF @ticket_id IS NULL OR @encounter_status<>'WAITING' OR @session_status<>'OPEN'
           OR @session_date<>@business_date
           OR (@action='SKIP' AND @ticket_status<>'CALLED')
           OR (@action='RECALL' AND @ticket_status<>'SKIPPED')
            THROW 53762,N'Số hoặc lượt khám đã đổi trạng thái; tải lại hàng chờ.',1;
        IF @action='RECALL' AND EXISTS (
            SELECT 1 FROM dbo.queue_tickets other_ticket
            JOIN dbo.encounters other_encounter ON other_encounter.encounter_id=other_ticket.encounter_id
            JOIN dbo.queue_sessions other_session ON other_session.queue_session_id=other_ticket.queue_session_id
            WHERE other_encounter.attending_doctor_id=@doctor_id AND other_ticket.status='CALLED'
              AND other_ticket.queue_ticket_id<>@ticket_id
              AND other_session.branch_id=@branch_id AND other_session.queue_date_local=@business_date)
            THROW 53762,N'Bác sĩ còn số đã gọi chưa xử lý.',1;

        IF @action='SKIP'
            UPDATE dbo.queue_tickets SET status='SKIPPED',notes=TRIM(@reason)
            WHERE queue_ticket_id=@ticket_id AND status='CALLED';
        ELSE
            UPDATE dbo.queue_tickets SET status='CALLED',called_at_utc=SYSUTCDATETIME(),
                called_by_user_id=@actor_user_id,notes=TRIM(@reason)
            WHERE queue_ticket_id=@ticket_id AND status='SKIPPED';
        IF @@ROWCOUNT<>1 THROW 53762,N'Số đã đổi trạng thái; tải lại hàng chờ.',1;

        DECLARE @new_status varchar(20)=CASE WHEN @action='SKIP' THEN 'SKIPPED' ELSE 'CALLED' END;
        DECLARE @event_type varchar(50)=CASE WHEN @action='SKIP' THEN 'QUEUE_TICKET_SKIPPED'
            ELSE 'QUEUE_TICKET_RECALLED' END;
        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        VALUES('QUEUE_TICKET',CONVERT(varchar(36),@ticket_public_id),@event_type,
            CONCAT(N'{"queueTicketPublicId":"',CONVERT(varchar(36),@ticket_public_id),
                N'","encounterPublicId":"',CONVERT(varchar(36),@encounter_public_id),
                N'","displayNumber":"',STRING_ESCAPE(@display_number,'json'),N'"}'));
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@ticket_public_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"from":"',@ticket_status,N'","to":"',
            @new_status,N'","reason":"',STRING_ESCAPE(TRIM(@reason),'json'),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,@event_type,'QUEUE_TICKET',
            @entity_id=@entity_id,@new_values_json=@audit_json;
        COMMIT TRANSACTION;
        SELECT CONVERT(varchar(36),@ticket_public_id) AS queueTicketPublicId,
            CONVERT(varchar(36),@encounter_public_id) AS encounterPublicId,
            @display_number AS displayNumber,@new_status AS status;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_preview_doctor_next_queue_ticket
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),
            @doctor_id bigint;
    IF @branch_id IS NULL THROW 53801,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    SELECT @doctor_id=d.doctor_id FROM dbo.doctors d
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    WHERE emp.user_id=@actor_user_id AND emp.is_active=1
      AND emp.employment_status='ACTIVE' AND d.is_active=1;
    IF @doctor_id IS NULL THROW 53260,N'Chỉ bác sĩ được xem số khám kế tiếp.',1;

    DECLARE @business_date date;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    SELECT TOP (1) CONVERT(varchar(36),e.public_id) AS encounterPublicId,
           qt.display_number AS displayNumber,p.full_name AS patientName,
           p.patient_code AS patientCode,r.room_name AS roomName
    FROM dbo.queue_tickets qt
    JOIN dbo.queue_sessions qs ON qs.queue_session_id=qt.queue_session_id
    JOIN dbo.encounters e ON e.encounter_id=qt.encounter_id AND e.status='WAITING'
    JOIN dbo.patients p ON p.patient_id=e.patient_id
    LEFT JOIN dbo.rooms r ON r.room_id=e.room_id
    LEFT JOIN dbo.appointments a ON a.appointment_id=e.appointment_id
    LEFT JOIN dbo.appointment_slots ws ON ws.walk_in_encounter_id=e.encounter_id
    WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date
      AND qs.queue_type='GENERAL' AND qs.status='OPEN' AND qt.status='WAITING'
      AND e.attending_doctor_id=@doctor_id AND e.arrived_at_utc IS NOT NULL
      AND NOT EXISTS (
          SELECT 1 FROM dbo.queue_tickets busy
          JOIN dbo.encounters active_encounter ON active_encounter.encounter_id=busy.encounter_id
          JOIN dbo.queue_sessions busy_session ON busy_session.queue_session_id=busy.queue_session_id
          WHERE active_encounter.attending_doctor_id=@doctor_id
            AND busy.queue_ticket_id<>qt.queue_ticket_id AND busy.status='CALLED'
            AND busy_session.queue_date_local=@business_date AND busy_session.branch_id=@branch_id)
    ORDER BY qt.priority_level DESC,
             CASE WHEN a.appointment_id IS NOT NULL THEN 0 ELSE 1 END,
             COALESCE(a.scheduled_start_utc,ws.starts_at_utc,qt.issued_at_utc),
             qt.issued_at_utc,qt.queue_number;
END;
GO
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_doctor_queue_action TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_preview_doctor_next_queue_ticket TO clinic_api_executor;
GO
