SET NOCOUNT ON;
SET XACT_ABORT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET ARITHABORT ON;
SET NUMERIC_ROUNDABORT OFF;

IF COL_LENGTH(N'dbo.reception_arrivals', N'arrival_channel') IS NULL
BEGIN
    ALTER TABLE dbo.reception_arrivals ADD arrival_channel varchar(10) NULL,
        channel_number int NULL, call_order bigint NULL,
        call_count int NOT NULL CONSTRAINT DF_reception_arrivals_call_count DEFAULT (0);
END;
GO

IF EXISTS (SELECT 1 FROM dbo.reception_arrivals WHERE arrival_channel IS NULL)
BEGIN
    ;WITH ranked AS (
        SELECT arrival_id,CASE WHEN appointment_id IS NULL THEN 'DIRECT' ELSE 'ONLINE' END AS channel,
            ROW_NUMBER() OVER (PARTITION BY queue_session_id,
                CASE WHEN appointment_id IS NULL THEN 'DIRECT' ELSE 'ONLINE' END ORDER BY queue_number) AS channel_no
        FROM dbo.reception_arrivals
    )
    UPDATE ra SET arrival_channel=ranked.channel,channel_number=ranked.channel_no,
        call_order=ra.queue_number
    FROM dbo.reception_arrivals ra JOIN ranked ON ranked.arrival_id=ra.arrival_id;
END;
GO

ALTER TABLE dbo.reception_arrivals ALTER COLUMN arrival_channel varchar(10) NOT NULL;
ALTER TABLE dbo.reception_arrivals ALTER COLUMN channel_number int NOT NULL;
ALTER TABLE dbo.reception_arrivals ALTER COLUMN call_order bigint NOT NULL;
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints
    WHERE parent_object_id=OBJECT_ID(N'dbo.reception_arrivals') AND name=N'CK_reception_arrivals_channel')
    ALTER TABLE dbo.reception_arrivals ADD CONSTRAINT CK_reception_arrivals_channel
        CHECK (arrival_channel IN ('DIRECT','ONLINE'));
IF NOT EXISTS (SELECT 1 FROM sys.key_constraints
    WHERE parent_object_id=OBJECT_ID(N'dbo.reception_arrivals') AND name=N'UQ_reception_arrivals_channel_number')
    ALTER TABLE dbo.reception_arrivals ADD CONSTRAINT UQ_reception_arrivals_channel_number
        UNIQUE (queue_session_id,arrival_channel,channel_number);
IF EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.reception_arrivals')
    AND name=N'IX_reception_arrivals_next')
    DROP INDEX IX_reception_arrivals_next ON dbo.reception_arrivals;
