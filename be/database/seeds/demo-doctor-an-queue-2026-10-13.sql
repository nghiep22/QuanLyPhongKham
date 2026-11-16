/*
  Demo local 13/10/2026: An Binh is the first doctor.demo case, followed by
  other fictional patients. Run after demo-clinical-today-2026-10-13.sql:

  sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\be\database\seeds\demo-doctor-an-queue-2026-10-13.sql

  This script is idempotent and uses the normal booking, reception, check-in
  and clinical procedures. If another arrival is waiting at reception, it
  checks in the demo appointment directly without claiming that arrival's turn.
  A later appointment is checked in only after its check-in window opens.
*/
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF DB_NAME() <> N'PrivateClinicManagement'
    THROW 54240, N'Chỉ chạy dữ liệu demo trên PrivateClinicManagement local.', 1;

DECLARE @day date = '20261013';
DECLARE @branch_id bigint = (SELECT branch_id FROM dbo.branches WHERE branch_code='MAIN' AND is_active=1);
DECLARE @branch_public_id uniqueidentifier = (SELECT public_id FROM dbo.branches WHERE branch_id=@branch_id);
DECLARE @receptionist_id bigint = (SELECT user_id FROM dbo.users WHERE username_normalized='receptionist.demo' AND status='ACTIVE');
DECLARE @doctor_user_id bigint = (SELECT user_id FROM dbo.users WHERE username_normalized='doctor.demo' AND status='ACTIVE');
DECLARE @doctor_id bigint = (SELECT d.doctor_id FROM dbo.doctors d JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    WHERE emp.user_id=@doctor_user_id AND d.is_active=1);
DECLARE @service_id bigint = (SELECT service_id FROM dbo.services WHERE service_code='CONSULT_GENERAL' AND is_active=1);
DECLARE @business_date date;
IF @branch_id IS NULL OR @receptionist_id IS NULL OR @doctor_id IS NULL OR @service_id IS NULL
    THROW 54241, N'Thiếu tài khoản, chi nhánh hoặc dịch vụ demo.', 1;
EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
IF @business_date<>@day THROW 54242,N'Seed này chỉ chạy trong ngày 13/10/2026.',1;

DECLARE @cases TABLE
(
    ordinal int PRIMARY KEY,
    patient_code varchar(30) NOT NULL,
    slot_time time(0) NOT NULL,
    complaint nvarchar(1000) NOT NULL,
    temperature_c decimal(4,1) NOT NULL,
    pulse_bpm smallint NOT NULL,
    systolic_bp_mmhg smallint NOT NULL,
    diastolic_bp_mmhg smallint NOT NULL,
    height_cm decimal(5,1) NOT NULL,
    weight_kg decimal(5,1) NOT NULL
);
INSERT @cases VALUES
 (1,'D26-PAT-016','08:30',N'Ho khan, rát họng ba ngày; chưa khó thở.',37.2,82,122,78,170,70.0),
 (2,'D26-PAT-017','09:30',N'Đau vùng thượng vị sau ăn khoảng một tuần; không nôn ra máu.',36.8,76,116,74,158,56.0),
 (3,'D26-PAT-015','10:00',N'Tái khám huyết áp; mang theo kết quả đo huyết áp tại nhà.',36.6,72,136,84,155,59.0);

DECLARE @i int=1,@patient_id bigint,@patient_public_id uniqueidentifier,@slot_id bigint,
        @appointment_id bigint,@appointment_public_id uniqueidentifier,@arrival_public_id uniqueidentifier,
        @arrival_status varchar(20),@called_arrival_public_id uniqueidentifier,
        @encounter_public_id uniqueidentifier,@ticket_public_id uniqueidentifier,@payment_public_id uniqueidentifier,
        @encounter_id bigint,@queue_ticket_id bigint,@queue_number varchar(20),@called_number varchar(20),@payment_amount decimal(19,2),
        @complaint nvarchar(1000),@patient_code varchar(30),@slot_time time(0),@status varchar(20),
        @temperature_c decimal(4,1),@pulse_bpm smallint,@systolic smallint,@diastolic smallint,
        @height decimal(5,1),@weight decimal(5,1),@vital_id bigint,@early_minutes smallint,
        @start_utc datetime2(3),@note nvarchar(1000),@request_key uniqueidentifier;

