USE PrivateClinicManagement;
GO
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.sp_call_next_queue_ticket
    @actor_user_id bigint,
    @branch_id bigint,
    @queue_type varchar(20)='GENERAL',
    @queue_ticket_id bigint OUTPUT,
    @encounter_id bigint OUTPUT,
    @display_number varchar(20) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @queue_type NOT IN ('GENERAL','PRIORITY','LAB','PHARMACY')
        THROW 53201,N'Loại hàng đợi không hợp lệ.',1;
    DECLARE @doctor_only bit=0,@actor_doctor_id bigint;
    IF EXISTS (SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles role ON role.role_id=ur.role_id
               WHERE ur.user_id=@actor_user_id AND role.role_code='DOCTOR' AND ur.is_active=1
                 AND ur.valid_from_utc<=SYSUTCDATETIME()
                 AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
                 AND (ur.branch_id IS NULL OR ur.branch_id=@branch_id))
       AND NOT EXISTS (SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles role ON role.role_id=ur.role_id
                       WHERE ur.user_id=@actor_user_id AND role.role_code IN ('ADMIN','MANAGER','RECEPTIONIST','NURSE')
                         AND ur.is_active=1 AND ur.valid_from_utc<=SYSUTCDATETIME()
                         AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
                         AND (ur.branch_id IS NULL OR ur.branch_id=@branch_id))
    BEGIN
        SET @doctor_only=1;
        SELECT @actor_doctor_id=d.doctor_id FROM dbo.doctors d
        JOIN dbo.employees emp ON emp.employee_id=d.employee_id
        WHERE emp.user_id=@actor_user_id AND d.is_active=1 AND emp.is_active=1;
        IF @queue_type<>'GENERAL' OR @actor_doctor_id IS NULL
            THROW 53201,N'Bác sĩ chỉ được gọi hàng đợi khám của mình.',1;
        EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    END
    ELSE EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    SET @queue_ticket_id=NULL; SET @encounter_id=NULL; SET @display_number=NULL;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @business_date date;
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        SELECT TOP (1)
            @queue_ticket_id=qt.queue_ticket_id,@encounter_id=qt.encounter_id,
            @display_number=qt.display_number
        FROM dbo.queue_tickets qt WITH (UPDLOCK,READPAST,ROWLOCK)
        JOIN dbo.queue_sessions qs ON qs.queue_session_id=qt.queue_session_id
        JOIN dbo.encounters e ON e.encounter_id=qt.encounter_id AND e.status='WAITING'
        LEFT JOIN dbo.appointments a ON a.appointment_id=e.appointment_id
        LEFT JOIN dbo.appointment_slots ws ON ws.walk_in_encounter_id=e.encounter_id
        WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date
          AND qs.queue_type=@queue_type AND qs.status='OPEN' AND qt.status='WAITING'
          AND (@doctor_only=0 OR e.attending_doctor_id=@actor_doctor_id)
          AND e.arrived_at_utc IS NOT NULL
          AND (@queue_type<>'GENERAL' OR NOT EXISTS
              (SELECT 1 FROM dbo.queue_tickets busy
               JOIN dbo.encounters active_encounter ON active_encounter.encounter_id=busy.encounter_id
               JOIN dbo.queue_sessions busy_session ON busy_session.queue_session_id=busy.queue_session_id
               WHERE active_encounter.attending_doctor_id=e.attending_doctor_id
                 AND busy.queue_ticket_id<>qt.queue_ticket_id AND busy.status='CALLED'
                 AND busy_session.queue_date_local=@business_date AND busy_session.branch_id=@branch_id))
        ORDER BY qt.priority_level DESC,
                 CASE WHEN a.appointment_id IS NOT NULL THEN 0 ELSE 1 END,
                 COALESCE(a.scheduled_start_utc,ws.starts_at_utc,qt.issued_at_utc),
                 qt.issued_at_utc,qt.queue_number;

        IF @queue_ticket_id IS NOT NULL
        BEGIN
            UPDATE dbo.queue_tickets
               SET status='CALLED',called_at_utc=SYSUTCDATETIME(),called_by_user_id=@actor_user_id
             WHERE queue_ticket_id=@queue_ticket_id;
            DECLARE @queue_ticket_public_id uniqueidentifier=(SELECT public_id FROM dbo.queue_tickets WHERE queue_ticket_id=@queue_ticket_id);
            DECLARE @encounter_public_id uniqueidentifier=(SELECT public_id FROM dbo.encounters WHERE encounter_id=@encounter_id);
            INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
            VALUES('QUEUE_TICKET',CONVERT(varchar(36),@queue_ticket_public_id),'QUEUE_TICKET_CALLED',
                CONCAT(N'{"queueTicketPublicId":"',CONVERT(varchar(36),@queue_ticket_public_id),
                       N'","encounterPublicId":"',CONVERT(varchar(36),@encounter_public_id),
                       N'","displayNumber":"',@display_number,N'"}'));
            DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@queue_ticket_public_id);
            EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'QUEUE_TICKET_CALLED',
                 'QUEUE_TICKET',@entity_id;
        END;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO
