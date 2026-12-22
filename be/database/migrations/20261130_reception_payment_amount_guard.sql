-- Preserve legacy callers and check the staff-confirmed amount atomically before payment.
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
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
    @payment_amount decimal(19,2) OUTPUT,
    @expected_amount decimal(19,2)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @priority_level NOT BETWEEN 0 AND 9 OR @payment_method NOT IN ('CASH','CARD','BANK_TRANSFER','EWALLET','OTHER')
        THROW 53810,N'Mức ưu tiên hoặc phương thức thu tiền không hợp lệ.',1;
    IF @payment_method<>'CASH' AND NULLIF(LTRIM(RTRIM(@external_transaction_id)),N'') IS NULL
        THROW 53810,N'Thu không dùng tiền mặt cần mã giao dịch.',1;
    IF @expected_amount<0 THROW 53810,N'Số tiền xác nhận không hợp lệ.',1;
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
    IF @expected_amount IS NOT NULL
      SET @request_hash=HASHBYTES('SHA2_256',CONCAT(CONVERT(varchar(64),@request_hash,2),'|expected:',CONVERT(varchar(40),@expected_amount)));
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
      IF @expected_amount IS NOT NULL AND @payment_amount<>@expected_amount
          THROW 53824,N'Số tiền tiếp nhận đã thay đổi. Chưa ghi khoản thu.',1;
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
CREATE OR ALTER PROCEDURE dbo.sp_clinic_record_service_prepayment
    @actor_user_id bigint,@encounter_service_public_id uniqueidentifier,
    @payment_method varchar(20),@external_transaction_id nvarchar(150)=NULL,
    @idempotency_key uniqueidentifier,@payment_public_id uniqueidentifier OUTPUT,
    @expected_amount decimal(19,2)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET @payment_public_id=NULL;
    IF @expected_amount<0 THROW 53810,N'Số tiền xác nhận không hợp lệ.',1;
    SET @external_transaction_id=NULLIF(TRIM(@external_transaction_id),N'');
    IF @payment_method NOT IN ('CASH','CARD','BANK_TRANSFER','EWALLET','OTHER')
      OR (@payment_method<>'CASH' AND @external_transaction_id IS NULL)
        THROW 53810,N'Phương thức thanh toán không hợp lệ.',1;
    DECLARE @branch_id bigint,@patient_id bigint,@service_id bigint,@encounter_status varchar(20),
            @service_status varchar(20),@amount decimal(19,2),@requires_prepayment bit;
    SELECT @service_id=es.encounter_service_id,@branch_id=e.branch_id,@patient_id=e.patient_id
    FROM dbo.encounter_services es JOIN dbo.encounters e ON e.encounter_id=es.encounter_id
    WHERE es.public_id=@encounter_service_public_id;
    IF @service_id IS NULL THROW 53803,N'Chỉ định không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    BEGIN TRY
      BEGIN TRANSACTION;
      DECLARE @existing_payment_id uniqueidentifier,@existing_service_id bigint,
              @existing_method varchar(20),@existing_transaction_id nvarchar(150),@existing_actor_id bigint,@existing_amount decimal(19,2);
      -- Lock the globally unique payment key before locking the order. A retry must
      -- refer to the same order, operator and payment details, even after completion.
      SELECT @existing_payment_id=p.public_id,@existing_service_id=esp.encounter_service_id,
             @existing_method=p.payment_method,@existing_transaction_id=p.external_transaction_id,
             @existing_actor_id=p.received_by_user_id,@existing_amount=p.amount
      FROM dbo.payments p WITH (UPDLOCK,HOLDLOCK)
      LEFT JOIN dbo.encounter_service_prepayments esp ON esp.payment_id=p.payment_id
      WHERE p.idempotency_key=@idempotency_key;
      IF @existing_payment_id IS NOT NULL
      BEGIN
        IF @existing_service_id IS NULL OR @existing_service_id<>@service_id
          OR (@expected_amount IS NOT NULL AND @expected_amount<>@existing_amount)
          OR @existing_method<>@payment_method OR @existing_actor_id<>@actor_user_id
          OR COALESCE(@existing_transaction_id,N'')<>COALESCE(@external_transaction_id,N'')
            THROW 53814,N'Khóa thu tiền đã dùng với dữ liệu khác.',1;
        SET @payment_public_id=@existing_payment_id;
        COMMIT TRANSACTION;
        RETURN;
      END;
      SELECT @service_status=es.status,@amount=es.line_amount,@requires_prepayment=es.requires_prepayment,
             @encounter_status=e.status
      FROM dbo.encounter_services es WITH (UPDLOCK,HOLDLOCK)
      JOIN dbo.encounters e WITH (UPDLOCK,HOLDLOCK) ON e.encounter_id=es.encounter_id
      WHERE es.encounter_service_id=@service_id;
      IF EXISTS (SELECT 1 FROM dbo.encounter_service_prepayments WHERE encounter_service_id=@service_id)
          THROW 53822,N'Chỉ định này đã được thu tiền.',1;
      IF @encounter_status<>'IN_PROGRESS' OR @service_status NOT IN ('ORDERED','IN_PROGRESS')
        OR @requires_prepayment<>1 OR @amount<=0
          THROW 53823,N'Chỉ định không còn ở trạng thái chờ thu.',1;
      IF @expected_amount IS NOT NULL AND @amount<>@expected_amount
          THROW 53824,N'Số tiền chỉ định đã thay đổi. Chưa ghi khoản thu.',1;
      DECLARE @business_date date,@payment_number varchar(40);
      EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
      EXEC dbo.sp_next_document_number @branch_id,'PAYMENT',@business_date,'TT',@payment_number OUTPUT;
      INSERT dbo.payments(payment_number,branch_id,patient_id,amount,payment_method,status,
          external_transaction_id,idempotency_key,received_by_user_id,notes)
      VALUES(@payment_number,@branch_id,@patient_id,@amount,@payment_method,'SUCCEEDED',
          @external_transaction_id,@idempotency_key,@actor_user_id,N'Thu tiền dịch vụ chỉ định trong lượt khám');
      DECLARE @payment_id bigint=SCOPE_IDENTITY();
      INSERT dbo.encounter_service_prepayments(encounter_service_id,payment_id) VALUES(@service_id,@payment_id);
      SELECT @payment_public_id=public_id FROM dbo.payments WHERE payment_id=@payment_id;
      EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'SERVICE_PREPAYMENT_RECORDED',
          'PAYMENT',@payment_public_id;
      COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO
