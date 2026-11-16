/*
  Local demo only. Run with:
  sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\be\database\seeds\demo-appointment-week-2026-10-13-schedules.sql

  Publishes doctor.demo's morning shifts and generates real 30-minute slots
  for 13-19 October 2026. Safe to rerun: existing matching shifts and slots
  are retained. It never resets unrelated appointments or schedules.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF DB_NAME() <> N'PrivateClinicManagement'
    THROW 54200, N'Seed chỉ dành cho PrivateClinicManagement local.', 1;

DECLARE @admin_id bigint=(SELECT user_id FROM dbo.users WHERE username_normalized='admin.demo' AND status='ACTIVE');
DECLARE @doctor_user_id bigint=(SELECT user_id FROM dbo.users WHERE username_normalized='doctor.demo' AND status='ACTIVE');
DECLARE @doctor_id bigint=(SELECT d.doctor_id FROM dbo.doctors d JOIN dbo.employees e ON e.employee_id=d.employee_id WHERE e.user_id=@doctor_user_id AND e.employee_code='DEMO-DOCTOR');
DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE branch_code='MAIN' AND is_active=1);
DECLARE @room_id bigint=(SELECT room_id FROM dbo.rooms WHERE branch_id=@branch_id AND room_code='CONSULT-01' AND is_active=1);

IF @admin_id IS NULL OR @doctor_user_id IS NULL OR @doctor_id IS NULL OR @branch_id IS NULL OR @room_id IS NULL
    THROW 54201, N'Cần admin.demo, doctor.demo, MAIN và phòng CONSULT-01 trước khi seed.', 1;
IF NOT EXISTS (SELECT 1 FROM dbo.doctor_services ds JOIN dbo.services s ON s.service_id=ds.service_id
               WHERE ds.doctor_id=@doctor_id AND ds.is_active=1 AND s.service_code='CONSULT_GENERAL')
    THROW 54202, N'doctor.demo chưa được gán dịch vụ CONSULT_GENERAL.', 1;

DECLARE @i int=0;
DECLARE @day date;
DECLARE @weekday tinyint;
DECLARE @schedule_id bigint;
DECLARE @schedule_public_id uniqueidentifier;
DECLARE @created int;
DECLARE @business_date date;
EXEC dbo.sp_get_branch_business_date @branch_id=@branch_id,@business_date=@business_date OUTPUT;

WHILE @i<7
BEGIN
    SET @day=DATEADD(day,@i,CONVERT(date,'20261013'));
    SET @weekday=CONVERT(tinyint,(DATEDIFF(day,CONVERT(date,'19000101'),@day)%7)+1);
    SET @schedule_id=NULL;
    SET @schedule_public_id=NULL;

    SELECT @schedule_id=w.working_schedule_id,@schedule_public_id=w.public_id
    FROM dbo.doctor_working_schedules w
    WHERE w.doctor_id=@doctor_id AND w.branch_id=@branch_id AND w.room_id=@room_id
      AND w.weekday_iso=@weekday AND w.local_start_time=CONVERT(time,'08:00')
      AND w.local_end_time=CONVERT(time,'12:00') AND w.slot_duration_min=30
      AND w.effective_from=@day AND w.effective_to=@day
      AND w.is_active=1 AND w.workflow_status='PUBLISHED';

    IF @schedule_id IS NULL
    BEGIN
        IF @day<@business_date
            THROW 54206,N'Không tạo ca/slot mới cho ngày đã qua.',1;
        IF EXISTS (SELECT 1 FROM dbo.doctor_working_schedules w
                   WHERE w.doctor_id=@doctor_id AND w.effective_from<=@day
                     AND (w.effective_to IS NULL OR w.effective_to>=@day)
                     AND w.weekday_iso=@weekday AND w.local_start_time<CONVERT(time,'12:00')
                     AND w.local_end_time>CONVERT(time,'08:00'))
            THROW 54203, N'Đã có ca khác hoặc ca chưa công bố trùng buổi sáng của doctor.demo.', 1;

        EXEC sys.sp_set_session_context N'actor_user_id',@admin_id;
        EXEC dbo.sp_create_doctor_working_schedule
            @actor_user_id=@admin_id,@doctor_id=@doctor_id,@branch_id=@branch_id,@room_id=@room_id,
            @weekday_iso=@weekday,@local_start_time='08:00',@local_end_time='12:00',
            @slot_duration_min=30,@effective_from=@day,@effective_to=@day,
            @booking_horizon_days=60,@working_schedule_id=@schedule_id OUTPUT,
            @working_schedule_public_id=@schedule_public_id OUTPUT;
        EXEC sys.sp_set_session_context N'actor_user_id',@doctor_user_id;
        EXEC dbo.sp_clinic_decide_working_schedule
            @actor_user_id=@doctor_user_id,@working_schedule_public_id=@schedule_public_id,@decision='CONFIRM';
        EXEC sys.sp_set_session_context N'actor_user_id',@admin_id;
        EXEC dbo.sp_clinic_publish_working_schedule
            @actor_user_id=@admin_id,@working_schedule_public_id=@schedule_public_id;
    END;

    SET @created=0;
    IF @day>=@business_date AND (SELECT COUNT(*) FROM dbo.appointment_slots
        WHERE working_schedule_id=@schedule_id AND service_date_local=@day)<8
    BEGIN
        EXEC sys.sp_set_session_context N'actor_user_id',@admin_id;
        EXEC dbo.sp_clinic_generate_slots
            @actor_user_id=@admin_id,@working_schedule_public_id=@schedule_public_id,
            @from_date_local=@day,@to_date_local=@day,@created_count=@created OUTPUT;
    END;
    PRINT CONCAT(CONVERT(char(10),@day,23),N': sinh thêm ',@created,N' slot');
    SET @i+=1;
END;

IF (SELECT COUNT(*) FROM dbo.doctor_working_schedules w
    WHERE w.doctor_id=@doctor_id AND w.branch_id=@branch_id
      AND w.effective_from BETWEEN '20261013' AND '20261019'
      AND w.effective_to=w.effective_from AND w.workflow_status='PUBLISHED'
      AND w.local_start_time='08:00' AND w.local_end_time='12:00')<>7
    THROW 54204, N'Không đủ 7 ca đã công bố.', 1;
IF (SELECT COUNT(*) FROM dbo.appointment_slots s
    WHERE s.doctor_id=@doctor_id AND s.branch_id=@branch_id
      AND s.service_date_local BETWEEN '20261013' AND '20261019'
      AND s.start_time_local>='08:00' AND s.end_time_local<='12:00')<>56
    THROW 54205, N'Không đủ 56 slot của doctor.demo.', 1;

SELECT CONVERT(char(10),s.service_date_local,23) AS ngay,
       COUNT(*) AS so_slot,MIN(CONVERT(char(5),s.start_time_local,108)) AS slot_dau,
       MAX(CONVERT(char(5),s.start_time_local,108)) AS slot_cuoi
FROM dbo.appointment_slots s WHERE s.doctor_id=@doctor_id AND s.branch_id=@branch_id
  AND s.service_date_local BETWEEN '20261013' AND '20261019'
GROUP BY s.service_date_local ORDER BY s.service_date_local;