CREATE INDEX IX_reception_arrivals_next ON dbo.reception_arrivals(queue_session_id,arrival_channel,status,call_order);
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_issue_arrival
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier,
    @appointment_public_id uniqueidentifier=NULL,
    @display_name nvarchar(200)=NULL,
    @identity_last4 varchar(4)=NULL,
    @idempotency_key uniqueidentifier,
    @arrival_public_id uniqueidentifier OUTPUT,
    @display_number varchar(20) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),
            @business_date date,@appointment_id bigint,@patient_id bigint,@slot_date date,
            @appointment_status varchar(20),@saved_last4 varchar(4),
            @scheduled_start datetime2(3),@scheduled_end datetime2(3),
            @early_minutes smallint,@late_minutes smallint;
    IF @branch_id IS NULL THROW 53810,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    DECLARE @requested_name nvarchar(200)=NULLIF(LTRIM(RTRIM(@display_name)),N'');
    SET @display_name=@requested_name;
    IF @identity_last4 IS NOT NULL AND (LEN(@identity_last4)<>4 OR @identity_last4 LIKE '%[^0-9]%')
        THROW 53810,N'Bốn số cuối giấy tờ không hợp lệ.',1;
    DECLARE @existing_hash binary(32),@existing_appointment_id bigint;
    SELECT @existing_hash=request_hash,@arrival_public_id=public_id,
           @display_number=display_number,@existing_appointment_id=appointment_id
    FROM dbo.reception_arrivals WHERE idempotency_key=@idempotency_key;
    IF @existing_hash IS NOT NULL
    BEGIN
        IF @appointment_public_id IS NOT NULL
        BEGIN
            SELECT @appointment_id=a.appointment_id
            FROM dbo.appointments a
            WHERE a.public_id=@appointment_public_id AND a.branch_id=@branch_id;
        END;
        DECLARE @retry_hash binary(32)=HASHBYTES('SHA2_256',CONCAT(@branch_public_id,'|',
            COALESCE(CONVERT(varchar(36),@appointment_public_id),N''),'|',@requested_name,'|',COALESCE(@identity_last4,'')));
        IF @existing_hash<>@retry_hash OR
           COALESCE(@existing_appointment_id,-1)<>COALESCE(@appointment_id,-1)
            THROW 53814,N'Khóa phát số đã dùng với dữ liệu khác.',1;
        RETURN;
    END;
    IF @appointment_public_id IS NOT NULL
    BEGIN
        SELECT @appointment_id=a.appointment_id,@patient_id=a.patient_id,@display_name=p.full_name,
               @appointment_status=a.status,@slot_date=s.service_date_local,
               @saved_last4=RIGHT(p.national_id_normalized,4),
               @scheduled_start=a.scheduled_start_utc,@scheduled_end=a.scheduled_end_utc,
               @early_minutes=b.check_in_early_minutes,@late_minutes=b.check_in_late_minutes
        FROM dbo.appointments a JOIN dbo.appointment_slots s ON s.slot_id=a.slot_id
        JOIN dbo.patients p ON p.patient_id=a.patient_id
        JOIN dbo.branches b ON b.branch_id=a.branch_id
        WHERE a.public_id=@appointment_public_id AND a.branch_id=@branch_id;
        IF @appointment_id IS NULL OR @appointment_status<>'CONFIRMED' OR @slot_date<>@business_date
            THROW 53811,N'Lịch hẹn không được tiếp nhận trong ngày này.',1;
        IF SYSUTCDATETIME()<DATEADD(MINUTE,-@early_minutes,@scheduled_start)
            THROW 53209,N'Bệnh nhân đến quá sớm so với cửa sổ check-in.',1;
        IF SYSUTCDATETIME()>DATEADD(MINUTE,@late_minutes,@scheduled_end)
            THROW 53210,N'Đã quá cửa sổ check-in; cần xử lý ngoại lệ tại quầy.',1;
        IF @saved_last4 IS NOT NULL AND @saved_last4<>@identity_last4
            THROW 53813,N'Giấy tờ không khớp hồ sơ trong lịch hẹn.',1;
    END
    ELSE IF LEN(COALESCE(@display_name,N''))<2
        THROW 53810,N'Nhập tên người đến trực tiếp trước khi phát số.',1;
    DECLARE @request_hash binary(32)=HASHBYTES('SHA2_256',CONCAT(@branch_public_id,'|',
        COALESCE(CONVERT(varchar(36),@appointment_public_id),N''),'|',@requested_name,'|',COALESCE(@identity_last4,'')));
    BEGIN TRY
      BEGIN TRANSACTION;
      DECLARE @old_hash binary(32);
      SELECT @old_hash=request_hash,@arrival_public_id=public_id,@display_number=display_number
      FROM dbo.reception_arrivals WITH (UPDLOCK,HOLDLOCK) WHERE idempotency_key=@idempotency_key;
      IF @old_hash IS NOT NULL
      BEGIN
          IF @old_hash<>@request_hash THROW 53814,N'Khóa phát số đã dùng với dữ liệu khác.',1;
          COMMIT TRANSACTION; RETURN;
      END;
      IF @appointment_id IS NOT NULL AND EXISTS
          (SELECT 1 FROM dbo.reception_arrivals WITH (UPDLOCK,HOLDLOCK)
           WHERE appointment_id=@appointment_id AND status<>'CANCELLED')
          THROW 53815,N'Lịch hẹn đã được phát số tại quầy.',1;
      DECLARE @lock_result int,@resource nvarchar(255)=CONCAT(N'queue:',@branch_id,N':',
          CONVERT(char(8),@business_date,112),N':GENERAL');
      EXEC @lock_result=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',
          @LockOwner='Transaction',@LockTimeout=10000;
      IF @lock_result<0 THROW 53816,N'Không thể khóa bộ cấp số.',1;
      DECLARE @session_id bigint,@prefix varchar(10)='A';
      SELECT @session_id=queue_session_id,@prefix=prefix FROM dbo.queue_sessions WITH (UPDLOCK,HOLDLOCK)
      WHERE branch_id=@branch_id AND queue_date_local=@business_date AND queue_type='GENERAL';
      IF @session_id IS NULL
      BEGIN
          INSERT dbo.queue_sessions(branch_id,queue_date_local,queue_type,prefix,last_number,status)
          VALUES(@branch_id,@business_date,'GENERAL','A',0,'OPEN');
          SET @session_id=SCOPE_IDENTITY();
      END;
      IF EXISTS (SELECT 1 FROM dbo.queue_sessions WHERE queue_session_id=@session_id AND status='CLOSED')
          THROW 53817,N'Phiên hàng đợi đã kết ca.',1;
      DECLARE @number_output TABLE(queue_number int);
      UPDATE dbo.queue_sessions WITH (UPDLOCK,HOLDLOCK) SET last_number=last_number+1
          OUTPUT inserted.last_number INTO @number_output(queue_number) WHERE queue_session_id=@session_id;
       DECLARE @number int=(SELECT queue_number FROM @number_output),
               @arrival_channel varchar(10)=CASE WHEN @appointment_id IS NULL THEN 'DIRECT' ELSE 'ONLINE' END,
               @channel_number int,@call_order bigint;
       DECLARE @lane_lock_result int,@lane_resource nvarchar(255)=CONCAT(N'arrival-call:',@branch_id,N':',@business_date,N':',@arrival_channel);
       EXEC @lane_lock_result=sys.sp_getapplock @Resource=@lane_resource,@LockMode='Exclusive',
           @LockOwner='Transaction',@LockTimeout=10000;
       IF @lane_lock_result<0 THROW 53816,N'Không thể khóa hàng chờ quầy.',1;
       SELECT @channel_number=COALESCE(MAX(channel_number),0)+1,
              @call_order=COALESCE(MAX(call_order),0)+1 FROM dbo.reception_arrivals WITH (UPDLOCK,HOLDLOCK)
       WHERE queue_session_id=@session_id AND arrival_channel=@arrival_channel;
       SET @display_number=CONCAT(CASE WHEN @arrival_channel='DIRECT' THEN 'D' ELSE 'H' END,
           RIGHT('0000'+CONVERT(varchar(10),@channel_number),4));
       INSERT dbo.reception_arrivals(queue_session_id,queue_number,arrival_channel,channel_number,call_order,display_number,appointment_id,
          patient_id,display_name,identity_last4,idempotency_key,request_hash,created_by_user_id)
       VALUES(@session_id,@number,@arrival_channel,@channel_number,@call_order,@display_number,@appointment_id,@patient_id,@display_name,
          @identity_last4,@idempotency_key,@request_hash,@actor_user_id);
      SELECT @arrival_public_id=public_id FROM dbo.reception_arrivals WHERE arrival_id=SCOPE_IDENTITY();
      DECLARE @arrival_entity varchar(100)=CONVERT(varchar(36),@arrival_public_id);
      EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'RECEPTION_ARRIVAL_ISSUED',
          'RECEPTION_ARRIVAL',@arrival_entity;
      COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO


