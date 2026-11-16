SET NOCOUNT ON;
SET XACT_ABORT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET ARITHABORT ON;
SET NUMERIC_ROUNDABORT OFF;
GO

CREATE OR ALTER VIEW dbo.v_available_appointment_slots
AS
SELECT
    s.public_id AS slot_public_id,
    b.public_id AS branch_public_id,
    b.branch_code,
    b.branch_name,
    b.timezone_name,
    d.public_id AS doctor_public_id,
    e.full_name AS doctor_name,
    s.room_id,
    r.public_id AS room_public_id,
    r.room_code,
    r.room_name,
    svc.public_id AS service_public_id,
    svc.service_code,
    svc.service_name,
    CONVERT(varchar(30),bp.price_amount) AS price_amount,
    bp.currency_code,
    s.service_date_local,
    s.start_time_local,
    s.end_time_local,
    s.starts_at_utc,
    s.ends_at_utc,
    s.booking_opens_at_utc,
    s.booking_closes_at_utc
FROM dbo.appointment_slots s
JOIN dbo.branches b ON b.branch_id = s.branch_id AND b.is_active = 1
JOIN dbo.doctors d ON d.doctor_id = s.doctor_id AND d.is_active = 1
JOIN dbo.employees e ON e.employee_id = d.employee_id AND e.is_active = 1 AND e.employment_status='ACTIVE'
JOIN dbo.doctor_branch_assignments dba ON dba.doctor_id=d.doctor_id AND dba.branch_id=s.branch_id
 AND dba.is_active=1 AND dba.effective_from<=s.service_date_local
 AND (dba.effective_to IS NULL OR dba.effective_to>=s.service_date_local)
JOIN dbo.rooms r ON r.room_id = s.room_id AND r.is_active = 1
JOIN dbo.doctor_services ds ON ds.doctor_id=d.doctor_id AND ds.is_active=1
JOIN dbo.services svc ON svc.service_id=ds.service_id AND svc.is_active=1
JOIN dbo.service_branch_prices bp ON bp.branch_id=s.branch_id AND bp.service_id=svc.service_id
 AND bp.is_available=1 AND bp.effective_from<=s.service_date_local
 AND (bp.effective_to IS NULL OR bp.effective_to>=s.service_date_local)
WHERE s.status = 'OPEN'
  AND (svc.service_type NOT IN ('CONSULTATION','LAB','IMAGING','PROCEDURE','VACCINATION')
       OR r.room_type = CASE WHEN svc.service_type='VACCINATION' THEN 'PROCEDURE' ELSE svc.service_type END)
  AND d.accepts_online_booking = 1
  AND s.walk_in_encounter_id IS NULL
  AND COALESCE(ds.custom_duration_min,svc.default_duration_min) <= DATEDIFF(MINUTE,s.starts_at_utc,s.ends_at_utc)
  AND SYSUTCDATETIME() >= s.booking_opens_at_utc
  AND SYSUTCDATETIME() < s.booking_closes_at_utc
  AND NOT EXISTS
      (SELECT 1 FROM dbo.appointments a
       WHERE a.slot_id = s.slot_id AND a.occupies_slot = 1);
GO

