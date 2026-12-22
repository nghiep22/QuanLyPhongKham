-- Requires continuous-reception-catalog.sql. All fixtures roll back.
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET ARITHABORT ON;
SET NUMERIC_ROUNDABORT OFF;
DECLARE @scenario int=1,@actual int,@expected int;
WHILE @scenario<=5
BEGIN
 SET @actual=0;
 SET @expected=CASE WHEN @scenario IN (2,3) THEN 53268 WHEN @scenario=4 THEN 53824 ELSE 0 END;
 BEGIN TRY
  BEGIN TRANSACTION;
  DECLARE @branch bigint=(SELECT branch_id FROM dbo.branches WHERE branch_code='MAIN'),
    @actor bigint=(SELECT TOP(1) u.user_id FROM dbo.users u JOIN dbo.user_roles ur ON ur.user_id=u.user_id
      JOIN dbo.roles r ON r.role_id=ur.role_id WHERE r.role_code='ADMIN' AND ur.is_active=1 AND u.status='ACTIVE' ORDER BY u.user_id),
    @service bigint=(SELECT service_id FROM dbo.services WHERE service_code='C247-XQ-GOI'),
    @room bigint,@doctor bigint,@date date,@branch_public uniqueidentifier,@service_public uniqueidentifier,
    @patient bigint,@patient_public uniqueidentifier,@suffix varchar(36)=CONVERT(varchar(36),NEWID());
  SELECT @room=room_id FROM dbo.rooms WHERE branch_id=@branch AND room_code='C247-XRAY';
  SELECT @doctor=doctor_id FROM dbo.room_doctor_coverage WHERE room_id=@room;
  SELECT @branch_public=public_id FROM dbo.branches WHERE branch_id=@branch;
  SELECT @service_public=public_id FROM dbo.services WHERE service_id=@service;
  EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@actor;
  EXEC dbo.sp_get_branch_business_date @branch,NULL,@date OUTPUT;
  IF @room IS NULL OR @service IS NULL THROW 53901,N'Thiếu seed tiếp nhận liên tục.',1;
  IF EXISTS(SELECT 1 FROM dbo.appointment_slots WHERE room_id=@room)
    THROW 53901,N'Phòng regression phải không có slot nào để chứng minh tiếp nhận độc lập lịch.',1;
  IF NOT EXISTS(SELECT 1 FROM dbo.fn_walk_in_room_routes(@branch,@date) WHERE service_id=@service AND room_id=@room)
    THROW 53901,N'Không tìm được phòng X-quang dù không có lịch.',1;
  IF EXISTS(SELECT 1 FROM dbo.fn_walk_in_room_routes(@branch,@date) routes
    JOIN dbo.rooms r ON r.room_id=routes.room_id WHERE service_id=@service AND r.room_code='C247-US')
    THROW 53901,N'Dịch vụ X-quang bị chuyển sai phòng siêu âm.',1;
  INSERT dbo.patients(patient_code,registration_branch_id,full_name,date_of_birth,gender,status,created_by_user_id)
  VALUES(CONCAT('QA247-',LEFT(@suffix,20)),@branch,N'Bệnh nhân kiểm thử phòng','2000-01-01','OTHER','ACTIVE',@actor);
  SET @patient=SCOPE_IDENTITY();
  SELECT @patient_public=public_id FROM dbo.patients WHERE patient_id=@patient;
  DECLARE @arrival uniqueidentifier,@called uniqueidentifier,@number varchar(20),@ticket uniqueidentifier,
    @encounter uniqueidentifier,@payment uniqueidentifier,@amount decimal(19,2),@key uniqueidentifier=NEWID(),
    @issue_key uniqueidentifier=NEWID(),@encounter_before uniqueidentifier,
    @expected_amount decimal(19,2)=CASE WHEN @scenario=4 THEN 180001 WHEN @scenario=5 THEN 180000 ELSE NULL END;
  EXEC dbo.sp_clinic_issue_arrival @actor_user_id=@actor,@branch_public_id=@branch_public,
    @display_name=N'Bệnh nhân kiểm thử phòng',@idempotency_key=@issue_key,
    @arrival_public_id=@arrival OUTPUT,@display_number=@number OUTPUT;
  EXEC dbo.sp_clinic_call_next_arrival @actor_user_id=@actor,@branch_public_id=@branch_public,
    @arrival_channel='DIRECT',@arrival_public_id=@called OUTPUT,@display_number=@number OUTPUT;
  IF @called<>@arrival THROW 53901,N'Có hàng chờ khác; chạy regression trên database thử riêng.',1;
  IF @scenario=2 UPDATE dbo.room_doctor_coverage SET is_accepting=0 WHERE room_id=@room;
  IF @scenario=3
  BEGIN
    DECLARE @wrong_room bigint=(SELECT room_id FROM dbo.rooms WHERE branch_id=@branch AND room_code='C247-US'),
      @encounter_id bigint,@ticket_id bigint;
    EXEC dbo.sp_create_walk_in_encounter @actor_user_id=@actor,@branch_id=@branch,@patient_id=@patient,
      @doctor_id=@doctor,@room_id=@wrong_room,@service_id=@service,@idempotency_key=@key,
      @encounter_id=@encounter_id OUTPUT,@queue_ticket_id=@ticket_id OUTPUT,@display_number=@number OUTPUT;
  END
  ELSE
    EXEC dbo.sp_clinic_register_arrival @actor_user_id=@actor,@arrival_public_id=@arrival,
      @patient_public_id=@patient_public,@service_public_id=@service_public,@payment_method='CASH',@idempotency_key=@key,@expected_amount=@expected_amount,
      @encounter_public_id=@encounter OUTPUT,@queue_ticket_public_id=@ticket OUTPUT,
      @payment_public_id=@payment OUTPUT,@display_number=@number OUTPUT,@payment_amount=@amount OUTPUT;
  IF @scenario IN (1,5)
  BEGIN
    IF @payment IS NULL OR @amount<>180000 OR NOT EXISTS(SELECT 1 FROM dbo.encounters
      WHERE public_id=@encounter AND room_id=@room AND attending_doctor_id=@doctor AND encounter_source='WALK_IN')
      THROW 53901,N'Tiếp nhận không xếp đúng phòng hoặc ghi tiền.',1;
    IF EXISTS(SELECT 1 FROM dbo.appointment_slots s JOIN dbo.encounters e ON e.encounter_id=s.walk_in_encounter_id WHERE e.public_id=@encounter)
      THROW 53901,N'Khách trực tiếp vẫn chiếm slot.',1;
    IF NOT EXISTS(SELECT 1 FROM dbo.fn_walk_in_room_routes(@branch,@date) WHERE service_id=@service AND pendingCount>=1)
      THROW 53901,N'Phòng có người chờ phải tiếp tục nhận bệnh.',1;
    SET @encounter_before=@encounter;
    UPDATE dbo.room_doctor_coverage SET is_accepting=0 WHERE room_id=@room;
    EXEC dbo.sp_clinic_register_arrival @actor_user_id=@actor,@arrival_public_id=@arrival,
      @patient_public_id=@patient_public,@service_public_id=@service_public,@payment_method='CASH',@idempotency_key=@key,@expected_amount=@expected_amount,
      @encounter_public_id=@encounter OUTPUT,@queue_ticket_public_id=@ticket OUTPUT,
      @payment_public_id=@payment OUTPUT,@display_number=@number OUTPUT,@payment_amount=@amount OUTPUT;
    IF @encounter<>@encounter_before THROW 53901,N'Retry sau thay đổi phân công tạo lượt mới.',1;
    IF (SELECT COUNT(*) FROM dbo.payments WHERE idempotency_key=@key)<>1 THROW 53901,N'Thu trùng tiền khi retry.',1;
  END;
  ROLLBACK TRANSACTION;
 END TRY
 BEGIN CATCH
  SET @actual=ERROR_NUMBER();
  IF @actual=53824 AND XACT_STATE()<>0 THROW 55984,N'Giá thay đổi phải rollback trọn giao dịch trước khi trả lỗi.',1;
  IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
  IF @actual NOT IN (53268,53824) THROW;
 END CATCH;
 IF @actual<>@expected THROW 53901,N'Không chặn đúng trường hợp phòng ngừng nhận hoặc sai ánh xạ dịch vụ.',1;
 SELECT @scenario AS scenario,'PASS' AS continuous_reception_test;
 SET @scenario+=1;
END;
