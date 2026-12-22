-- Local browser QA prerequisites only. Booking, payment and examination run through UI.
-- Synthetic service/room and one slot. Retain for audit; safe to rerun.
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
IF DB_NAME()<>N'PrivateClinicManagement' THROW 51000,N'Local QA database required.',1;
BEGIN TRY
 BEGIN TRANSACTION;
 DECLARE @admin bigint=(SELECT user_id FROM dbo.users WHERE username='admin.demo'),
 @du bigint=(SELECT user_id FROM dbo.users WHERE username='d26.doctor.08'),
 @branch bigint=(SELECT branch_id FROM dbo.branches WHERE branch_code='MAIN');
 DECLARE @doctor bigint=(SELECT d.doctor_id FROM dbo.doctors d JOIN dbo.employees e ON e.employee_id=d.employee_id WHERE e.user_id=@du),
 @category bigint=(SELECT service_category_id FROM dbo.service_categories WHERE category_code='CONSULTATION'),
 @specialty bigint=(SELECT specialty_id FROM dbo.specialties WHERE specialty_code='GENERAL'),
 @room bigint,@service bigint,@price bigint,@schedule bigint,@spid uniqueidentifier,@created int;
 EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin;
 EXEC sys.sp_set_session_context @key=N'branch_id',@value=@branch;
 SELECT @room=room_id FROM dbo.rooms WHERE branch_id=@branch AND room_code='QA-E2E-301126';
 IF @room IS NULL EXEC dbo.sp_create_room @actor_user_id=@admin,@branch_id=@branch,
 @room_code='QA-E2E-301126',@room_name=N'Phòng QA lễ tân bác sĩ',@room_type='CONSULTATION',@floor_no=1,@capacity=1,@room_id=@room OUTPUT;
 SELECT @service=service_id FROM dbo.services WHERE service_code='QA-E2E-301126';
 IF @service IS NULL BEGIN
 EXEC dbo.sp_create_service @actor_user_id=@admin,@branch_id=NULL,@service_category_id=@category,
 @specialty_id=@specialty,@service_code='QA-E2E-301126',@service_name=N'Khám mô phỏng QA lễ tân bác sĩ',
 @service_type='CONSULTATION',@default_duration_min=30,@current_price=150000,@requires_doctor=1,@service_id=@service OUTPUT;
 EXEC dbo.sp_set_branch_service_price @actor_user_id=@admin,@branch_id=@branch,@service_id=@service,
 @price_amount=150000,@effective_from='20261130',@is_available=1,@service_branch_price_id=@price OUTPUT;
 END;
 EXEC dbo.sp_assign_doctor_service @actor_user_id=@admin,@branch_id=@branch,@doctor_id=@doctor,@service_id=@service,@custom_duration_min=30;
 IF NOT EXISTS(SELECT 1 FROM dbo.room_service_assignments WHERE room_id=@room AND service_id=@service)
 INSERT dbo.room_service_assignments(room_id,service_id) VALUES(@room,@service);
 IF NOT EXISTS(SELECT 1 FROM dbo.room_doctor_coverage WHERE room_id=@room AND doctor_id=@doctor)
 INSERT dbo.room_doctor_coverage(room_id,doctor_id) VALUES(@room,@doctor);
 SELECT @schedule=working_schedule_id,@spid=public_id FROM dbo.doctor_working_schedules WHERE room_id=@room AND effective_from='20261130';
 IF @schedule IS NULL BEGIN
 EXEC dbo.sp_create_doctor_working_schedule @actor_user_id=@admin,@doctor_id=@doctor,@branch_id=@branch,@room_id=@room,
 @weekday_iso=1,@local_start_time='17:00',@local_end_time='17:30',@slot_duration_min=30,
 @effective_from='20261130',@effective_to='20261130',@booking_horizon_days=1,
 @working_schedule_id=@schedule OUTPUT,@working_schedule_public_id=@spid OUTPUT;
 EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@du;
 EXEC dbo.sp_clinic_decide_working_schedule @actor_user_id=@du,@working_schedule_public_id=@spid,@decision='CONFIRM';
 EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin;
 EXEC dbo.sp_clinic_publish_working_schedule @actor_user_id=@admin,@working_schedule_public_id=@spid;
 END;
 EXEC dbo.sp_generate_doctor_slots @actor_user_id=@admin,@working_schedule_id=@schedule,
 @from_date_local='20261130',@to_date_local='20261130',@created_count=@created OUTPUT;
 COMMIT TRANSACTION;
 SELECT s.public_id, s.service_date_local,s.start_time_local,s.status FROM dbo.appointment_slots s WHERE working_schedule_id=@schedule;
END TRY
BEGIN CATCH
 IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
 THROW;
END CATCH;