CREATE OR ALTER PROCEDURE dbo.sp_book_appointment
    @actor_user_id bigint,
    @patient_id bigint,
    @slot_id bigint,
    @service_id bigint,
    @booking_channel varchar(20),
    @chief_complaint nvarchar(1000) = NULL,
    @patient_note nvarchar(1000) = NULL,
    @idempotency_key uniqueidentifier,
    @appointment_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @booking_channel NOT IN ('ONLINE','PHONE','COUNTER')
        THROW 53107, N'Kênh đặt lịch không hợp lệ.', 1;

    DECLARE @branch_id bigint;
    SELECT @branch_id = branch_id FROM dbo.appointment_slots WHERE slot_id = @slot_id;
    IF @branch_id IS NULL THROW 53108, N'Slot không tồn tại.', 1;

    IF @booking_channel = 'ONLINE'
    BEGIN
        EXEC dbo.sp_assert_permission @actor_user_id, 'APPOINTMENTS_SELF', @branch_id;
        IF NOT EXISTS
        (
            SELECT 1 FROM dbo.user_patient_access
            WHERE user_id = @actor_user_id AND patient_id = @patient_id
              AND status = 'ACTIVE' AND is_booking_allowed = 1 AND revoked_at_utc IS NULL
        )
            THROW 53109, N'Tài khoản không được phép đặt lịch cho bệnh nhân này.', 1;
    END
    ELSE
        EXEC dbo.sp_assert_permission @actor_user_id, 'APPOINTMENTS_MANAGE', @branch_id;

    DECLARE @request_hash binary(32) = HASHBYTES('SHA2_256', CONCAT(
        @patient_id, '|', @slot_id, '|', @service_id, '|', @booking_channel, '|',
        COALESCE(@chief_complaint,N''), '|', COALESCE(@patient_note,N'')));

    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @old_hash binary(32), @old_status varchar(20), @old_resource_id bigint;
        SELECT @old_hash = request_hash, @old_status = status, @old_resource_id = resource_id
        FROM dbo.idempotency_requests WITH (UPDLOCK,HOLDLOCK)
        WHERE actor_user_id = @actor_user_id AND operation_code = 'BOOK_APPOINTMENT'
          AND idempotency_key = @idempotency_key;
        IF @old_hash IS NOT NULL
        BEGIN
            IF @old_hash <> @request_hash
                THROW 53110, N'Idempotency key đã được dùng với payload khác.', 1;
            IF @old_status = 'COMPLETED'
            BEGIN
                SET @appointment_id = @old_resource_id;
                COMMIT TRANSACTION;
                RETURN;
            END;
            THROW 53111, N'Yêu cầu cùng idempotency key đang được xử lý.', 1;
        END;

        INSERT dbo.idempotency_requests
            (actor_user_id, operation_code, idempotency_key, request_hash, status, expires_at_utc)
        VALUES
            (@actor_user_id, 'BOOK_APPOINTMENT', @idempotency_key, @request_hash,
             'PROCESSING', DATEADD(DAY, 1, SYSUTCDATETIME()));

        DECLARE
            @doctor_id bigint, @room_id bigint, @slot_status varchar(20),
            @starts_utc datetime2(3), @ends_utc datetime2(3),
            @booking_opens datetime2(3), @booking_closes datetime2(3),
            @service_date date, @hold_minutes smallint;

        SELECT
            @doctor_id = s.doctor_id, @branch_id = s.branch_id, @room_id = s.room_id,
            @slot_status = s.status, @starts_utc = s.starts_at_utc, @ends_utc = s.ends_at_utc,
            @booking_opens = s.booking_opens_at_utc, @booking_closes = s.booking_closes_at_utc,
            @service_date = s.service_date_local, @hold_minutes = b.online_hold_minutes
        FROM dbo.appointment_slots s WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.branches b ON b.branch_id = s.branch_id
        WHERE s.slot_id = @slot_id;

        DECLARE @expired_on_slot TABLE(public_id uniqueidentifier NOT NULL);
        UPDATE dbo.appointments
           SET status = 'EXPIRED', occupies_slot = 0, hold_expires_at_utc = NULL,
               updated_at_utc = SYSUTCDATETIME()
        OUTPUT inserted.public_id INTO @expired_on_slot(public_id)
         WHERE slot_id = @slot_id AND status = 'PENDING'
           AND hold_expires_at_utc <= SYSUTCDATETIME();

        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        SELECT 'APPOINTMENT',CONVERT(varchar(36),public_id),'APPOINTMENT_EXPIRED',
               CONCAT(N'{"appointmentPublicId":"',CONVERT(varchar(36),public_id),N'"}')
        FROM @expired_on_slot;

        IF @slot_status IN ('BLOCKED','CANCELLED')
           OR EXISTS (SELECT 1 FROM dbo.appointment_slots WHERE slot_id=@slot_id AND walk_in_encounter_id IS NOT NULL)
           OR EXISTS (SELECT 1 FROM dbo.appointments WITH (UPDLOCK,HOLDLOCK)
                      WHERE slot_id = @slot_id AND occupies_slot = 1)
            THROW 53112, N'Slot đã được giữ/đặt hoặc không còn khả dụng.', 1;
        IF SYSUTCDATETIME() < @booking_opens OR SYSUTCDATETIME() >= @booking_closes
            THROW 53113, N'Ngoài cửa sổ cho phép đặt lịch.', 1;
        DECLARE @hold_expires_utc datetime2(3)=DATEADD(MINUTE,@hold_minutes,SYSUTCDATETIME());
        IF @hold_expires_utc>@booking_closes SET @hold_expires_utc=@booking_closes;
        IF NOT EXISTS (SELECT 1 FROM dbo.patients WITH (UPDLOCK,HOLDLOCK)
                       WHERE patient_id = @patient_id AND status = 'ACTIVE')
            THROW 53114, N'Bệnh nhân không tồn tại hoặc không hoạt động.', 1;
        IF @booking_channel = 'ONLINE'
           AND NOT EXISTS (SELECT 1 FROM dbo.doctors WHERE doctor_id = @doctor_id
                           AND is_active = 1 AND accepts_online_booking = 1)
            THROW 53115, N'Bác sĩ không nhận đặt lịch online.', 1;
        IF NOT EXISTS (SELECT 1 FROM dbo.services WHERE service_id = @service_id AND is_active = 1)
           OR NOT EXISTS (SELECT 1 FROM dbo.doctor_services
                          WHERE doctor_id = @doctor_id AND service_id = @service_id AND is_active = 1)
           OR NOT EXISTS (SELECT 1 FROM dbo.doctor_branch_assignments
                          WHERE doctor_id=@doctor_id AND branch_id=@branch_id AND is_active=1
                            AND effective_from<=@service_date
                            AND (effective_to IS NULL OR effective_to>=@service_date))
           OR NOT EXISTS (SELECT 1 FROM dbo.service_branch_prices
                          WHERE branch_id=@branch_id AND service_id=@service_id AND is_available=1
                            AND effective_from<=@service_date
                            AND (effective_to IS NULL OR effective_to>=@service_date))
           OR NOT EXISTS (SELECT 1 FROM dbo.rooms WHERE room_id=@room_id AND branch_id=@branch_id AND is_active=1)
           OR EXISTS (SELECT 1 FROM dbo.services svc CROSS JOIN dbo.rooms r
                      WHERE svc.service_id=@service_id AND r.room_id=@room_id
                        AND svc.service_type IN ('CONSULTATION','LAB','IMAGING','PROCEDURE','VACCINATION')
                        AND r.room_type <> CASE WHEN svc.service_type='VACCINATION' THEN 'PROCEDURE' ELSE svc.service_type END)
           OR NOT EXISTS (SELECT 1 FROM dbo.branches WHERE branch_id=@branch_id AND is_active=1)
            THROW 53116, N'Dịch vụ không hợp lệ hoặc bác sĩ không thực hiện dịch vụ.', 1;
        IF NOT EXISTS
        (
            SELECT 1 FROM dbo.doctor_services ds JOIN dbo.services svc ON svc.service_id=ds.service_id
            WHERE ds.doctor_id=@doctor_id AND ds.service_id=@service_id
              AND COALESCE(ds.custom_duration_min,svc.default_duration_min)<=DATEDIFF(MINUTE,@starts_utc,@ends_utc)
        ) THROW 53116,N'Thời lượng dịch vụ dài hơn slot; vui lòng chọn giờ khác.',1;
        IF EXISTS
        (
            SELECT 1 FROM dbo.appointments WITH (UPDLOCK,HOLDLOCK)
            WHERE patient_id = @patient_id AND occupies_slot = 1
              AND scheduled_start_utc < @ends_utc AND scheduled_end_utc > @starts_utc
        )
            THROW 53117, N'Bệnh nhân đã có lịch chồng thời gian.', 1;

        DECLARE @appointment_code varchar(40);
        EXEC dbo.sp_next_document_number
            @branch_id, 'APPOINTMENT', @service_date, 'LH', @appointment_code OUTPUT;

        IF @booking_channel = 'ONLINE'
        BEGIN
            INSERT dbo.appointments
                (appointment_code, branch_id, slot_id, patient_id, doctor_id, service_id,
                 booking_channel, status, scheduled_start_utc, scheduled_end_utc,
                 hold_expires_at_utc, chief_complaint, patient_note, booked_by_user_id, occupies_slot)
            VALUES
                (@appointment_code, @branch_id, @slot_id, @patient_id, @doctor_id, @service_id,
                 @booking_channel, 'PENDING', @starts_utc, @ends_utc,
                 @hold_expires_utc, @chief_complaint,
                 @patient_note, @actor_user_id, 1);
        END
        ELSE
        BEGIN
            INSERT dbo.appointments
                (appointment_code, branch_id, slot_id, patient_id, doctor_id, service_id,
                 booking_channel, status, scheduled_start_utc, scheduled_end_utc,
                 hold_expires_at_utc, chief_complaint, patient_note, booked_by_user_id,
                 confirmed_by_user_id, confirmed_at_utc, occupies_slot)
            VALUES
                (@appointment_code, @branch_id, @slot_id, @patient_id, @doctor_id, @service_id,
                 @booking_channel, 'CONFIRMED', @starts_utc, @ends_utc,
                 NULL, @chief_complaint, @patient_note, @actor_user_id,
                 @actor_user_id, SYSUTCDATETIME(), 1);
        END;
        SET @appointment_id = SCOPE_IDENTITY();
        DECLARE @appointment_public_id uniqueidentifier;
        SELECT @appointment_public_id=public_id FROM dbo.appointments WHERE appointment_id=@appointment_id;

        UPDATE dbo.idempotency_requests
           SET status = 'COMPLETED', resource_type = 'APPOINTMENT',
               resource_id = @appointment_id,
               response_json = CONCAT(N'{"appointment_id":', @appointment_id, N'}'),
               completed_at_utc = SYSUTCDATETIME()
         WHERE actor_user_id = @actor_user_id AND operation_code = 'BOOK_APPOINTMENT'
           AND idempotency_key = @idempotency_key;

        INSERT dbo.outbox_events (aggregate_type, aggregate_id, event_type, payload_json)
        VALUES ('APPOINTMENT', CONVERT(varchar(36), @appointment_public_id),
                'APPOINTMENT_CREATED', CONCAT(N'{"appointmentPublicId":"',CONVERT(varchar(36),@appointment_public_id),N'"}'));

        DECLARE @booking_entity_id varchar(100) = CONVERT(varchar(36), @appointment_public_id);
        DECLARE @booking_json nvarchar(max) = CONCAT(N'{"channel":"', @booking_channel,
                                                      N'","slot_id":', @slot_id, N'}');
        EXEC dbo.sp_write_audit @actor_user_id, @branch_id, 'APPOINTMENT_BOOKED',
             'APPOINTMENT', @booking_entity_id, NULL, @booking_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_reschedule_appointment
    @actor_user_id bigint,
    @appointment_id bigint,
    @new_slot_id bigint,
    @new_service_id bigint = NULL,
    @reason nvarchar(500),
    @idempotency_key uniqueidentifier = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF NULLIF(LTRIM(RTRIM(@reason)), N'') IS NULL
        THROW 53124, N'Bắt buộc nhập lý do đổi lịch.', 1;
    IF @idempotency_key IS NULL THROW 53730,N'Bắt buộc có Idempotency-Key khi đổi lịch.',1;
    EXEC dbo.sp_assert_appointment_access @actor_user_id, @appointment_id, 1;
    DECLARE @request_hash binary(32)=HASHBYTES('SHA2_256',CONCAT(
        @appointment_id,'|',@new_slot_id,'|',COALESCE(CONVERT(varchar(30),@new_service_id),''),'|',@reason));

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @old_hash binary(32),@old_idempotency_status varchar(20),@old_resource_id bigint;
        SELECT @old_hash=request_hash,@old_idempotency_status=status,@old_resource_id=resource_id
        FROM dbo.idempotency_requests WITH (UPDLOCK,HOLDLOCK)
        WHERE actor_user_id=@actor_user_id AND operation_code='RESCHEDULE_APPOINTMENT'
          AND idempotency_key=@idempotency_key;
        IF @old_hash IS NOT NULL
        BEGIN
            IF @old_hash<>@request_hash THROW 53731,N'Idempotency key đã dùng với nội dung đổi lịch khác.',1;
            IF @old_idempotency_status='COMPLETED' BEGIN COMMIT TRANSACTION; RETURN; END;
            THROW 53732,N'Yêu cầu đổi lịch đang được xử lý.',1;
        END;
        INSERT dbo.idempotency_requests
            (actor_user_id,operation_code,idempotency_key,request_hash,status,expires_at_utc)
        VALUES(@actor_user_id,'RESCHEDULE_APPOINTMENT',@idempotency_key,@request_hash,'PROCESSING',DATEADD(DAY,1,SYSUTCDATETIME()));

        DECLARE @old_slot_id bigint, @old_doctor_id bigint, @old_service_id bigint,
                @patient_id bigint, @branch_id bigint, @status varchar(20), @channel varchar(20),
                @old_start datetime2(3),@deadline int,@is_staff bit=0;
        SELECT @old_slot_id = a.slot_id, @old_doctor_id = a.doctor_id, @old_service_id = a.service_id,
               @patient_id = a.patient_id, @branch_id = a.branch_id, @status = a.status,
               @channel = a.booking_channel,@old_start=a.scheduled_start_utc,
               @deadline=b.cancellation_deadline_minutes
        FROM dbo.appointments a WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.branches b ON b.branch_id=a.branch_id
        WHERE a.appointment_id = @appointment_id;
        IF @status NOT IN ('PENDING','CONFIRMED')
            THROW 53125, N'Chỉ được đổi lịch PENDING hoặc CONFIRMED.', 1;
        IF @new_slot_id = @old_slot_id
            THROW 53126, N'Slot mới phải khác slot hiện tại.', 1;
        IF @new_service_id IS NULL SET @new_service_id = @old_service_id;
        IF EXISTS(
            SELECT 1 FROM dbo.user_roles ur
            JOIN dbo.roles r ON r.role_id=ur.role_id AND r.is_active=1
            LEFT JOIN dbo.role_permissions rp ON rp.role_id=r.role_id
            LEFT JOIN dbo.permissions p ON p.permission_id=rp.permission_id
            WHERE ur.user_id=@actor_user_id AND ur.is_active=1
              AND ur.valid_from_utc<=SYSUTCDATETIME()
              AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
              AND (ur.branch_id IS NULL OR ur.branch_id=@branch_id)
              AND (r.role_code='ADMIN' OR p.permission_code='APPOINTMENTS_MANAGE')
        ) SET @is_staff=1;
        IF @is_staff=0 AND SYSUTCDATETIME()>DATEADD(MINUTE,-@deadline,@old_start)
            THROW 53733,N'Đã quá hạn tự đổi lịch; vui lòng liên hệ phòng khám.',1;

        DECLARE @first_slot bigint = IIF(@old_slot_id < @new_slot_id, @old_slot_id, @new_slot_id);
        DECLARE @second_slot bigint = IIF(@old_slot_id < @new_slot_id, @new_slot_id, @old_slot_id);
        DECLARE @lock_result int, @resource nvarchar(255);
        SET @resource = CONCAT(N'appointment-slot:', @first_slot);
        EXEC @lock_result = sys.sp_getapplock @Resource=@resource, @LockMode='Exclusive',
             @LockOwner='Transaction', @LockTimeout=10000;
        IF @lock_result < 0 THROW 53127, N'Không thể khóa slot thứ nhất.', 1;
        SET @resource = CONCAT(N'appointment-slot:', @second_slot);
        EXEC @lock_result = sys.sp_getapplock @Resource=@resource, @LockMode='Exclusive',
             @LockOwner='Transaction', @LockTimeout=10000;
        IF @lock_result < 0 THROW 53128, N'Không thể khóa slot thứ hai.', 1;

        DECLARE @new_doctor_id bigint, @new_branch_id bigint, @new_status varchar(20),
                @new_start datetime2(3), @new_end datetime2(3),
                @opens datetime2(3), @closes datetime2(3), @hold_minutes smallint;
        SELECT @new_doctor_id = s.doctor_id, @new_branch_id = s.branch_id,
               @new_status = s.status, @new_start = s.starts_at_utc, @new_end = s.ends_at_utc,
               @opens = s.booking_opens_at_utc, @closes = s.booking_closes_at_utc,
               @hold_minutes = b.online_hold_minutes
        FROM dbo.appointment_slots s WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.branches b ON b.branch_id = s.branch_id
        WHERE s.slot_id = @new_slot_id;
        IF @new_doctor_id IS NULL OR @new_branch_id <> @branch_id
            THROW 53129, N'Slot mới không tồn tại hoặc không cùng chi nhánh.', 1;
        IF @new_status <> 'OPEN'
           OR EXISTS (SELECT 1 FROM dbo.appointment_slots WHERE slot_id=@new_slot_id AND walk_in_encounter_id IS NOT NULL)
           OR EXISTS (SELECT 1 FROM dbo.appointments WITH (UPDLOCK,HOLDLOCK)
                      WHERE slot_id = @new_slot_id AND occupies_slot = 1)
            THROW 53130, N'Slot mới không còn khả dụng.', 1;
        IF SYSUTCDATETIME() < @opens OR SYSUTCDATETIME() >= @closes
            THROW 53131, N'Slot mới ngoài cửa sổ đặt lịch.', 1;
        DECLARE @new_hold_expires_utc datetime2(3)=DATEADD(MINUTE,@hold_minutes,SYSUTCDATETIME());
        IF @new_hold_expires_utc>@closes SET @new_hold_expires_utc=@closes;
        IF NOT EXISTS (SELECT 1 FROM dbo.services WHERE service_id=@new_service_id AND is_active=1)
           OR NOT EXISTS (SELECT 1 FROM dbo.doctor_services
                          WHERE doctor_id = @new_doctor_id AND service_id = @new_service_id AND is_active = 1)
           OR NOT EXISTS (SELECT 1 FROM dbo.doctor_branch_assignments
                          WHERE doctor_id=@new_doctor_id AND branch_id=@branch_id AND is_active=1
                            AND effective_from<=(SELECT service_date_local FROM dbo.appointment_slots WHERE slot_id=@new_slot_id)
                            AND (effective_to IS NULL OR effective_to>=(SELECT service_date_local FROM dbo.appointment_slots WHERE slot_id=@new_slot_id)))
           OR NOT EXISTS (SELECT 1 FROM dbo.service_branch_prices bp
                          JOIN dbo.appointment_slots sl ON sl.slot_id=@new_slot_id
                          WHERE bp.branch_id=@branch_id AND bp.service_id=@new_service_id AND bp.is_available=1
                            AND bp.effective_from<=sl.service_date_local
                            AND (bp.effective_to IS NULL OR bp.effective_to>=sl.service_date_local))
           OR NOT EXISTS (SELECT 1 FROM dbo.appointment_slots sl JOIN dbo.rooms r ON r.room_id=sl.room_id
                          WHERE sl.slot_id=@new_slot_id AND r.branch_id=@branch_id AND r.is_active=1)
           OR EXISTS (SELECT 1 FROM dbo.appointment_slots sl JOIN dbo.rooms r ON r.room_id=sl.room_id
                      CROSS JOIN dbo.services svc
                      WHERE sl.slot_id=@new_slot_id AND svc.service_id=@new_service_id
                        AND svc.service_type IN ('CONSULTATION','LAB','IMAGING','PROCEDURE','VACCINATION')
                        AND r.room_type <> CASE WHEN svc.service_type='VACCINATION' THEN 'PROCEDURE' ELSE svc.service_type END)
           OR NOT EXISTS (SELECT 1 FROM dbo.branches WHERE branch_id=@branch_id AND is_active=1)
            THROW 53132, N'Bác sĩ mới không thực hiện dịch vụ đã chọn.', 1;
        IF NOT EXISTS
        (
            SELECT 1 FROM dbo.doctor_services ds JOIN dbo.services svc ON svc.service_id=ds.service_id
            WHERE ds.doctor_id=@new_doctor_id AND ds.service_id=@new_service_id
              AND COALESCE(ds.custom_duration_min,svc.default_duration_min)<=DATEDIFF(MINUTE,@new_start,@new_end)
        ) THROW 53132,N'Thời lượng dịch vụ dài hơn slot mới; vui lòng chọn giờ khác.',1;
        IF @is_staff=0 AND NOT EXISTS(
            SELECT 1 FROM dbo.doctors d
            JOIN dbo.service_branch_prices bp ON bp.service_id=@new_service_id AND bp.branch_id=@branch_id
            JOIN dbo.appointment_slots sl ON sl.slot_id=@new_slot_id
            WHERE d.doctor_id=@new_doctor_id AND d.is_active=1 AND d.accepts_online_booking=1
              AND bp.is_available=1 AND bp.effective_from<=sl.service_date_local
              AND (bp.effective_to IS NULL OR bp.effective_to>=sl.service_date_local)
        ) THROW 53734,N'Slot hoặc dịch vụ mới không cho phép đặt online.',1;
        IF EXISTS
        (
            SELECT 1 FROM dbo.appointments WITH (UPDLOCK,HOLDLOCK)
            WHERE appointment_id <> @appointment_id AND patient_id = @patient_id
              AND occupies_slot = 1 AND scheduled_start_utc < @new_end
              AND scheduled_end_utc > @new_start
        )
            THROW 53133, N'Bệnh nhân có lịch khác chồng với slot mới.', 1;

        UPDATE dbo.appointments
           SET slot_id = @new_slot_id, doctor_id = @new_doctor_id,
               service_id = @new_service_id, scheduled_start_utc = @new_start,
               scheduled_end_utc = @new_end,
               hold_expires_at_utc = CASE WHEN @status = 'PENDING'
                                          THEN @new_hold_expires_utc END,
               updated_at_utc = SYSUTCDATETIME()
         WHERE appointment_id = @appointment_id;

        UPDATE dbo.idempotency_requests SET status='COMPLETED',resource_type='APPOINTMENT',
            resource_id=@appointment_id,response_json=CONCAT(N'{"appointment_id":',@appointment_id,N'}'),
            completed_at_utc=SYSUTCDATETIME()
        WHERE actor_user_id=@actor_user_id AND operation_code='RESCHEDULE_APPOINTMENT'
          AND idempotency_key=@idempotency_key;

        INSERT dbo.appointment_reschedule_history
            (appointment_id, old_slot_id, new_slot_id, old_doctor_id, new_doctor_id,
             old_service_id, new_service_id, reason, changed_by_user_id, request_id)
        VALUES
            (@appointment_id, @old_slot_id, @new_slot_id, @old_doctor_id, @new_doctor_id,
             @old_service_id, @new_service_id, @reason, @actor_user_id,
             TRY_CONVERT(uniqueidentifier, SESSION_CONTEXT(N'request_id')));

        DECLARE @reschedule_public_id uniqueidentifier=(SELECT public_id FROM dbo.appointments WHERE appointment_id=@appointment_id);
        DECLARE @old_slot_public_id uniqueidentifier=(SELECT public_id FROM dbo.appointment_slots WHERE slot_id=@old_slot_id);
        DECLARE @new_slot_public_id uniqueidentifier=(SELECT public_id FROM dbo.appointment_slots WHERE slot_id=@new_slot_id);
        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        VALUES('APPOINTMENT',CONVERT(varchar(36),@reschedule_public_id),'APPOINTMENT_RESCHEDULED',
               CONCAT(N'{"appointmentPublicId":"',CONVERT(varchar(36),@reschedule_public_id),
                      N'","oldSlotPublicId":"',CONVERT(varchar(36),@old_slot_public_id),
                      N'","newSlotPublicId":"',CONVERT(varchar(36),@new_slot_public_id),N'"}'));
        DECLARE @reschedule_entity varchar(100) = CONVERT(varchar(36), @reschedule_public_id);
        DECLARE @reschedule_json nvarchar(max) = CONCAT(N'{"oldSlotPublicId":"',CONVERT(varchar(36),@old_slot_public_id),
            N'","newSlotPublicId":"',CONVERT(varchar(36),@new_slot_public_id), N'","reason":"', STRING_ESCAPE(@reason,'json'), N'"}');
        EXEC dbo.sp_write_audit @actor_user_id, @branch_id, 'APPOINTMENT_RESCHEDULED',
             'APPOINTMENT', @reschedule_entity, NULL, @reschedule_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_admin_available_slots
    @actor_user_id bigint,@branch_public_id uniqueidentifier,@service_public_id uniqueidentifier,
    @service_date_local date
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id),
            @service_id bigint=(SELECT service_id FROM dbo.services WHERE public_id=@service_public_id);
    IF @branch_id IS NULL OR @service_id IS NULL THROW 53740,N'Chi nhánh hoặc dịch vụ không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'APPOINTMENTS_MANAGE',@branch_id;
    SELECT s.public_id AS slot_public_id,b.public_id AS branch_public_id,b.branch_code,b.branch_name,b.timezone_name,
           d.public_id AS doctor_public_id,e.full_name AS doctor_name,r.public_id AS room_public_id,
           r.room_code,r.room_name,svc.public_id AS service_public_id,svc.service_code,svc.service_name,
           CONVERT(varchar(30),bp.price_amount) AS price_amount,bp.currency_code,s.service_date_local,
           s.start_time_local,s.end_time_local,s.starts_at_utc,s.ends_at_utc
    FROM dbo.appointment_slots s
    JOIN dbo.branches b ON b.branch_id=s.branch_id AND b.is_active=1
    JOIN dbo.doctors d ON d.doctor_id=s.doctor_id AND d.is_active=1
    JOIN dbo.employees e ON e.employee_id=d.employee_id AND e.is_active=1 AND e.employment_status='ACTIVE'
    JOIN dbo.doctor_branch_assignments dba ON dba.doctor_id=d.doctor_id AND dba.branch_id=s.branch_id
      AND dba.is_active=1 AND dba.effective_from<=s.service_date_local
      AND (dba.effective_to IS NULL OR dba.effective_to>=s.service_date_local)
    JOIN dbo.rooms r ON r.room_id=s.room_id AND r.is_active=1
    JOIN dbo.doctor_services ds ON ds.doctor_id=d.doctor_id AND ds.service_id=@service_id AND ds.is_active=1
    JOIN dbo.services svc ON svc.service_id=ds.service_id AND svc.is_active=1
    JOIN dbo.service_branch_prices bp ON bp.branch_id=s.branch_id AND bp.service_id=svc.service_id
      AND bp.is_available=1 AND bp.effective_from<=s.service_date_local
      AND (bp.effective_to IS NULL OR bp.effective_to>=s.service_date_local)
    WHERE s.branch_id=@branch_id AND s.service_date_local=@service_date_local AND s.status='OPEN'
      AND (svc.service_type NOT IN ('CONSULTATION','LAB','IMAGING','PROCEDURE','VACCINATION')
           OR r.room_type = CASE WHEN svc.service_type='VACCINATION' THEN 'PROCEDURE' ELSE svc.service_type END)
      AND s.starts_at_utc>SYSUTCDATETIME()
      AND s.walk_in_encounter_id IS NULL
      AND COALESCE(ds.custom_duration_min,svc.default_duration_min)<=DATEDIFF(MINUTE,s.starts_at_utc,s.ends_at_utc)
      AND NOT EXISTS (SELECT 1 FROM dbo.appointments a WHERE a.slot_id=s.slot_id AND a.occupies_slot=1)
    ORDER BY s.start_time_local,e.full_name;