CREATE OR ALTER PROCEDURE dbo.sp_clinic_get_arrivals
    @actor_user_id bigint,@branch_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),
            @business_date date;
    IF @branch_id IS NULL THROW 53810,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
     SELECT CONVERT(varchar(36),ra.public_id) AS publicId,ra.display_number AS displayNumber,
            ra.arrival_channel AS arrivalChannel,ra.call_count AS callCount,
           ra.display_name AS displayName,ra.identity_last4 AS identityLast4,ra.status,
           ra.arrived_at_utc AS arrivedAtUtc,ra.called_at_utc AS calledAtUtc,
           ra.registered_at_utc AS registeredAtUtc,
           CONVERT(varchar(36),a.public_id) AS appointmentPublicId,a.appointment_code AS appointmentCode,
           CONVERT(varchar(36),p.public_id) AS patientPublicId,
           CONVERT(varchar(36),e.public_id) AS encounterPublicId,
           a.scheduled_start_utc AS scheduledStartUtc,
           d_emp.full_name AS doctorName,r.room_name AS roomName,
           pay.payment_number AS paymentNumber,CONVERT(varchar(30),pay.amount) AS paymentAmount
    FROM dbo.reception_arrivals ra JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
    LEFT JOIN dbo.appointments a ON a.appointment_id=ra.appointment_id
    LEFT JOIN dbo.patients p ON p.patient_id=ra.patient_id
    LEFT JOIN dbo.encounters e ON e.encounter_id=ra.encounter_id
    LEFT JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    LEFT JOIN dbo.employees d_emp ON d_emp.employee_id=d.employee_id
    LEFT JOIN dbo.rooms r ON r.room_id=e.room_id
    LEFT JOIN dbo.registration_prepayments rp ON rp.arrival_id=ra.arrival_id
    LEFT JOIN dbo.payments pay ON pay.payment_id=rp.payment_id
    WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date AND ra.status<>'CANCELLED'
     ORDER BY ra.arrival_channel,CASE ra.status WHEN 'WAITING' THEN 0 WHEN 'CALLED' THEN 1 ELSE 2 END,
              ra.call_order,ra.queue_number;
