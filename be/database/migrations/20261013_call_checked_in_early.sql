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
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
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

CREATE OR ALTER PROCEDURE dbo.sp_clinic_get_reception
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),
            @business_date date;
    IF @branch_id IS NULL THROW 53750,N'Chi nhánh không tồn tại hoặc đã ngừng hoạt động.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;

    SELECT CONVERT(varchar(36),b.public_id) AS publicId,b.branch_code AS code,b.branch_name AS name,
           b.timezone_name AS timezoneName,b.medical_license_no AS medicalLicenseNo,
           b.phone,b.email,b.address_line AS addressLine,b.ward,b.district,b.province,
           @business_date AS businessDate,
           COALESCE((SELECT qs.status FROM dbo.queue_sessions qs WHERE qs.branch_id=@branch_id
             AND qs.queue_date_local=@business_date AND qs.queue_type='GENERAL'),'NONE') AS queueSessionStatus,
           COALESCE((SELECT qs.last_number FROM dbo.queue_sessions qs WHERE qs.branch_id=@branch_id
             AND qs.queue_date_local=@business_date AND qs.queue_type='GENERAL'),0) AS queueLastNumber,
           ((SELECT COUNT(*) FROM dbo.queue_tickets qt JOIN dbo.queue_sessions qs ON qs.queue_session_id=qt.queue_session_id
             WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date AND qs.queue_type='GENERAL'
               AND qt.status IN ('WAITING','CALLED','SERVING','SKIPPED'))
            +(SELECT COUNT(*) FROM dbo.reception_arrivals ra JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
              WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date AND qs.queue_type='GENERAL'
                AND ra.status IN ('WAITING','CALLED'))) AS openTicketCount,
           (SELECT COUNT(*) FROM dbo.appointments a JOIN dbo.appointment_slots s ON s.slot_id=a.slot_id
             WHERE a.branch_id=@branch_id AND s.service_date_local=@business_date
               AND a.status IN ('PENDING','CONFIRMED','CHECKED_IN','IN_PROGRESS')) AS activeAppointmentCount,
           b.check_in_early_minutes AS checkInEarlyMinutes,
           b.check_in_late_minutes AS checkInLateMinutes,b.walk_in_max_wait_minutes AS walkInMaxWaitMinutes
    FROM dbo.branches b WHERE b.branch_id=@branch_id;

    SELECT CONVERT(varchar(36),qt.public_id) AS publicId,CONVERT(varchar(36),e.public_id) AS encounterPublicId,
           qt.display_number AS displayNumber,qt.priority_level AS priorityLevel,qt.status,
           qt.issued_at_utc AS issuedAtUtc,qt.called_at_utc AS calledAtUtc,
           COALESCE(a.scheduled_start_utc,walk_slot.starts_at_utc) AS plannedStartUtc,
           CONVERT(char(5),COALESCE(appointment_slot.start_time_local,walk_slot.start_time_local),108) AS plannedStartTimeLocal,
           CASE WHEN e.status='WAITING' AND e.arrived_at_utc IS NOT NULL
                AND NOT EXISTS(SELECT 1 FROM dbo.queue_tickets busy
                  JOIN dbo.encounters active_encounter ON active_encounter.encounter_id=busy.encounter_id
                  JOIN dbo.queue_sessions busy_session ON busy_session.queue_session_id=busy.queue_session_id
                  WHERE active_encounter.attending_doctor_id=e.attending_doctor_id
                    AND busy.queue_ticket_id<>qt.queue_ticket_id AND busy.status='CALLED'
                    AND busy_session.queue_date_local=@business_date AND busy_session.branch_id=@branch_id)
                THEN CONVERT(bit,1) ELSE CONVERT(bit,0) END AS eligibleToCall,
           CASE WHEN COALESCE(a.scheduled_start_utc,walk_slot.starts_at_utc,qt.issued_at_utc)<=SYSUTCDATETIME() THEN 0
                ELSE DATEDIFF(MINUTE,SYSUTCDATETIME(),COALESCE(a.scheduled_start_utc,walk_slot.starts_at_utc,qt.issued_at_utc)) END AS estimatedWaitMinutes,
           qt.service_started_at_utc AS serviceStartedAtUtc,e.encounter_code AS encounterCode,
           e.encounter_source AS encounterSource,a.booking_channel AS bookingChannel,
           CONVERT(varchar(36),p.public_id) AS patientPublicId,p.patient_code AS patientCode,
           p.full_name AS patientName,p.date_of_birth AS patientDateOfBirth,p.gender AS patientGender,
           p.phone AS patientPhone,CONVERT(varchar(36),d.public_id) AS doctorPublicId,
           emp.full_name AS doctorName,CONVERT(varchar(36),r.public_id) AS roomPublicId,r.room_name AS roomName,
           initial_service.initialServiceCode,initial_service.initialServiceName,
           initial_service.initialServiceQuantity,initial_service.initialServiceUnitPrice,
           initial_service.initialServiceLineTotal,initial_service.initialServiceCurrencyCode
    FROM dbo.queue_tickets qt JOIN dbo.queue_sessions qs ON qs.queue_session_id=qt.queue_session_id
    JOIN dbo.encounters e ON e.encounter_id=qt.encounter_id JOIN dbo.patients p ON p.patient_id=e.patient_id
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    LEFT JOIN dbo.appointments a ON a.appointment_id=e.appointment_id
    LEFT JOIN dbo.appointment_slots appointment_slot ON appointment_slot.slot_id=a.slot_id
    LEFT JOIN dbo.appointment_slots walk_slot ON walk_slot.walk_in_encounter_id=e.encounter_id
    LEFT JOIN dbo.rooms r ON r.room_id=e.room_id
    OUTER APPLY
    (
        SELECT TOP (1) es.service_code_snapshot AS initialServiceCode,
               es.service_name_snapshot AS initialServiceName,
               CONVERT(varchar(30),es.quantity) AS initialServiceQuantity,
               CONVERT(varchar(30),es.unit_price_snapshot) AS initialServiceUnitPrice,
               CONVERT(varchar(30),es.line_amount) AS initialServiceLineTotal,
               CONVERT(varchar(3),'VND') AS initialServiceCurrencyCode
        FROM dbo.encounter_services es
        WHERE es.encounter_id=e.encounter_id
        ORDER BY es.ordered_at_utc,es.encounter_service_id
    ) initial_service
    WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date AND qs.queue_type='GENERAL'
      AND qs.status='OPEN' AND qt.status IN ('WAITING','CALLED','SERVING','SKIPPED')
    ORDER BY CASE qt.status WHEN 'SERVING' THEN 0 WHEN 'CALLED' THEN 1 WHEN 'WAITING' THEN 2 ELSE 3 END,
             qt.priority_level DESC,COALESCE(a.scheduled_start_utc,walk_slot.starts_at_utc),qt.issued_at_utc,qt.queue_number;

    SELECT CONVERT(varchar(36),a.public_id) AS publicId,a.appointment_code AS code,
           CONVERT(varchar(36),p.public_id) AS patientPublicId,p.patient_code AS patientCode,p.full_name AS patientName,
           CONVERT(varchar(36),d.public_id) AS doctorPublicId,emp.full_name AS doctorName,
           CONVERT(varchar(36),svc.public_id) AS servicePublicId,svc.service_name AS serviceName,
           CONVERT(varchar(36),r.public_id) AS roomPublicId,r.room_name AS roomName,
           a.scheduled_start_utc AS scheduledStartUtc,a.scheduled_end_utc AS scheduledEndUtc,
           CONVERT(char(5),sl.start_time_local,108) AS startTimeLocal,a.chief_complaint AS chiefComplaint
    FROM dbo.appointments a JOIN dbo.appointment_slots sl ON sl.slot_id=a.slot_id
    JOIN dbo.patients p ON p.patient_id=a.patient_id JOIN dbo.doctors d ON d.doctor_id=a.doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id JOIN dbo.services svc ON svc.service_id=a.service_id
    JOIN dbo.rooms r ON r.room_id=sl.room_id
    WHERE a.branch_id=@branch_id AND sl.service_date_local=@business_date AND a.status='CONFIRMED'
      AND NOT EXISTS(SELECT 1 FROM dbo.encounters e WHERE e.appointment_id=a.appointment_id AND e.status<>'CANCELLED')
    ORDER BY a.scheduled_start_utc,a.appointment_id;

    SELECT CONVERT(varchar(36),d.public_id) AS publicId,emp.full_name AS fullName
    FROM dbo.doctors d JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    WHERE d.is_active=1 AND emp.is_active=1 AND emp.employment_status='ACTIVE'
      AND (d.license_issued_date IS NULL OR d.license_issued_date<=@business_date)
      AND (d.license_expiry_date IS NULL OR d.license_expiry_date>=@business_date)
      AND EXISTS(SELECT 1 FROM dbo.doctor_branch_assignments a WHERE a.doctor_id=d.doctor_id
          AND a.branch_id=@branch_id AND a.is_active=1 AND a.effective_from<=@business_date
          AND (a.effective_to IS NULL OR a.effective_to>=@business_date))
    ORDER BY emp.full_name;

    SELECT CONVERT(varchar(36),public_id) AS publicId,room_code AS code,room_name AS name
    FROM dbo.rooms WHERE branch_id=@branch_id AND is_active=1 ORDER BY room_name;

    SELECT CONVERT(varchar(36),svc.public_id) AS publicId,svc.service_code AS code,svc.service_name AS name,
           CONVERT(varchar(30),bp.price_amount) AS priceAmount,bp.currency_code AS currencyCode
    FROM dbo.services svc CROSS APPLY(SELECT TOP(1) p.price_amount,p.currency_code
        FROM dbo.service_branch_prices p WHERE p.branch_id=@branch_id AND p.service_id=svc.service_id
          AND p.is_available=1 AND p.effective_from<=@business_date
          AND (p.effective_to IS NULL OR p.effective_to>=@business_date) ORDER BY p.effective_from DESC) bp
    WHERE svc.is_active=1 ORDER BY svc.service_name;

    SELECT CONVERT(varchar(36),d.public_id) AS doctorPublicId,CONVERT(varchar(36),svc.public_id) AS servicePublicId
    FROM dbo.doctor_services ds JOIN dbo.doctors d ON d.doctor_id=ds.doctor_id
    JOIN dbo.services svc ON svc.service_id=ds.service_id
    WHERE ds.is_active=1 AND d.is_active=1 AND svc.is_active=1
      AND EXISTS(SELECT 1 FROM dbo.doctor_branch_assignments a WHERE a.doctor_id=d.doctor_id
          AND a.branch_id=@branch_id AND a.is_active=1 AND a.effective_from<=@business_date
          AND (a.effective_to IS NULL OR a.effective_to>=@business_date));

    SELECT CONVERT(varchar(36),d.public_id) AS doctorPublicId,
           CONVERT(varchar(36),r.public_id) AS roomPublicId,
           CONVERT(varchar(36),svc.public_id) AS servicePublicId,
           s.starts_at_utc AS startsAtUtc,
           CONVERT(char(5),s.start_time_local,108) AS startTimeLocal
    FROM dbo.appointment_slots s
    JOIN dbo.branches b ON b.branch_id=s.branch_id AND b.is_active=1
    JOIN dbo.doctors d ON d.doctor_id=s.doctor_id AND d.is_active=1
      AND (d.license_issued_date IS NULL OR d.license_issued_date<=@business_date)
      AND (d.license_expiry_date IS NULL OR d.license_expiry_date>=@business_date)
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id AND emp.is_active=1 AND emp.employment_status='ACTIVE'
    JOIN dbo.doctor_branch_assignments dba ON dba.doctor_id=d.doctor_id AND dba.branch_id=@branch_id
      AND dba.is_active=1 AND dba.effective_from<=@business_date
      AND (dba.effective_to IS NULL OR dba.effective_to>=@business_date)
    JOIN dbo.rooms r ON r.room_id=s.room_id AND r.is_active=1
    JOIN dbo.doctor_services ds ON ds.doctor_id=d.doctor_id AND ds.is_active=1
    JOIN dbo.services svc ON svc.service_id=ds.service_id AND svc.is_active=1
    WHERE s.branch_id=@branch_id AND s.service_date_local=@business_date AND s.status='OPEN'
      AND s.walk_in_encounter_id IS NULL AND s.starts_at_utc>=SYSUTCDATETIME()
      AND s.starts_at_utc<=DATEADD(MINUTE,b.walk_in_max_wait_minutes,SYSUTCDATETIME())
      AND COALESCE(ds.custom_duration_min,svc.default_duration_min)<=DATEDIFF(MINUTE,s.starts_at_utc,s.ends_at_utc)
      AND EXISTS(SELECT 1 FROM dbo.service_branch_prices bp WHERE bp.branch_id=@branch_id
          AND bp.service_id=svc.service_id AND bp.is_available=1 AND bp.effective_from<=@business_date
          AND (bp.effective_to IS NULL OR bp.effective_to>=@business_date))
      AND NOT EXISTS(SELECT 1 FROM dbo.appointments a WHERE a.slot_id=s.slot_id AND a.occupies_slot=1)
    ORDER BY s.starts_at_utc,d.public_id,r.public_id,svc.public_id;
END;
GO
