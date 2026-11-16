SET NOCOUNT ON;
SET XACT_ABORT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET ARITHABORT ON;
SET NUMERIC_ROUNDABORT OFF;

IF EXISTS (SELECT 1 FROM dbo.reception_arrivals WHERE display_number LIKE 'D%' OR display_number LIKE 'H%')
    THROW 55870,N'Đã phát số theo quầy mới; không thể rollback mà đổi số trên phiếu bệnh nhân.',1;
GO

DROP PROCEDURE IF EXISTS dbo.sp_clinic_recall_arrival;
DROP PROCEDURE IF EXISTS dbo.sp_clinic_defer_arrival;
DROP INDEX IF EXISTS IX_reception_arrivals_next ON dbo.reception_arrivals;
ALTER TABLE dbo.reception_arrivals DROP CONSTRAINT UQ_reception_arrivals_channel_number;
ALTER TABLE dbo.reception_arrivals DROP CONSTRAINT CK_reception_arrivals_channel;
ALTER TABLE dbo.reception_arrivals DROP CONSTRAINT DF_reception_arrivals_call_count;
ALTER TABLE dbo.reception_arrivals DROP COLUMN arrival_channel,channel_number,call_order,call_count;
CREATE INDEX IX_reception_arrivals_next ON dbo.reception_arrivals(queue_session_id,status,queue_number);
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
       DECLARE @number int=(SELECT queue_number FROM @number_output);
       SET @display_number=CONCAT(@prefix,RIGHT('0000'+CONVERT(varchar(10),@number),4));
       INSERT dbo.reception_arrivals(queue_session_id,queue_number,display_number,appointment_id,
           patient_id,display_name,identity_last4,idempotency_key,request_hash,created_by_user_id)
       VALUES(@session_id,@number,@display_number,@appointment_id,@patient_id,@display_name,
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
     ORDER BY ra.queue_number;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_call_next_arrival
    @actor_user_id bigint,@branch_public_id uniqueidentifier,
    @arrival_public_id uniqueidentifier OUTPUT,@display_number varchar(20) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),
            @business_date date;
    IF @branch_id IS NULL THROW 53810,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    SET @arrival_public_id=NULL; SET @display_number=NULL;
    BEGIN TRY
      BEGIN TRANSACTION;
       DECLARE @lock_result int,@call_resource nvarchar(255)=CONCAT(N'arrival-call:',@branch_id,N':',@business_date);
      EXEC @lock_result=sys.sp_getapplock @Resource=@call_resource,
          @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
      IF @lock_result<0 THROW 53816,N'Không thể khóa hàng chờ quầy.',1;
      SELECT TOP(1) @arrival_public_id=ra.public_id,@display_number=ra.display_number
      FROM dbo.reception_arrivals ra WITH (UPDLOCK,READPAST,ROWLOCK)
      JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
      WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date
         AND qs.queue_type='GENERAL' AND qs.status='OPEN' AND ra.status='WAITING'
       ORDER BY ra.queue_number;
      IF @arrival_public_id IS NOT NULL
      BEGIN
           UPDATE dbo.reception_arrivals SET status='CALLED',called_at_utc=SYSUTCDATETIME(),
              called_by_user_id=@actor_user_id WHERE public_id=@arrival_public_id AND status='WAITING';
          DECLARE @called_entity varchar(100)=CONVERT(varchar(36),@arrival_public_id);
          EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'RECEPTION_ARRIVAL_CALLED',
              'RECEPTION_ARRIVAL',@called_entity;
      END;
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
               qt.called_at_utc AS calledAtUtc,CONVERT(varchar(12),'EXAM') AS stage,qt.queue_number AS sortNumber
        FROM dbo.queue_tickets qt
        JOIN dbo.queue_sessions qs ON qs.queue_session_id=qt.queue_session_id
        JOIN dbo.encounters e ON e.encounter_id=qt.encounter_id
        LEFT JOIN dbo.rooms r ON r.room_id=e.room_id AND r.branch_id=@branch_id
        WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date
          AND qs.queue_type='GENERAL' AND qs.status='OPEN'
          AND qt.status IN ('WAITING','CALLED','SERVING')
        UNION ALL
        SELECT ra.display_number,ra.status,CONVERT(nvarchar(150),N'Quầy đăng ký'),
               ra.called_at_utc,CONVERT(varchar(12),'RECEPTION'),ra.queue_number
        FROM dbo.reception_arrivals ra JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
        WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date
          AND qs.queue_type='GENERAL' AND qs.status='OPEN' AND ra.status IN ('WAITING','CALLED')
    ), ranked AS
    (
        SELECT board.*,ROW_NUMBER() OVER (PARTITION BY board.status ORDER BY
            CASE WHEN board.status='WAITING' THEN board.sortNumber END ASC,
            board.calledAtUtc DESC,board.sortNumber DESC) AS rowNumber
        FROM board
    )
    SELECT displayNumber,status,roomName,calledAtUtc,stage FROM ranked WHERE rowNumber<=12
    ORDER BY CASE status WHEN 'CALLED' THEN 0 WHEN 'SERVING' THEN 1 ELSE 2 END,
             CASE WHEN status='WAITING' THEN sortNumber END ASC,calledAtUtc DESC,sortNumber DESC;
END;
GO