END;
GO


CREATE OR ALTER PROCEDURE dbo.sp_clinic_call_next_arrival
    @actor_user_id bigint,@branch_public_id uniqueidentifier,@arrival_channel varchar(10)='DIRECT',
    @arrival_public_id uniqueidentifier OUTPUT,@display_number varchar(20) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),
            @business_date date;
    IF @branch_id IS NULL THROW 53810,N'Chi nhánh không tồn tại.',1;
    IF @arrival_channel NOT IN ('DIRECT','ONLINE') THROW 53810,N'Quầy tiếp nhận không hợp lệ.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    SET @arrival_public_id=NULL; SET @display_number=NULL;
    BEGIN TRY
      BEGIN TRANSACTION;
       DECLARE @lock_result int,@call_resource nvarchar(255)=CONCAT(N'arrival-call:',@branch_id,N':',@business_date,N':',@arrival_channel);
      EXEC @lock_result=sys.sp_getapplock @Resource=@call_resource,
          @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
      IF @lock_result<0 THROW 53816,N'Không thể khóa hàng chờ quầy.',1;
       IF EXISTS (SELECT 1 FROM dbo.reception_arrivals ra WITH (UPDLOCK,HOLDLOCK)
           JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
           WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date
             AND ra.arrival_channel=@arrival_channel AND ra.status='CALLED')
           THROW 53812,N'Quầy đang có số đã gọi; hãy hoàn tất hoặc chuyển lượt vắng xuống cuối.',1;
      SELECT TOP(1) @arrival_public_id=ra.public_id,@display_number=ra.display_number
      FROM dbo.reception_arrivals ra WITH (UPDLOCK,READPAST,ROWLOCK)
      JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
      WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date
         AND qs.queue_type='GENERAL' AND qs.status='OPEN' AND ra.status='WAITING'
         AND ra.arrival_channel=@arrival_channel
       ORDER BY ra.call_order,ra.queue_number;
      IF @arrival_public_id IS NOT NULL
      BEGIN
           UPDATE dbo.reception_arrivals SET status='CALLED',called_at_utc=SYSUTCDATETIME(),call_count=call_count+1,
              called_by_user_id=@actor_user_id WHERE public_id=@arrival_public_id AND status='WAITING';
          DECLARE @called_entity varchar(100)=CONVERT(varchar(36),@arrival_public_id);
          EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'RECEPTION_ARRIVAL_CALLED',
              'RECEPTION_ARRIVAL',@called_entity;
      END;
      COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO


CREATE OR ALTER PROCEDURE dbo.sp_clinic_recall_arrival
    @actor_user_id bigint,@arrival_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint,@business_date date;
    SELECT @branch_id=qs.branch_id FROM dbo.reception_arrivals ra
    JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
    WHERE ra.public_id=@arrival_public_id;
    IF @branch_id IS NULL THROW 53810,N'Số tiếp đón không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    BEGIN TRY
      BEGIN TRANSACTION;
      UPDATE ra WITH (UPDLOCK) SET called_at_utc=SYSUTCDATETIME(),call_count=call_count+1,
          called_by_user_id=@actor_user_id
      FROM dbo.reception_arrivals ra JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
      WHERE ra.public_id=@arrival_public_id AND ra.status='CALLED' AND qs.queue_date_local=@business_date;
      IF @@ROWCOUNT<>1 THROW 53812,N'Chỉ gọi lại số đang được gọi trong ngày.',1;
      EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'RECEPTION_ARRIVAL_RECALLED',
          'RECEPTION_ARRIVAL',@arrival_public_id;
      COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO


CREATE OR ALTER PROCEDURE dbo.sp_clinic_defer_arrival
    @actor_user_id bigint,@arrival_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint,@session_id bigint,@channel varchar(10),@business_date date;
    SELECT @branch_id=qs.branch_id,@session_id=qs.queue_session_id,@channel=ra.arrival_channel
    FROM dbo.reception_arrivals ra JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
    WHERE ra.public_id=@arrival_public_id;
    IF @branch_id IS NULL THROW 53810,N'Số tiếp đón không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    BEGIN TRY
      BEGIN TRANSACTION;
      DECLARE @lock_result int,@resource nvarchar(255)=CONCAT(N'arrival-call:',@branch_id,N':',@business_date,N':',@channel);
      EXEC @lock_result=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',
          @LockOwner='Transaction',@LockTimeout=10000;
      IF @lock_result<0 THROW 53816,N'Không thể khóa hàng chờ quầy.',1;
      IF NOT EXISTS (SELECT 1 FROM dbo.reception_arrivals ra WITH (UPDLOCK,HOLDLOCK)
          JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
          WHERE ra.public_id=@arrival_public_id AND ra.status='CALLED' AND qs.queue_date_local=@business_date)
          THROW 53812,N'Chỉ chuyển số đang gọi xuống cuối hàng.',1;
      DECLARE @next_order bigint;
      SELECT @next_order=COALESCE(MAX(call_order),0)+1 FROM dbo.reception_arrivals WITH (UPDLOCK,HOLDLOCK)
      WHERE queue_session_id=@session_id AND arrival_channel=@channel;
      UPDATE dbo.reception_arrivals SET status='WAITING',call_order=@next_order
      WHERE public_id=@arrival_public_id AND status='CALLED';
      EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'RECEPTION_ARRIVAL_DEFERRED',
          'RECEPTION_ARRIVAL',@arrival_public_id;
      COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO


CREATE OR ALTER PROCEDURE dbo.sp_clinic_public_queue_board
    @branch_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),
            @business_date date;
    IF @branch_id IS NULL THROW 53750,N'Chi nhánh không tồn tại hoặc đã ngừng hoạt động.',1;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;

    SELECT CONVERT(varchar(36),public_id) AS publicId,branch_name AS name,@business_date AS businessDate
    FROM dbo.branches WHERE branch_id=@branch_id;

    ;WITH board AS
    (
        SELECT qt.display_number AS displayNumber,qt.status,r.room_name AS roomName,
               qt.called_at_utc AS calledAtUtc,CONVERT(varchar(12),'EXAM') AS stage,
               CONVERT(varchar(10),'EXAM') AS lane,CONVERT(bigint,qt.queue_number) AS sortNumber
        FROM dbo.queue_tickets qt
        JOIN dbo.queue_sessions qs ON qs.queue_session_id=qt.queue_session_id
        JOIN dbo.encounters e ON e.encounter_id=qt.encounter_id
        LEFT JOIN dbo.rooms r ON r.room_id=e.room_id AND r.branch_id=@branch_id
        WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date
          AND qs.queue_type='GENERAL' AND qs.status='OPEN'
          AND qt.status IN ('WAITING','CALLED','SERVING')
        UNION ALL
        SELECT ra.display_number,ra.status,
               CONVERT(nvarchar(150),CASE WHEN ra.arrival_channel='ONLINE' THEN N'Quầy online' ELSE N'Quầy trực tiếp' END),
               ra.called_at_utc,CONVERT(varchar(12),'RECEPTION'),ra.arrival_channel,ra.call_order
        FROM dbo.reception_arrivals ra JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
        WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date
          AND qs.queue_type='GENERAL' AND qs.status='OPEN' AND ra.status IN ('WAITING','CALLED')
    ), ranked AS
    (
        SELECT board.*,ROW_NUMBER() OVER (PARTITION BY board.status,board.lane ORDER BY
            CASE WHEN board.status='WAITING' THEN board.sortNumber END ASC,
            board.calledAtUtc DESC,board.sortNumber DESC) AS rowNumber
        FROM board
    )
    SELECT displayNumber,status,roomName,calledAtUtc,stage FROM ranked WHERE rowNumber<=12
    ORDER BY CASE status WHEN 'CALLED' THEN 0 WHEN 'SERVING' THEN 1 ELSE 2 END,
             CASE WHEN status='WAITING' THEN lane END,
             CASE WHEN status='WAITING' THEN sortNumber END ASC,calledAtUtc DESC,sortNumber DESC;
END;
GO
