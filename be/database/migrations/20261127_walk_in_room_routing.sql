-- Continuous reception: service -> configured room -> current responsible doctor.
-- No appointment slots are created or consumed by walk-ins.
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
IF OBJECT_ID(N'dbo.room_service_assignments',N'U') IS NULL
BEGIN
    CREATE TABLE dbo.room_service_assignments (
        room_id bigint NOT NULL REFERENCES dbo.rooms(room_id),
        service_id bigint NOT NULL REFERENCES dbo.services(service_id),
        is_active bit NOT NULL DEFAULT(1),
        CONSTRAINT PK_room_service_assignments PRIMARY KEY(room_id,service_id)
    );
END;
IF OBJECT_ID(N'dbo.room_doctor_coverage',N'U') IS NULL
BEGIN
    CREATE TABLE dbo.room_doctor_coverage (
        room_id bigint NOT NULL PRIMARY KEY REFERENCES dbo.rooms(room_id),
        doctor_id bigint NOT NULL REFERENCES dbo.doctors(doctor_id),
        is_accepting bit NOT NULL DEFAULT(1),
        updated_at_utc datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME()
    );
END;
GO
CREATE OR ALTER FUNCTION dbo.fn_walk_in_room_routes(@branch_id bigint,@business_date date)
RETURNS TABLE
AS RETURN
(
    SELECT r.room_id,r.room_code,r.room_name,rsa.service_id,coverage.doctor_id,
           CONVERT(varchar(36),r.public_id) AS roomPublicId,
           CONVERT(varchar(36),s.public_id) AS servicePublicId,
           CONVERT(varchar(36),d.public_id) AS doctorPublicId,emp.full_name AS doctorName,
           (SELECT COUNT(*) FROM dbo.encounters e WHERE e.room_id=r.room_id
             AND e.status IN ('WAITING','IN_PROGRESS')) AS pendingCount
    FROM dbo.room_service_assignments rsa
    JOIN dbo.rooms r ON r.room_id=rsa.room_id AND r.is_active=1
    JOIN dbo.branches b ON b.branch_id=r.branch_id AND b.is_active=1
    JOIN dbo.services s ON s.service_id=rsa.service_id AND s.is_active=1
    JOIN dbo.room_doctor_coverage coverage ON coverage.room_id=r.room_id AND coverage.is_accepting=1
    JOIN dbo.doctors d ON d.doctor_id=coverage.doctor_id AND d.is_active=1
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id AND emp.is_active=1 AND emp.employment_status='ACTIVE'
    JOIN dbo.users u ON u.user_id=emp.user_id AND u.status='ACTIVE'
    JOIN dbo.doctor_services ds ON ds.doctor_id=d.doctor_id AND ds.service_id=s.service_id AND ds.is_active=1
    WHERE rsa.is_active=1 AND r.branch_id=@branch_id
      AND (s.service_type NOT IN ('CONSULTATION','LAB','IMAGING','PROCEDURE','VACCINATION')
        OR r.room_type=CASE WHEN s.service_type='VACCINATION' THEN 'PROCEDURE' ELSE s.service_type END)
      AND (d.license_issued_date IS NULL OR d.license_issued_date<=@business_date)
      AND (d.license_expiry_date IS NULL OR d.license_expiry_date>=@business_date)
      AND EXISTS(SELECT 1 FROM dbo.doctor_branch_assignments a WHERE a.doctor_id=d.doctor_id
        AND a.branch_id=@branch_id AND a.is_active=1 AND a.effective_from<=@business_date
        AND (a.effective_to IS NULL OR a.effective_to>=@business_date))
      AND EXISTS(SELECT 1 FROM dbo.service_branch_prices p WHERE p.service_id=s.service_id
        AND p.branch_id=@branch_id AND p.is_available=1 AND p.effective_from<=@business_date
        AND (p.effective_to IS NULL OR p.effective_to>=@business_date))
);
GO