END;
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
        DECLARE @slot_id bigint,@slot_start_utc datetime2(3),
                @max_wait_minutes smallint=(SELECT walk_in_max_wait_minutes FROM dbo.branches WHERE branch_id=@branch_id);
        SELECT TOP (1) @slot_id=s.slot_id,@slot_start_utc=s.starts_at_utc
        FROM dbo.appointment_slots s WITH (UPDLOCK,READPAST,ROWLOCK)
        JOIN dbo.doctor_services ds ON ds.doctor_id=s.doctor_id AND ds.service_id=@service_id AND ds.is_active=1
        JOIN dbo.services svc ON svc.service_id=ds.service_id AND svc.is_active=1
        JOIN dbo.rooms r ON r.room_id=s.room_id AND r.is_active=1
        WHERE s.branch_id=@branch_id AND s.doctor_id=@doctor_id AND s.room_id=@room_id
          AND (svc.service_type NOT IN ('CONSULTATION','LAB','IMAGING','PROCEDURE','VACCINATION')
               OR r.room_type = CASE WHEN svc.service_type='VACCINATION' THEN 'PROCEDURE' ELSE svc.service_type END)
          AND s.service_date_local=@business_date AND s.status='OPEN'
          AND s.walk_in_encounter_id IS NULL
          AND s.starts_at_utc>=SYSUTCDATETIME()
          AND s.starts_at_utc<=DATEADD(MINUTE,@max_wait_minutes,SYSUTCDATETIME())
          AND COALESCE(ds.custom_duration_min,svc.default_duration_min)<=DATEDIFF(MINUTE,s.starts_at_utc,s.ends_at_utc)
          AND NOT EXISTS(SELECT 1 FROM dbo.appointments a WHERE a.slot_id=s.slot_id AND a.occupies_slot=1)
        ORDER BY s.starts_at_utc,s.slot_id;
        IF @slot_id IS NULL
            THROW 53268,N'Không còn giờ trống phù hợp trong thời gian chờ cho phép; hãy chọn bác sĩ/phòng khác hoặc đặt lịch.',1;
        IF EXISTS(SELECT 1 FROM dbo.appointments a WHERE a.patient_id=@patient_id AND a.occupies_slot=1
                  AND a.scheduled_start_utc<=(SELECT ends_at_utc FROM dbo.appointment_slots WHERE slot_id=@slot_id)
                  AND a.scheduled_end_utc>@slot_start_utc)
            THROW 53269,N'Bệnh nhân đã có lịch hẹn trong giờ này.',1;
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
        UPDATE dbo.appointment_slots
           SET walk_in_encounter_id=@encounter_id,updated_at_utc=SYSUTCDATETIME()
         WHERE slot_id=@slot_id AND status='OPEN' AND walk_in_encounter_id IS NULL;
        IF @@ROWCOUNT<>1 THROW 53268,N'Giờ tiếp nhận vừa hết chỗ; vui lòng tải lại.',1;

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
END;
GO