BEGIN TRY
    BEGIN TRANSACTION;

    -- Preserve any work already entered by the doctor in An Binh's active visit.
    UPDATE dbo.encounters SET chief_complaint=N'Đau đầu âm ỉ và khó ngủ khoảng năm ngày',updated_at_utc=SYSUTCDATETIME()
    WHERE encounter_code='LK-20261013-000003-1' AND attending_doctor_id=@doctor_id
      AND chief_complaint=N'Khám tổng quát dữ liệu thử nghiệm';

    WHILE @i<=3
    BEGIN
        SELECT @patient_code=patient_code,@slot_time=slot_time,@complaint=complaint,
               @temperature_c=temperature_c,@pulse_bpm=pulse_bpm,
               @systolic=systolic_bp_mmhg,@diastolic=diastolic_bp_mmhg,
               @height=height_cm,@weight=weight_kg
        FROM @cases WHERE ordinal=@i;
        SELECT @patient_id=patient_id,@patient_public_id=public_id FROM dbo.patients
        WHERE patient_code=@patient_code AND status='ACTIVE';
        SELECT @slot_id=slot_id,@start_utc=starts_at_utc FROM dbo.appointment_slots
        WHERE branch_id=@branch_id AND doctor_id=@doctor_id AND service_date_local=@day
          AND start_time_local=@slot_time;
        IF @patient_id IS NULL OR @slot_id IS NULL
            THROW 54243,N'Thiếu bệnh nhân mẫu hoặc giờ khám của bác sĩ An.',1;

        SET @note=CONCAT(N'DEMO-DOCTOR-AN-20261013-',@patient_code);
        SET @appointment_id=NULL;
        SELECT @appointment_id=appointment_id,@status=status FROM dbo.appointments
        WHERE slot_id=@slot_id AND patient_id=@patient_id AND doctor_id=@doctor_id
          AND booking_channel='COUNTER' AND (patient_note=@note OR patient_note=N'DEMO-WEEK-20261013-COUNTER');
        IF @appointment_id IS NULL
        BEGIN
            IF EXISTS (SELECT 1 FROM dbo.appointments WHERE slot_id=@slot_id AND occupies_slot=1)
                THROW 54244,N'Giờ khám demo đã thuộc lịch khác.',1;
            SET @request_key=NEWID();
            EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@receptionist_id;
            EXEC dbo.sp_book_appointment @actor_user_id=@receptionist_id,@patient_id=@patient_id,
                @slot_id=@slot_id,@service_id=@service_id,@booking_channel='COUNTER',
                @chief_complaint=@complaint,@patient_note=@note,@idempotency_key=@request_key,
                @appointment_id=@appointment_id OUTPUT;
            SET @status='CONFIRMED';
        END;
        IF @status NOT IN ('CONFIRMED','CHECKED_IN','IN_PROGRESS','COMPLETED')
            THROW 54245,N'Lịch khám mẫu đã đổi trạng thái; không sửa dữ liệu đang dùng.',1;

        -- Replace only the generic fixture text while the appointment is untouched.
        UPDATE dbo.appointments SET chief_complaint=@complaint,updated_at_utc=SYSUTCDATETIME()
        WHERE appointment_id=@appointment_id AND status='CONFIRMED'
          AND chief_complaint=N'Khám tổng quát dữ liệu thử nghiệm';

        SELECT @appointment_public_id=public_id FROM dbo.appointments WHERE appointment_id=@appointment_id;
        SET @arrival_public_id=NULL; SET @arrival_status=NULL;
        SELECT @arrival_public_id=public_id,@arrival_status=status FROM dbo.reception_arrivals
        WHERE appointment_id=@appointment_id AND status<>'CANCELLED';

        -- The 10:00 case becomes available from 08:00 under branch check-in rules.
        SELECT @early_minutes=check_in_early_minutes FROM dbo.branches WHERE branch_id=@branch_id;
        IF @arrival_public_id IS NULL AND SYSUTCDATETIME()>=DATEADD(MINUTE,-@early_minutes,@start_utc)
           AND @status='CONFIRMED'
        BEGIN
            SET @request_key=NEWID();
            EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@receptionist_id;
            IF EXISTS (SELECT 1 FROM dbo.reception_arrivals ra JOIN dbo.queue_sessions qs
                ON qs.queue_session_id=ra.queue_session_id
                WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@day AND ra.status='WAITING')
            BEGIN
                -- Do not take a new reception number ahead of somebody at the desk.
                EXEC dbo.sp_check_in_appointment @actor_user_id=@receptionist_id,
                    @appointment_id=@appointment_id,@priority_level=0,@idempotency_key=@request_key,
                    @encounter_id=@encounter_id OUTPUT,@queue_ticket_id=@queue_ticket_id OUTPUT,
                    @display_number=@queue_number OUTPUT;
            END
            ELSE
            BEGIN
                EXEC dbo.sp_clinic_issue_arrival @actor_user_id=@receptionist_id,
                    @branch_public_id=@branch_public_id,@appointment_public_id=@appointment_public_id,
                    @idempotency_key=@request_key,@arrival_public_id=@arrival_public_id OUTPUT,
                    @display_number=@queue_number OUTPUT;
                SET @arrival_status='WAITING';
            END;
        END;
        IF @arrival_status='WAITING'
        BEGIN
            IF EXISTS (SELECT 1 FROM dbo.reception_arrivals ra JOIN dbo.queue_sessions qs
                    ON qs.queue_session_id=ra.queue_session_id
                WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@day
                  AND ra.status='WAITING' AND ra.arrival_channel='ONLINE' AND ra.public_id<>@arrival_public_id
                  AND ra.call_order<(SELECT call_order FROM dbo.reception_arrivals WHERE public_id=@arrival_public_id))
                THROW 54246,N'Còn người đến quầy đứng trước bệnh nhân demo.',1;
            EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@receptionist_id;
            EXEC dbo.sp_clinic_call_next_arrival @actor_user_id=@receptionist_id,
                @branch_public_id=@branch_public_id,@arrival_channel='ONLINE',@arrival_public_id=@called_arrival_public_id OUTPUT,
                @display_number=@called_number OUTPUT;
            IF @called_arrival_public_id<>@arrival_public_id
                THROW 54247,N'Thứ tự gọi ở quầy đã thay đổi.',1;
            SET @arrival_status='CALLED';
        END;
        IF @arrival_status='CALLED'
        BEGIN
            SET @request_key=NEWID();
            EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@receptionist_id;
            EXEC dbo.sp_clinic_register_arrival @actor_user_id=@receptionist_id,
                @arrival_public_id=@arrival_public_id,@patient_public_id=@patient_public_id,
                @priority_level=0,@payment_method='CASH',@idempotency_key=@request_key,
                @encounter_public_id=@encounter_public_id OUTPUT,
                @queue_ticket_public_id=@ticket_public_id OUTPUT,
                @payment_public_id=@payment_public_id OUTPUT,
                @display_number=@queue_number OUTPUT,@payment_amount=@payment_amount OUTPUT;
        END;

        SET @encounter_id=NULL;
        SELECT @encounter_id=encounter_id FROM dbo.encounters
        WHERE appointment_id=@appointment_id AND patient_id=@patient_id AND attending_doctor_id=@doctor_id
          AND status<>'CANCELLED';
        IF @encounter_id IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM dbo.encounter_vital_signs WHERE encounter_id=@encounter_id
               AND notes=@note)
           AND EXISTS (SELECT 1 FROM dbo.encounters WHERE encounter_id=@encounter_id AND status IN ('WAITING','IN_PROGRESS'))
        BEGIN
            EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@doctor_user_id;
            EXEC dbo.sp_add_vital_signs @actor_user_id=@doctor_user_id,@encounter_id=@encounter_id,
                @temperature_c=@temperature_c,@pulse_bpm=@pulse_bpm,@respiratory_rate_bpm=16,
                @systolic_bp_mmhg=@systolic,@diastolic_bp_mmhg=@diastolic,
                @spo2_percent=98,@height_cm=@height,@weight_kg=@weight,@pain_score=0,
                @notes=@note,@vital_sign_id=@vital_id OUTPUT;
        END;
        SET @i+=1;
    END;
    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

SELECT p.full_name AS benh_nhan,s.start_time_local AS gio_hen,a.status AS trang_thai_lich,
       e.encounter_code AS ma_luot,qt.display_number AS so_kham,qt.status AS trang_thai_so,
       e.chief_complaint AS ly_do_kham
FROM dbo.appointments a JOIN dbo.appointment_slots s ON s.slot_id=a.slot_id
JOIN dbo.patients p ON p.patient_id=a.patient_id
LEFT JOIN dbo.encounters e ON e.appointment_id=a.appointment_id AND e.status<>'CANCELLED'
LEFT JOIN dbo.queue_tickets qt ON qt.encounter_id=e.encounter_id
WHERE a.doctor_id=@doctor_id AND s.service_date_local=@day
  AND (a.patient_note LIKE N'DEMO-DOCTOR-AN-20261013-%' OR a.patient_note LIKE N'DEMO-WEEK-20261013-%')
ORDER BY CASE WHEN p.patient_code=(SELECT patient_code FROM dbo.patients WHERE patient_id=
    (SELECT patient_id FROM dbo.encounters WHERE encounter_code='LK-20261013-000003-1')) THEN 0 ELSE 1 END,
    s.start_time_local;