CREATE OR ALTER PROCEDURE dbo.sp_create_walk_in_encounter
    @actor_user_id bigint,
    @branch_id bigint,
    @patient_id bigint,
    @doctor_id bigint,
    @room_id bigint,
    @service_id bigint,
    @chief_complaint nvarchar(1000) = NULL,
    @priority_level tinyint = 0,
    @idempotency_key uniqueidentifier,
    @encounter_id bigint OUTPUT,
    @queue_ticket_id bigint OUTPUT,
    @display_number varchar(20) OUTPUT,
    @arrival_id bigint = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @priority_level NOT BETWEEN 0 AND 9
        THROW 53201,N'Mức ưu tiên hàng đợi phải từ 0 đến 9.',1;
    IF NOT EXISTS(SELECT 1 FROM dbo.branches WHERE branch_id=@branch_id AND is_active=1)
        THROW 53215,N'Chi nhánh không tồn tại hoặc đã ngừng hoạt động.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CREATE',@branch_id;
    DECLARE @request_hash binary(32)=HASHBYTES('SHA2_256',CONCAT(
        @branch_id,'|',@patient_id,'|',@doctor_id,'|',@room_id,'|',@service_id,'|',
        COALESCE(@chief_complaint,N''),'|',@priority_level));

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @old_hash binary(32),@old_state varchar(20),@old_resource bigint;
        SELECT @old_hash=request_hash,@old_state=status,@old_resource=resource_id
        FROM dbo.idempotency_requests WITH (UPDLOCK,HOLDLOCK)
        WHERE actor_user_id=@actor_user_id AND operation_code='CREATE_WALK_IN'
          AND idempotency_key=@idempotency_key;
        IF @old_hash IS NOT NULL
        BEGIN
            IF @old_hash<>@request_hash THROW 53212,N'Idempotency key đã dùng với payload khác.',1;
            IF @old_state='COMPLETED'
            BEGIN
                SET @encounter_id=@old_resource;
                SELECT @queue_ticket_id=queue_ticket_id,@display_number=display_number
                FROM dbo.queue_tickets WHERE encounter_id=@encounter_id;
                COMMIT TRANSACTION; RETURN;
            END;
            THROW 53213,N'Yêu cầu walk-in đang được xử lý.',1;
        END;
        INSERT dbo.idempotency_requests
            (actor_user_id,operation_code,idempotency_key,request_hash,status,expires_at_utc)
        VALUES (@actor_user_id,'CREATE_WALK_IN',@idempotency_key,@request_hash,'PROCESSING',DATEADD(DAY,1,SYSUTCDATETIME()));

        IF NOT EXISTS (SELECT 1 FROM dbo.patients WITH (UPDLOCK,HOLDLOCK)
                       WHERE patient_id=@patient_id AND status='ACTIVE')
            THROW 53214,N'Bệnh nhân không hợp lệ.',1;
        IF NOT EXISTS (SELECT 1 FROM dbo.rooms WHERE room_id=@room_id AND branch_id=@branch_id AND is_active=1)
            THROW 53215,N'Phòng không thuộc chi nhánh hoặc ngừng hoạt động.',1;
        IF EXISTS (SELECT 1 FROM dbo.services svc CROSS JOIN dbo.rooms r
                   WHERE svc.service_id=@service_id AND r.room_id=@room_id
                     AND svc.service_type IN ('CONSULTATION','LAB','IMAGING','PROCEDURE','VACCINATION')
                     AND r.room_type <> CASE WHEN svc.service_type='VACCINATION' THEN 'PROCEDURE' ELSE svc.service_type END)
            THROW 53215,N'Phòng không phù hợp với loại dịch vụ.',1;
        DECLARE @business_date date;
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        IF NOT EXISTS(
            SELECT 1 FROM dbo.doctors d JOIN dbo.employees e ON e.employee_id=d.employee_id
            WHERE d.doctor_id=@doctor_id AND d.is_active=1 AND e.is_active=1 AND e.employment_status='ACTIVE'
              AND (d.license_issued_date IS NULL OR d.license_issued_date<=@business_date)
              AND (d.license_expiry_date IS NULL OR d.license_expiry_date>=@business_date))
            THROW 53216,N'Bác sĩ ngừng hoạt động hoặc giấy phép không còn hiệu lực.',1;
        IF NOT EXISTS(SELECT 1 FROM dbo.doctor_branch_assignments
            WHERE doctor_id=@doctor_id AND branch_id=@branch_id AND is_active=1
              AND effective_from<=@business_date AND (effective_to IS NULL OR effective_to>=@business_date))
            THROW 53216,N'Bác sĩ không được phân công tại chi nhánh trong ngày tiếp nhận.',1;
        IF NOT EXISTS (SELECT 1 FROM dbo.doctor_services ds JOIN dbo.services svc ON svc.service_id=ds.service_id
                       WHERE ds.doctor_id=@doctor_id AND ds.service_id=@service_id
                         AND ds.is_active=1 AND svc.is_active=1)
            THROW 53217,N'Bác sĩ không thực hiện dịch vụ.',1;
        DECLARE @unit_price decimal(19,2);
        SELECT TOP(1) @unit_price=price_amount FROM dbo.service_branch_prices
        WHERE branch_id=@branch_id AND service_id=@service_id AND is_available=1
          AND effective_from<=@business_date AND (effective_to IS NULL OR effective_to>=@business_date)
        ORDER BY effective_from DESC;
        IF @unit_price IS NULL THROW 53218,N'Dịch vụ không có giá hiệu lực tại chi nhánh.',1;
        IF NOT EXISTS (SELECT 1 FROM dbo.fn_walk_in_room_routes(@branch_id,@business_date)
            WHERE service_id=@service_id AND room_id=@room_id AND doctor_id=@doctor_id)
            THROW 53268,N'Phòng chưa được cấu hình nhận dịch vụ hoặc bác sĩ phụ trách đã thay đổi.',1;
        DECLARE @encounter_code varchar(40);
        EXEC dbo.sp_next_document_number @branch_id,'ENCOUNTER',@business_date,'LK',@encounter_code OUTPUT;
        INSERT dbo.encounters
            (encounter_code,appointment_id,branch_id,patient_id,attending_doctor_id,room_id,
             encounter_source,status,arrived_at_utc,chief_complaint,created_by_user_id,
             occupies_appointment,is_in_progress)
        VALUES
            (@encounter_code,NULL,@branch_id,@patient_id,@doctor_id,@room_id,
             'WALK_IN','WAITING',SYSUTCDATETIME(),@chief_complaint,@actor_user_id,1,0);
        SET @encounter_id=SCOPE_IDENTITY();
        INSERT dbo.encounter_services
            (encounter_id,service_id,service_code_snapshot,service_name_snapshot,
             service_type_snapshot,result_schema_snapshot_json,result_schema_snapshot_captured,
             quantity,unit_price_snapshot,status,ordered_by_user_id)
        SELECT @encounter_id,s.service_id,s.service_code,s.service_name,s.service_type,
               s.result_schema_json,1,1,@unit_price,'ORDERED',@actor_user_id
        FROM dbo.services s WHERE s.service_id=@service_id AND s.is_active=1;
        IF @@ROWCOUNT=0 THROW 53218,N'Dịch vụ không tồn tại hoặc đã ngừng.',1;

        EXEC dbo.sp_allocate_queue_ticket_internal
            @actor_user_id,@encounter_id,'GENERAL',@priority_level,
            @queue_ticket_id OUTPUT,@display_number OUTPUT,@arrival_id;

        UPDATE dbo.idempotency_requests
           SET status='COMPLETED',resource_type='ENCOUNTER',resource_id=@encounter_id,
               response_json=CONCAT(N'{"encounter_id":',@encounter_id,N'}'),completed_at_utc=SYSUTCDATETIME()
         WHERE actor_user_id=@actor_user_id AND operation_code='CREATE_WALK_IN'
           AND idempotency_key=@idempotency_key;

        DECLARE @encounter_public_id uniqueidentifier=(SELECT public_id FROM dbo.encounters WHERE encounter_id=@encounter_id);
        DECLARE @queue_ticket_public_id uniqueidentifier=(SELECT public_id FROM dbo.queue_tickets WHERE queue_ticket_id=@queue_ticket_id);
        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        VALUES('ENCOUNTER',CONVERT(varchar(36),@encounter_public_id),'WALK_IN_ENCOUNTER_CREATED',
            CONCAT(N'{"encounterPublicId":"',CONVERT(varchar(36),@encounter_public_id),
                   N'","queueTicketPublicId":"',CONVERT(varchar(36),@queue_ticket_public_id),N'"}'));
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@encounter_public_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"source":"WALK_IN","queueTicketPublicId":"',
            CONVERT(varchar(36),@queue_ticket_public_id),N'","queue":"',@display_number,N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'WALK_IN_ENCOUNTER_CREATED',
             'ENCOUNTER',@entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_register_arrival
    @actor_user_id bigint,
    @arrival_public_id uniqueidentifier,
    @patient_public_id uniqueidentifier,
    @doctor_public_id uniqueidentifier=NULL,
    @room_public_id uniqueidentifier=NULL,
    @service_public_id uniqueidentifier=NULL,
    @chief_complaint nvarchar(1000)=NULL,
    @priority_level tinyint=0,
    @payment_method varchar(20)='CASH',
    @external_transaction_id nvarchar(150)=NULL,
    @idempotency_key uniqueidentifier,
    @encounter_public_id uniqueidentifier OUTPUT,
    @queue_ticket_public_id uniqueidentifier OUTPUT,
    @payment_public_id uniqueidentifier OUTPUT,
    @display_number varchar(20) OUTPUT,
    @payment_amount decimal(19,2) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @priority_level NOT BETWEEN 0 AND 9 OR @payment_method NOT IN ('CASH','CARD','BANK_TRANSFER','EWALLET','OTHER')
        THROW 53810,N'Mức ưu tiên hoặc phương thức thu tiền không hợp lệ.',1;
    IF @payment_method<>'CASH' AND NULLIF(LTRIM(RTRIM(@external_transaction_id)),N'') IS NULL
        THROW 53810,N'Thu không dùng tiền mặt cần mã giao dịch.',1;
    DECLARE @arrival_id bigint,@branch_id bigint,@appointment_id bigint,@arrival_patient_id bigint,
            @patient_id bigint=(SELECT patient_id FROM dbo.patients WHERE public_id=@patient_public_id),
            @doctor_id bigint=(SELECT doctor_id FROM dbo.doctors WHERE public_id=@doctor_public_id),
            @room_id bigint=(SELECT room_id FROM dbo.rooms WHERE public_id=@room_public_id),
            @service_id bigint=(SELECT service_id FROM dbo.services WHERE public_id=@service_public_id),
            @encounter_id bigint,@ticket_id bigint,@payment_id bigint,@status varchar(20),
            @identity_last4 varchar(4),@patient_last4 varchar(4),@old_key uniqueidentifier,@old_hash binary(32);
    SELECT @arrival_id=ra.arrival_id,@branch_id=qs.branch_id
    FROM dbo.reception_arrivals ra JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
    WHERE ra.public_id=@arrival_public_id;
    IF @arrival_id IS NULL OR @patient_id IS NULL THROW 53810,N'Số tiếp đón hoặc hồ sơ bệnh nhân không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CREATE',@branch_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    DECLARE @request_hash binary(32)=HASHBYTES('SHA2_256',CONCAT(@arrival_public_id,'|',@patient_public_id,'|',
        COALESCE(CONVERT(varchar(36),@doctor_public_id),''),'|',COALESCE(CONVERT(varchar(36),@room_public_id),''),'|',
        COALESCE(CONVERT(varchar(36),@service_public_id),''),'|',COALESCE(@chief_complaint,N''),'|',@priority_level,'|',
        @payment_method,'|',COALESCE(@external_transaction_id,N'')));
    BEGIN TRY
      BEGIN TRANSACTION;
      SELECT @status=status,@appointment_id=appointment_id,@arrival_patient_id=patient_id,
             @identity_last4=identity_last4,@old_key=registration_key,@old_hash=registration_hash,
             @encounter_id=encounter_id,@display_number=display_number
      FROM dbo.reception_arrivals WITH (UPDLOCK,HOLDLOCK) WHERE arrival_id=@arrival_id;
      IF @status='REGISTERED'
      BEGIN
          IF @old_key<>@idempotency_key OR @old_hash<>@request_hash
              THROW 53814,N'Số này đã đăng ký với dữ liệu khác.',1;
          SELECT @encounter_public_id=public_id FROM dbo.encounters WHERE encounter_id=@encounter_id;
          SELECT @queue_ticket_public_id=public_id FROM dbo.queue_tickets WHERE encounter_id=@encounter_id;
          SELECT @payment_id=payment_id FROM dbo.registration_prepayments WHERE arrival_id=@arrival_id;
          SELECT @payment_public_id=public_id,@payment_amount=amount FROM dbo.payments WHERE payment_id=@payment_id;
          IF @payment_id IS NULL SET @payment_amount=0;
          COMMIT TRANSACTION; RETURN;
      END;
      IF @status<>'CALLED' THROW 53812,N'Chỉ đăng ký số đã được gọi đến quầy.',1;
      SELECT @patient_last4=RIGHT(national_id_normalized,4)
      FROM dbo.patients WITH (UPDLOCK,HOLDLOCK)
      WHERE patient_id=@patient_id AND status='ACTIVE';
      IF @@ROWCOUNT=0 THROW 53810,N'Hồ sơ bệnh nhân không còn hoạt động.',1;
      IF @identity_last4 IS NOT NULL AND @patient_last4 IS NOT NULL AND @identity_last4<>@patient_last4
          THROW 53813,N'Giấy tờ không khớp hồ sơ bệnh nhân.',1;
      IF @appointment_id IS NOT NULL
      BEGIN
          IF @arrival_patient_id<>@patient_id THROW 53813,N'Bệnh nhân không khớp lịch online.',1;
          EXEC dbo.sp_check_in_appointment @actor_user_id=@actor_user_id,@appointment_id=@appointment_id,
              @priority_level=@priority_level,@idempotency_key=@idempotency_key,
              @encounter_id=@encounter_id OUTPUT,@queue_ticket_id=@ticket_id OUTPUT,
              @display_number=@display_number OUTPUT,@arrival_id=@arrival_id;
      END
      ELSE
      BEGIN
          -- Resolve after replay so auto routing does not change the intent hash.
          DECLARE @routing_lock_result int,@routing_resource nvarchar(255)=CONCAT(N'walk-in-routing:',@branch_id);
          EXEC @routing_lock_result=sys.sp_getapplock @Resource=@routing_resource,
            @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
          IF @routing_lock_result<0 THROW 53816,N'Quầy đang xếp phòng; hãy thử lại.',1;
          DECLARE @routing_date date;
          EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@routing_date OUTPUT;
          IF @doctor_public_id IS NULL AND @room_public_id IS NULL
            SELECT TOP(1) @doctor_id=doctor_id,@room_id=room_id
            FROM dbo.fn_walk_in_room_routes(@branch_id,@routing_date)
            WHERE service_id=@service_id ORDER BY pendingCount,room_code,room_id;
          IF @doctor_id IS NULL OR @room_id IS NULL OR @service_id IS NULL
              THROW 53268,N'Chưa có phòng đang nhận dịch vụ và bác sĩ phụ trách hợp lệ.',1;
          EXEC dbo.sp_create_walk_in_encounter @actor_user_id=@actor_user_id,@branch_id=@branch_id,
              @patient_id=@patient_id,@doctor_id=@doctor_id,@room_id=@room_id,@service_id=@service_id,
              @chief_complaint=@chief_complaint,@priority_level=@priority_level,
              @idempotency_key=@idempotency_key,@encounter_id=@encounter_id OUTPUT,
              @queue_ticket_id=@ticket_id OUTPUT,@display_number=@display_number OUTPUT,@arrival_id=@arrival_id;
      END;
      SELECT TOP(1) @payment_amount=es.line_amount FROM dbo.encounter_services es
      WHERE es.encounter_id=@encounter_id ORDER BY es.encounter_service_id;
      IF @payment_amount IS NULL THROW 53818,N'Không tìm thấy phí khám ban đầu.',1;
      IF @payment_amount>0
      BEGIN
          DECLARE @business_date date,@payment_number varchar(40);
          EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
          EXEC dbo.sp_next_document_number @branch_id,'PAYMENT',@business_date,'TT',@payment_number OUTPUT;
          INSERT dbo.payments(payment_number,branch_id,patient_id,amount,payment_method,status,
              external_transaction_id,idempotency_key,received_by_user_id,notes)
          VALUES(@payment_number,@branch_id,@patient_id,@payment_amount,@payment_method,'SUCCEEDED',
              @external_transaction_id,@idempotency_key,@actor_user_id,N'Thu phí khám tại quầy tiếp đón');
          SET @payment_id=SCOPE_IDENTITY();
          INSERT dbo.registration_prepayments(arrival_id,encounter_id,payment_id)
          VALUES(@arrival_id,@encounter_id,@payment_id);
          SELECT @payment_public_id=public_id FROM dbo.payments WHERE payment_id=@payment_id;
          INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
          VALUES('PAYMENT',CONVERT(varchar(36),@payment_public_id),'REGISTRATION_PAYMENT_RECORDED',
              CONCAT(N'{"paymentPublicId":"',CONVERT(varchar(36),@payment_public_id),
                  N'","encounterPublicId":"',(SELECT CONVERT(varchar(36),public_id)
                      FROM dbo.encounters WHERE encounter_id=@encounter_id),N'"}'));
          DECLARE @payment_entity varchar(100)=CONVERT(varchar(36),@payment_public_id);
          EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'REGISTRATION_PAYMENT_RECORDED',
              'PAYMENT',@payment_entity;
      END;
      UPDATE dbo.reception_arrivals SET patient_id=@patient_id,encounter_id=@encounter_id,
          status='REGISTERED',registered_at_utc=SYSUTCDATETIME(),registration_key=@idempotency_key,
          registration_hash=@request_hash WHERE arrival_id=@arrival_id;
      SELECT @encounter_public_id=public_id FROM dbo.encounters WHERE encounter_id=@encounter_id;
      SELECT @queue_ticket_public_id=public_id FROM dbo.queue_tickets WHERE queue_ticket_id=@ticket_id;
      DECLARE @registered_entity varchar(100)=CONVERT(varchar(36),@arrival_public_id);
      EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'RECEPTION_ARRIVAL_REGISTERED',
          'RECEPTION_ARRIVAL',@registered_entity;
      COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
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

    SELECT CONVERT(varchar(36),svc.public_id) AS publicId,svc.service_code AS code,svc.service_name AS name,svc.service_type AS serviceType,
           (SELECT category_name FROM dbo.service_categories WHERE service_category_id=svc.service_category_id) AS categoryName,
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
      AND (svc.service_type NOT IN ('CONSULTATION','LAB','IMAGING','PROCEDURE','VACCINATION')
           OR r.room_type = CASE WHEN svc.service_type='VACCINATION' THEN 'PROCEDURE' ELSE svc.service_type END)
      AND s.walk_in_encounter_id IS NULL AND s.starts_at_utc>=SYSUTCDATETIME()
      AND s.starts_at_utc<=DATEADD(MINUTE,b.walk_in_max_wait_minutes,SYSUTCDATETIME())
      AND COALESCE(ds.custom_duration_min,svc.default_duration_min)<=DATEDIFF(MINUTE,s.starts_at_utc,s.ends_at_utc)
      AND EXISTS(SELECT 1 FROM dbo.service_branch_prices bp WHERE bp.branch_id=@branch_id
          AND bp.service_id=svc.service_id AND bp.is_available=1 AND bp.effective_from<=@business_date
          AND (bp.effective_to IS NULL OR bp.effective_to>=@business_date))
      AND NOT EXISTS(SELECT 1 FROM dbo.appointments a WHERE a.slot_id=s.slot_id AND a.occupies_slot=1)
    ORDER BY s.starts_at_utc,d.public_id,r.public_id,svc.public_id;
    SELECT servicePublicId,roomPublicId,doctorPublicId,room_name AS roomName,doctorName,pendingCount
    FROM dbo.fn_walk_in_room_routes(@branch_id,@business_date)
    ORDER BY pendingCount,room_code,room_id;

END;
GO
