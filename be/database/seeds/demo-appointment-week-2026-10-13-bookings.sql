/*
  Run after demo-appointment-week-2026-10-13-schedules.sql.
  Creates seven patient.demo ONLINE bookings and seven COUNTER bookings for
  D26-PAT-015..021 through the real booking procedures. ONLINE holds are
  confirmed immediately by receptionist.demo so they remain usable all week.
  Future arrivals, payments, encounters and prescriptions are intentionally
  created at the actual visit time through the UI.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF DB_NAME()<>N'PrivateClinicManagement'
    THROW 54210,N'Seed chỉ dành cho PrivateClinicManagement local.',1;

DECLARE @online_user_id bigint=(SELECT user_id FROM dbo.users WHERE username_normalized='patient.demo' AND status='ACTIVE');
DECLARE @receptionist_id bigint=(SELECT user_id FROM dbo.users WHERE username_normalized='receptionist.demo' AND status='ACTIVE');
DECLARE @online_patient_id bigint=(SELECT p.patient_id FROM dbo.patients p
    JOIN dbo.user_patient_access a ON a.patient_id=p.patient_id
    WHERE a.user_id=@online_user_id AND a.relationship_type='SELF' AND a.status='ACTIVE'
      AND a.is_booking_allowed=1 AND a.revoked_at_utc IS NULL);
DECLARE @doctor_id bigint=(SELECT d.doctor_id FROM dbo.doctors d JOIN dbo.employees e ON e.employee_id=d.employee_id
    WHERE e.employee_code='DEMO-DOCTOR');
DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE branch_code='MAIN' AND is_active=1);
DECLARE @service_id bigint=(SELECT service_id FROM dbo.services WHERE service_code='CONSULT_GENERAL' AND is_active=1);

IF @online_user_id IS NULL OR @receptionist_id IS NULL OR @online_patient_id IS NULL
   OR @doctor_id IS NULL OR @branch_id IS NULL OR @service_id IS NULL
    THROW 54211,N'Thiếu tài khoản demo, liên kết bệnh nhân hoặc dịch vụ CONSULT_GENERAL.',1;

DECLARE @i int=0,@day date,@channel varchar(20),@slot_id bigint,@patient_id bigint,@actor_id bigint;
DECLARE @appointment_id bigint,@marker nvarchar(100),@existing_status varchar(20);
DECLARE @booking_key uniqueidentifier;

WHILE @i<7
BEGIN
    SET @day=DATEADD(day,@i,CONVERT(date,'20261013'));
    DECLARE @kind int=0;
    WHILE @kind<2
    BEGIN
        SET @channel=CASE WHEN @kind=0 THEN 'ONLINE' ELSE 'COUNTER' END;
        SET @actor_id=CASE WHEN @kind=0 THEN @online_user_id ELSE @receptionist_id END;
        SET @patient_id=CASE WHEN @kind=0 THEN @online_patient_id ELSE
            (SELECT patient_id FROM dbo.patients WHERE patient_code=CONCAT('D26-PAT-',RIGHT(CONCAT('000',15+@i),3))) END;
        SET @marker=CONCAT(N'DEMO-WEEK-',CONVERT(char(8),@day,112),N'-',@channel);
        SET @slot_id=(SELECT s.slot_id FROM dbo.appointment_slots s
            WHERE s.doctor_id=@doctor_id AND s.branch_id=@branch_id AND s.service_date_local=@day
              AND s.start_time_local=CASE WHEN @kind=0 THEN CONVERT(time,'09:00') ELSE CONVERT(time,'10:00') END);
        IF @patient_id IS NULL OR @slot_id IS NULL
            THROW 54212,N'Thiếu bệnh nhân D26 hoặc slot của doctor.demo.',1;

        SET @appointment_id=NULL;
        SET @existing_status=NULL;
        SELECT @appointment_id=a.appointment_id,@existing_status=a.status
        FROM dbo.appointments a WHERE a.slot_id=@slot_id AND a.patient_id=@patient_id
            AND a.booking_channel=@channel AND a.patient_note=@marker;

        IF @appointment_id IS NULL
        BEGIN
            IF EXISTS (SELECT 1 FROM dbo.appointments a WHERE a.slot_id=@slot_id AND a.occupies_slot=1)
                THROW 54213,N'Slot dành cho fixture đã có lịch khác; seed dừng để giữ dữ liệu hiện có.',1;
            SET @booking_key=NEWID();
            EXEC sys.sp_set_session_context N'actor_user_id',@actor_id;
            EXEC dbo.sp_book_appointment
                @actor_user_id=@actor_id,@patient_id=@patient_id,@slot_id=@slot_id,
                @service_id=@service_id,@booking_channel=@channel,
                @chief_complaint=N'Khám tổng quát dữ liệu thử nghiệm',@patient_note=@marker,
                @idempotency_key=@booking_key,@appointment_id=@appointment_id OUTPUT;
        END;

        IF @appointment_id IS NOT NULL AND @existing_status IS NOT NULL
           AND @existing_status NOT IN ('PENDING','CONFIRMED')
            THROW 54215,N'Lịch demo đã chuyển trạng thái; không tự ý tạo lại hoặc ghi đè.',1;
        IF @channel='COUNTER' AND @existing_status='PENDING'
            THROW 54216,N'Lịch tại quầy demo không thể ở trạng thái PENDING.',1;

        IF @channel='ONLINE' AND (@existing_status IS NULL OR @existing_status='PENDING')
        BEGIN
            EXEC sys.sp_set_session_context N'actor_user_id',@receptionist_id;
            EXEC dbo.sp_confirm_appointment @actor_user_id=@receptionist_id,@appointment_id=@appointment_id;
        END;
        SET @kind+=1;
    END;
    SET @i+=1;
END;

IF (SELECT COUNT(*) FROM dbo.appointments a JOIN dbo.appointment_slots s ON s.slot_id=a.slot_id
    WHERE s.doctor_id=@doctor_id AND s.service_date_local BETWEEN '20261013' AND '20261019'
      AND a.patient_note LIKE N'DEMO-WEEK-%' AND a.status='CONFIRMED')<>14
    THROW 54214,N'Không đủ 14 lịch demo đã xác nhận.',1;

SELECT CONVERT(char(10),s.service_date_local,23) AS ngay,
       CONVERT(char(5),s.start_time_local,108) AS gio,a.booking_channel AS kenh,
       a.appointment_code AS ma_lich,p.full_name AS benh_nhan,a.status AS trang_thai
FROM dbo.appointments a JOIN dbo.appointment_slots s ON s.slot_id=a.slot_id
JOIN dbo.patients p ON p.patient_id=a.patient_id
WHERE s.doctor_id=@doctor_id AND s.service_date_local BETWEEN '20261013' AND '20261019'
  AND a.patient_note LIKE N'DEMO-WEEK-%'
ORDER BY s.service_date_local,s.start_time_local;
