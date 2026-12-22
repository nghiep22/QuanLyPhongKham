-- Dedicated clinical UI/print fixture; no payment, prescription or inventory operation.
-- Retained as CANCELLED after the browser test using sp_cancel_encounter.
SET NOCOUNT ON; SET XACT_ABORT ON; SET QUOTED_IDENTIFIER ON;
IF DB_NAME()<>N'PrivateClinicManagement' THROW 51000,N'Local QA only.',1;
IF NOT EXISTS(SELECT 1 FROM dbo.encounters WHERE encounter_code='QA-ROOM-DIRECTIONS-301126') BEGIN
 BEGIN TRANSACTION;
 DECLARE @admin bigint=(SELECT user_id FROM dbo.users WHERE username='admin.demo'),
 @du bigint=(SELECT user_id FROM dbo.users WHERE username='d26.doctor.08'),
 @branch bigint=(SELECT branch_id FROM dbo.branches WHERE branch_code='MAIN'),
 @room bigint=(SELECT room_id FROM dbo.rooms WHERE room_code='QA-E2E-301126');
 DECLARE @doctor bigint=(SELECT d.doctor_id FROM dbo.doctors d JOIN dbo.employees e ON e.employee_id=d.employee_id WHERE e.user_id=@du),
 @patient bigint,@pp uniqueidentifier,@encounter bigint,@ep uniqueidentifier,@ticket bigint,@display varchar(20);
 IF EXISTS(SELECT 1 FROM dbo.encounters WHERE attending_doctor_id=@doctor AND is_in_progress=1)
 THROW 51001,N'Doctor already has an active case; do not touch it.',1;
 EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin;
 EXEC dbo.sp_create_patient @actor_user_id=@admin,@branch_id=@branch,@full_name=N'QA vị trí phòng trên phiếu in',
 @date_of_birth='19900101',@gender='OTHER',@patient_id=@patient OUTPUT,@patient_public_id=@pp OUTPUT;
 INSERT dbo.encounters(encounter_code,branch_id,patient_id,attending_doctor_id,room_id,encounter_source,status,arrived_at_utc,created_by_user_id,chief_complaint)
 VALUES('QA-ROOM-DIRECTIONS-301126',@branch,@patient,@doctor,@room,'WALK_IN','WAITING',SYSUTCDATETIME(),@admin,N'Ca QA vị trí phòng trên phiếu in; không dùng điều trị.');
 SET @encounter=SCOPE_IDENTITY();
 SELECT @ep=public_id FROM dbo.encounters WHERE encounter_id=@encounter;
 EXEC dbo.sp_allocate_queue_ticket_internal @actor_user_id=@admin,@encounter_id=@encounter,@queue_type='GENERAL',
 @priority_level=0,@queue_ticket_id=@ticket OUTPUT,@display_number=@display OUTPUT;
 UPDATE dbo.queue_tickets SET status='CALLED',called_at_utc=SYSUTCDATETIME(),called_by_user_id=@du WHERE queue_ticket_id=@ticket;
 EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@du;
 EXEC dbo.sp_clinic_start_encounter @actor_user_id=@du,@encounter_public_id=@ep;
 COMMIT;
END;
SELECT public_id,encounter_code,status FROM dbo.encounters WHERE encounter_code='QA-ROOM-DIRECTIONS-301126';
