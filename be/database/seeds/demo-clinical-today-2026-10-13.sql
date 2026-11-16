/*
  Local demo: prepare the 09:00 appointment of patient.demo with doctor.demo
  for the 2026-10-13 clinical workflow. Run from the repository root:

  sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\be\database\seeds\demo-clinical-today-2026-10-13.sql

  The registration payment and vital signs are simulated data in the local
  demo database. This script uses the application procedures and is safe to
  rerun. It never changes another patient's queue ticket.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF DB_NAME() <> N'PrivateClinicManagement'
    THROW 54220, N'Chỉ chạy dữ liệu demo trên PrivateClinicManagement local.', 1;

DECLARE @demo_day date = '20261013';
DECLARE @branch_id bigint = (SELECT branch_id FROM dbo.branches WHERE branch_code = 'MAIN' AND is_active = 1);
DECLARE @branch_public_id uniqueidentifier = (SELECT public_id FROM dbo.branches WHERE branch_id = @branch_id);
DECLARE @doctor_user_id bigint = (SELECT user_id FROM dbo.users WHERE username_normalized = 'doctor.demo' AND status = 'ACTIVE');
DECLARE @receptionist_id bigint = (SELECT user_id FROM dbo.users WHERE username_normalized = 'receptionist.demo' AND status = 'ACTIVE');
DECLARE @patient_user_id bigint = (SELECT user_id FROM dbo.users WHERE username_normalized = 'patient.demo' AND status = 'ACTIVE');
DECLARE @doctor_id bigint = (SELECT d.doctor_id FROM dbo.doctors d JOIN dbo.employees e ON e.employee_id = d.employee_id
    WHERE e.user_id = @doctor_user_id AND e.employee_code = 'DEMO-DOCTOR');
DECLARE @patient_id bigint = (SELECT p.patient_id FROM dbo.patients p
    JOIN dbo.user_patient_access a ON a.patient_id = p.patient_id
    WHERE a.user_id = @patient_user_id AND a.relationship_type = 'SELF' AND a.status = 'ACTIVE'
      AND a.is_booking_allowed = 1 AND a.revoked_at_utc IS NULL);
DECLARE @patient_public_id uniqueidentifier = (SELECT public_id FROM dbo.patients WHERE patient_id = @patient_id);
DECLARE @business_date date;

IF @branch_id IS NULL OR @doctor_id IS NULL OR @receptionist_id IS NULL OR @patient_id IS NULL
    THROW 54221, N'Thiếu chi nhánh hoặc tài khoản demo đã liên kết.', 1;
EXEC dbo.sp_get_branch_business_date @branch_id, NULL, @business_date OUTPUT;
IF @business_date <> @demo_day
    THROW 54222, N'Seed này chỉ dùng trong ngày nghiệp vụ 13/10/2026.', 1;

DECLARE @appointment_id bigint, @appointment_public_id uniqueidentifier;
SELECT @appointment_id = a.appointment_id, @appointment_public_id = a.public_id
FROM dbo.appointments a JOIN dbo.appointment_slots s ON s.slot_id = a.slot_id
WHERE a.patient_id = @patient_id AND a.doctor_id = @doctor_id AND a.branch_id = @branch_id
  AND s.service_date_local = @demo_day AND s.start_time_local = '09:00'
  AND a.booking_channel = 'ONLINE' AND a.patient_note = N'DEMO-WEEK-20261013-ONLINE'
  AND a.status IN ('CONFIRMED', 'CHECKED_IN', 'IN_PROGRESS', 'COMPLETED');
IF @appointment_id IS NULL
    THROW 54223, N'Không tìm thấy lịch ONLINE 09:00 của patient.demo với doctor.demo.', 1;

DECLARE @arrival_public_id uniqueidentifier, @arrival_status varchar(20), @display_number varchar(20);
SELECT @arrival_public_id = ra.public_id, @arrival_status = ra.status, @display_number = ra.display_number
FROM dbo.reception_arrivals ra WHERE ra.appointment_id = @appointment_id AND ra.status <> 'CANCELLED';
IF @arrival_public_id IS NULL AND EXISTS
    (SELECT 1 FROM dbo.reception_arrivals ra JOIN dbo.queue_sessions qs ON qs.queue_session_id = ra.queue_session_id
     WHERE qs.branch_id = @branch_id AND qs.queue_date_local = @demo_day AND ra.status = 'WAITING')
    THROW 54224, N'Quầy đang có người chờ trước; hãy gọi họ qua giao diện trước khi chạy seed.', 1;

DECLARE @old_encounter_id bigint = (SELECT encounter_id FROM dbo.encounters
    WHERE encounter_code = 'DEMO-MULTI-RX-ENC' AND attending_doctor_id = @doctor_id);
IF EXISTS (SELECT 1 FROM dbo.encounters WHERE attending_doctor_id = @doctor_id AND is_in_progress = 1
           AND encounter_id <> COALESCE(@old_encounter_id, -1))
    THROW 54225, N'doctor.demo có lượt đang khám khác; không sửa lượt đó.', 1;

BEGIN TRY
    BEGIN TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'actor_user_id', @value = @doctor_user_id;

    -- Finish the previous synthetic prescription fixture without touching its issued prescription.
    IF EXISTS (SELECT 1 FROM dbo.encounters WHERE encounter_id = @old_encounter_id AND status = 'IN_PROGRESS')
    BEGIN
        IF EXISTS (SELECT 1 FROM dbo.prescriptions p WHERE p.encounter_id = @old_encounter_id
                   AND p.status = 'DRAFT' AND COALESCE(LEFT(p.clinical_notes, 15), N'') <> N'[DEMO-MULTI-RX-')
            THROW 54226, N'Lượt thử cũ có đơn nháp không thuộc fixture; cần xử lý thủ công.', 1;
        DECLARE @draft_id bigint;
        WHILE EXISTS (SELECT 1 FROM dbo.prescriptions WHERE encounter_id = @old_encounter_id AND status = 'DRAFT')
        BEGIN
            SELECT TOP (1) @draft_id = prescription_id FROM dbo.prescriptions
            WHERE encounter_id = @old_encounter_id AND status = 'DRAFT' ORDER BY prescription_id;
            EXEC dbo.sp_cancel_prescription @actor_user_id = @doctor_user_id, @prescription_id = @draft_id,
                @reason = N'Kết thúc đơn nháp của hồ sơ thử ngày trước để chuẩn bị lượt demo hôm nay';
        END;
        IF NOT EXISTS (SELECT 1 FROM dbo.encounter_diagnoses WHERE encounter_id = @old_encounter_id AND is_primary = 1)
        BEGIN
            DECLARE @old_diagnosis_id bigint;
            EXEC dbo.sp_add_encounter_diagnosis @actor_user_id = @doctor_user_id,
                @encounter_id = @old_encounter_id, @diagnosis_code = 'DEMO-ARCHIVE',
                @diagnosis_name = N'Kết thúc hồ sơ thử đơn thuốc', @diagnosis_type = 'FINAL',
                @is_primary = 1, @notes = N'Dữ liệu mô phỏng, không phải chẩn đoán điều trị',
                @encounter_diagnosis_id = @old_diagnosis_id OUTPUT;
        END;
        EXEC dbo.sp_complete_encounter @actor_user_id = @doctor_user_id, @encounter_id = @old_encounter_id;
    END;

    IF @arrival_public_id IS NULL
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM dbo.appointments WHERE appointment_id = @appointment_id AND status = 'CONFIRMED')
            THROW 54227, N'Lịch đã đi tiếp quy trình nhưng chưa có số tiếp đón; không tạo lại.', 1;
        EXEC sys.sp_set_session_context @key = N'actor_user_id', @value = @receptionist_id;
        EXEC dbo.sp_clinic_issue_arrival @actor_user_id = @receptionist_id,
            @branch_public_id = @branch_public_id, @appointment_public_id = @appointment_public_id,
            @identity_last4 = '0001', @idempotency_key = '63D82B08-AF52-448D-B6B2-6E7B7D400001',
            @arrival_public_id = @arrival_public_id OUTPUT, @display_number = @display_number OUTPUT;
        SET @arrival_status = 'WAITING';
    END;

    IF @arrival_status = 'WAITING'
    BEGIN
        DECLARE @called_arrival_id uniqueidentifier, @called_number varchar(20);
        EXEC sys.sp_set_session_context @key = N'actor_user_id', @value = @receptionist_id;
        EXEC dbo.sp_clinic_call_next_arrival @actor_user_id = @receptionist_id,
            @branch_public_id = @branch_public_id, @arrival_channel = 'ONLINE',
            @arrival_public_id = @called_arrival_id OUTPUT, @display_number = @called_number OUTPUT;
        IF @called_arrival_id <> @arrival_public_id
            THROW 54228, N'Hàng chờ quầy đã đổi thứ tự; không tiếp tục.', 1;
        SET @arrival_status = 'CALLED';
    END;

    DECLARE @encounter_public_id uniqueidentifier, @queue_ticket_public_id uniqueidentifier,
        @payment_public_id uniqueidentifier, @payment_amount decimal(19,2);
    IF @arrival_status = 'CALLED'
    BEGIN
        EXEC sys.sp_set_session_context @key = N'actor_user_id', @value = @receptionist_id;
        EXEC dbo.sp_clinic_register_arrival @actor_user_id = @receptionist_id,
            @arrival_public_id = @arrival_public_id, @patient_public_id = @patient_public_id,
            @priority_level = 0, @payment_method = 'CASH',
            @idempotency_key = '63D82B08-AF52-448D-B6B2-6E7B7D400002',
            @encounter_public_id = @encounter_public_id OUTPUT,
            @queue_ticket_public_id = @queue_ticket_public_id OUTPUT,
            @payment_public_id = @payment_public_id OUTPUT,
            @display_number = @display_number OUTPUT,
            @payment_amount = @payment_amount OUTPUT;
    END;

    SELECT @encounter_public_id = e.public_id, @queue_ticket_public_id = qt.public_id
    FROM dbo.encounters e JOIN dbo.queue_tickets qt ON qt.encounter_id = e.encounter_id
    WHERE e.appointment_id = @appointment_id AND e.patient_id = @patient_id
      AND e.attending_doctor_id = @doctor_id AND e.status IN ('WAITING', 'IN_PROGRESS', 'COMPLETED', 'SIGNED');
    IF @encounter_public_id IS NULL
        THROW 54229, N'Đăng ký không tạo được lượt khám đúng bệnh nhân và bác sĩ.', 1;

    DECLARE @encounter_id bigint = (SELECT encounter_id FROM dbo.encounters WHERE public_id = @encounter_public_id);
    IF NOT EXISTS (SELECT 1 FROM dbo.encounter_vital_signs WHERE encounter_id = @encounter_id
                   AND notes = N'Số đo mô phỏng cho demo 13/10/2026')
       AND EXISTS (SELECT 1 FROM dbo.encounters WHERE encounter_id = @encounter_id AND status IN ('WAITING', 'IN_PROGRESS'))
    BEGIN
        DECLARE @vital_id bigint;
        EXEC sys.sp_set_session_context @key = N'actor_user_id', @value = @doctor_user_id;
        EXEC dbo.sp_add_vital_signs @actor_user_id = @doctor_user_id, @encounter_id = @encounter_id,
            @temperature_c = 36.7, @pulse_bpm = 74, @respiratory_rate_bpm = 16,
            @systolic_bp_mmhg = 118, @diastolic_bp_mmhg = 76, @spo2_percent = 98,
            @height_cm = 168, @weight_kg = 66.4, @pain_score = 0,
            @notes = N'Số đo mô phỏng cho demo 13/10/2026', @vital_sign_id = @vital_id OUTPUT;
    END;

    COMMIT TRANSACTION;
    SELECT a.appointment_code AS ma_lich, ra.display_number AS so_goi,
           e.encounter_code AS ma_luot_kham, e.status AS trang_thai_luot,
           qt.status AS trang_thai_hang_doi, p.full_name AS benh_nhan,
           CONVERT(varchar(36), e.public_id) AS encounter_public_id,
           pay.payment_number AS phieu_thu_mo_phong, pay.amount AS so_tien_mo_phong
    FROM dbo.encounters e JOIN dbo.appointments a ON a.appointment_id = e.appointment_id
    JOIN dbo.patients p ON p.patient_id = e.patient_id
    JOIN dbo.queue_tickets qt ON qt.encounter_id = e.encounter_id
    JOIN dbo.reception_arrivals ra ON ra.encounter_id = e.encounter_id
    LEFT JOIN dbo.registration_prepayments rp ON rp.arrival_id = ra.arrival_id
    LEFT JOIN dbo.payments pay ON pay.payment_id = rp.payment_id
    WHERE e.public_id = @encounter_public_id;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
