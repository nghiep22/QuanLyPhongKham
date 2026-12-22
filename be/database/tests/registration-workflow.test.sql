SET NOCOUNT ON;
SET XACT_ABORT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET ARITHABORT ON;
SET NUMERIC_ROUNDABORT OFF;

BEGIN TRY
    BEGIN TRANSACTION;
    DECLARE @suffix varchar(36)=CONVERT(varchar(36),NEWID()),@branch_id bigint,
            @category_id bigint=(SELECT service_category_id FROM dbo.service_categories WHERE category_code='CONSULTATION'),
            @specialty_id bigint=(SELECT specialty_id FROM dbo.specialties WHERE specialty_code='GENERAL');
    IF @category_id IS NULL OR @specialty_id IS NULL THROW 55850,N'Thiếu seed dịch vụ khám.',1;
    DECLARE @timezone sysname;
    SELECT TOP(1) @timezone=name FROM sys.time_zone_info
    WHERE DATEPART(HOUR,DATEADD(MINUTE,
        (CASE LEFT(current_utc_offset,1) WHEN '-' THEN -1 ELSE 1 END)*
        (CONVERT(int,SUBSTRING(current_utc_offset,2,2))*60+CONVERT(int,SUBSTRING(current_utc_offset,5,2))),
        SYSUTCDATETIME())) BETWEEN 9 AND 10;
    IF @timezone IS NULL THROW 55851,N'Không tìm được múi giờ phù hợp cho demo.',1;
    INSERT dbo.branches(branch_code,branch_name,address_line,timezone_name,
        check_in_early_minutes,check_in_late_minutes,walk_in_max_wait_minutes)
    VALUES(CONCAT('RG',LEFT(@suffix,16)),N'Chi nhánh demo đăng ký',N'Dữ liệu kiểm thử',@timezone,120,180,45);
    SET @branch_id=SCOPE_IDENTITY();
    DECLARE @branch_public_id uniqueidentifier=(SELECT public_id FROM dbo.branches WHERE branch_id=@branch_id),
            @business_date date;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    INSERT dbo.users(username,password_hash,display_name,status)
    VALUES(CONCAT(N'reg-admin-',@suffix),REPLICATE('x',60),N'Nhân viên demo','ACTIVE');
    DECLARE @admin_id bigint=SCOPE_IDENTITY();
    INSERT dbo.user_roles(user_id,role_id,branch_id,granted_by_user_id)
    SELECT @admin_id,role_id,NULL,@admin_id FROM dbo.roles WHERE role_code='ADMIN';
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;
    EXEC sys.sp_set_session_context @key=N'branch_id',@value=@branch_id;

    DECLARE @room_id bigint,@room_public_id uniqueidentifier,
            @room_code varchar(30)=CONCAT('RG',LEFT(@suffix,20)),
            @service_code varchar(30)=CONCAT('RG',LEFT(@suffix,20));
    EXEC dbo.sp_create_room @actor_user_id=@admin_id,@branch_id=@branch_id,
        @room_code=@room_code,@room_name=N'Phòng khám đa bác sĩ',
        @room_type='CONSULTATION',@capacity=2,@room_id=@room_id OUTPUT;
    SELECT @room_public_id=public_id FROM dbo.rooms WHERE room_id=@room_id;
    DECLARE @service_id bigint,@service_public_id uniqueidentifier,@price_id bigint;
    EXEC dbo.sp_create_service @actor_user_id=@admin_id,@branch_id=NULL,
        @service_category_id=@category_id,@specialty_id=@specialty_id,
        @service_code=@service_code,@service_name=N'Khám tổng quát demo',
        @service_type='CONSULTATION',@default_duration_min=5,@current_price=200000,
        @requires_doctor=1,@service_id=@service_id OUTPUT;
    SELECT @service_public_id=public_id FROM dbo.services WHERE service_id=@service_id;
    EXEC dbo.sp_set_branch_service_price @actor_user_id=@admin_id,@branch_id=@branch_id,
        @service_id=@service_id,@price_amount=200000,@effective_from=@business_date,
        @is_available=1,@service_branch_price_id=@price_id OUTPUT;

    DECLARE @weekday tinyint=((DATEDIFF(DAY,CONVERT(date,'19000101'),@business_date)%7)+1),
            @doctor1 bigint,@doctor2 bigint,@doctor_user1 bigint,@doctor_user2 bigint,
            @employee_id bigint,@doctor_public1 uniqueidentifier,@doctor_public2 uniqueidentifier,
            @schedule1 bigint,@schedule2 bigint,@schedule_public uniqueidentifier,
            @license_expiry date=DATEADD(YEAR,1,@business_date),
            @doctor_username1 nvarchar(80)=CONCAT(N'reg-doctor-1-',@suffix),
            @doctor_username2 nvarchar(80)=CONCAT(N'reg-doctor-2-',@suffix),
            @doctor_code1 varchar(30)=CONCAT('R1',LEFT(@suffix,20)),
            @doctor_code2 varchar(30)=CONCAT('R2',LEFT(@suffix,20)),
            @license1 nvarchar(100)=CONCAT(N'R1-',@suffix),
            @license2 nvarchar(100)=CONCAT(N'R2-',@suffix),
            @password_hash varchar(255)=REPLICATE('x',60);
    EXEC dbo.sp_create_staff_account @actor_user_id=@admin_id,@branch_id=@branch_id,
        @username=@doctor_username1,@password_hash=@password_hash,
        @employee_code=@doctor_code1,@employee_type='DOCTOR',
        @full_name=N'Bác sĩ An',@hire_date=@business_date,
        @medical_license_no=@license1,@license_issued_date=@business_date,
        @license_expiry_date=@license_expiry,@default_slot_minutes=5,@accepts_online_booking=1,
        @specialty_id=@specialty_id,@user_id=@doctor_user1 OUTPUT,
        @employee_id=@employee_id OUTPUT,@doctor_id=@doctor1 OUTPUT;
    EXEC dbo.sp_create_staff_account @actor_user_id=@admin_id,@branch_id=@branch_id,
        @username=@doctor_username2,@password_hash=@password_hash,
        @employee_code=@doctor_code2,@employee_type='DOCTOR',
        @full_name=N'Bác sĩ Bình',@hire_date=@business_date,
        @medical_license_no=@license2,@license_issued_date=@business_date,
        @license_expiry_date=@license_expiry,@default_slot_minutes=5,@accepts_online_booking=1,
        @specialty_id=@specialty_id,@user_id=@doctor_user2 OUTPUT,
        @employee_id=@employee_id OUTPUT,@doctor_id=@doctor2 OUTPUT;
    SELECT @doctor_public1=public_id FROM dbo.doctors WHERE doctor_id=@doctor1;
    SELECT @doctor_public2=public_id FROM dbo.doctors WHERE doctor_id=@doctor2;
    EXEC dbo.sp_assign_doctor_service @actor_user_id=@admin_id,@branch_id=@branch_id,
        @doctor_id=@doctor1,@service_id=@service_id,@custom_duration_min=5;
    EXEC dbo.sp_assign_doctor_service @actor_user_id=@admin_id,@branch_id=@branch_id,
        @doctor_id=@doctor2,@service_id=@service_id,@custom_duration_min=5;
    EXEC dbo.sp_create_doctor_working_schedule @actor_user_id=@admin_id,
        @doctor_id=@doctor1,@branch_id=@branch_id,@room_id=@room_id,@weekday_iso=@weekday,
        @local_start_time='00:00',@local_end_time='23:59',@slot_duration_min=5,
        @effective_from=@business_date,@effective_to=@business_date,
        @booking_horizon_days=1,@working_schedule_id=@schedule1 OUTPUT,
        @working_schedule_public_id=@schedule_public OUTPUT;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@doctor_user1;
    EXEC dbo.sp_clinic_decide_working_schedule @actor_user_id=@doctor_user1,
        @working_schedule_public_id=@schedule_public,@decision='CONFIRM';
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;
    EXEC dbo.sp_clinic_publish_working_schedule @actor_user_id=@admin_id,
        @working_schedule_public_id=@schedule_public;
    EXEC dbo.sp_create_doctor_working_schedule @actor_user_id=@admin_id,
        @doctor_id=@doctor2,@branch_id=@branch_id,@room_id=@room_id,@weekday_iso=@weekday,
        @local_start_time='00:00',@local_end_time='23:59',@slot_duration_min=5,
        @effective_from=@business_date,@effective_to=@business_date,
        @booking_horizon_days=1,@working_schedule_id=@schedule2 OUTPUT,
        @working_schedule_public_id=@schedule_public OUTPUT;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@doctor_user2;
    EXEC dbo.sp_clinic_decide_working_schedule @actor_user_id=@doctor_user2,
        @working_schedule_public_id=@schedule_public,@decision='CONFIRM';
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;
    EXEC dbo.sp_clinic_publish_working_schedule @actor_user_id=@admin_id,
        @working_schedule_public_id=@schedule_public;

    INSERT dbo.room_service_assignments(room_id,service_id) VALUES(@room_id,@service_id);
    INSERT dbo.room_doctor_coverage(room_id,doctor_id) VALUES(@room_id,@doctor2);

    DECLARE @start_utc datetime2(3)=DATEADD(MINUTE,3,SYSUTCDATETIME()),
            @end_utc datetime2(3),@local_start datetime2(3),@local_end datetime2(3);
    SET @end_utc=DATEADD(MINUTE,5,@start_utc);
    SELECT @local_start=CONVERT(datetime2(3),(@start_utc AT TIME ZONE 'UTC') AT TIME ZONE @timezone),
           @local_end=CONVERT(datetime2(3),(@end_utc AT TIME ZONE 'UTC') AT TIME ZONE @timezone);
    INSERT dbo.appointment_slots(working_schedule_id,doctor_id,branch_id,room_id,
        service_date_local,start_time_local,end_time_local,starts_at_utc,ends_at_utc,
        booking_opens_at_utc,booking_closes_at_utc,status)
    VALUES(@schedule1,@doctor1,@branch_id,@room_id,@business_date,
        CONVERT(time(0),@local_start),CONVERT(time(0),@local_end),
        @start_utc,@end_utc,DATEADD(DAY,-1,@start_utc),DATEADD(MINUTE,-1,@start_utc),'OPEN');
    DECLARE @online_slot bigint=SCOPE_IDENTITY();
    INSERT dbo.appointment_slots(working_schedule_id,doctor_id,branch_id,room_id,
        service_date_local,start_time_local,end_time_local,starts_at_utc,ends_at_utc,
        booking_opens_at_utc,booking_closes_at_utc,status)
    VALUES(@schedule2,@doctor2,@branch_id,@room_id,@business_date,
        CONVERT(time(0),@local_start),CONVERT(time(0),@local_end),
        @start_utc,@end_utc,DATEADD(DAY,-1,@start_utc),DATEADD(MINUTE,-1,@start_utc),'OPEN');

    DECLARE @last4 varchar(4)=RIGHT('0000'+CONVERT(varchar(10),ABS(CHECKSUM(NEWID()))%10000),4);
    INSERT dbo.patients(patient_code,registration_branch_id,full_name,date_of_birth,gender,
        national_id,status,created_by_user_id)
    VALUES(CONCAT('R1',LEFT(@suffix,20)),@branch_id,N'Nguyễn Minh An','1990-01-01','OTHER',
        CONCAT('07900000',@last4),'ACTIVE',@admin_id);
    DECLARE @patient1 bigint=SCOPE_IDENTITY(),@patient_public1 uniqueidentifier;
    SELECT @patient_public1=public_id FROM dbo.patients WHERE patient_id=@patient1;
    INSERT dbo.patients(patient_code,registration_branch_id,full_name,date_of_birth,gender,status,created_by_user_id)
    VALUES(CONCAT('R2',LEFT(@suffix,20)),@branch_id,N'Trần Thu Hà','1988-02-02','FEMALE','ACTIVE',@admin_id);
    DECLARE @patient2 bigint=SCOPE_IDENTITY(),@patient_public2 uniqueidentifier;
    SELECT @patient_public2=public_id FROM dbo.patients WHERE patient_id=@patient2;
    INSERT dbo.appointments(appointment_code,branch_id,slot_id,patient_id,doctor_id,service_id,
        booking_channel,status,scheduled_start_utc,scheduled_end_utc,booked_by_user_id,
        confirmed_by_user_id,confirmed_at_utc,occupies_slot)
    VALUES(CONCAT('LH-RG',LEFT(@suffix,20)),@branch_id,@online_slot,@patient1,@doctor1,@service_id,
        'ONLINE','CONFIRMED',@start_utc,@end_utc,@admin_id,@admin_id,SYSUTCDATETIME(),1);
    DECLARE @appointment_public_id uniqueidentifier=(SELECT public_id FROM dbo.appointments
        WHERE appointment_id=SCOPE_IDENTITY());

    DECLARE @arrival1 uniqueidentifier,@arrival2 uniqueidentifier,@called uniqueidentifier,
            @number1 varchar(20),@number2 varchar(20),@called_number varchar(20),
            @issue_key uniqueidentifier=NEWID(),@encounter1 uniqueidentifier,@encounter2 uniqueidentifier,
            @ticket1 uniqueidentifier,@ticket2 uniqueidentifier,@payment1 uniqueidentifier,@payment2 uniqueidentifier,
            @amount decimal(19,2),@walk_issue_key uniqueidentifier=NEWID();
    EXEC dbo.sp_clinic_issue_arrival @actor_user_id=@admin_id,@branch_public_id=@branch_public_id,
        @appointment_public_id=@appointment_public_id,@identity_last4=@last4,
        @idempotency_key=@issue_key,@arrival_public_id=@arrival1 OUTPUT,@display_number=@number1 OUTPUT;
    EXEC dbo.sp_clinic_issue_arrival @actor_user_id=@admin_id,@branch_public_id=@branch_public_id,
        @idempotency_key=@walk_issue_key,
        @arrival_public_id=@arrival2 OUTPUT,@display_number=@number2 OUTPUT;
    IF @number1<>'H0001' OR @number2<>'D0001' THROW 55852,N'Hai quầy chưa có dãy số riêng.',1;
    IF NOT EXISTS (SELECT 1 FROM dbo.reception_arrivals WHERE public_id=@arrival2 AND display_name=N''
        AND identity_last4 IS NULL AND patient_id IS NULL AND status='WAITING')
        THROW 55873,N'Phát số trực tiếp phải đưa vào hàng chờ trước khi nhập hồ sơ.',1;
    EXEC dbo.sp_clinic_issue_arrival @actor_user_id=@admin_id,@branch_public_id=@branch_public_id,
        @idempotency_key=@walk_issue_key,@arrival_public_id=@called OUTPUT,@display_number=@called_number OUTPUT;
    IF @called<>@arrival2 OR @called_number<>@number2 THROW 55874,N'Thử lại đã cấp trùng số trực tiếp.',1;
    EXEC dbo.sp_clinic_call_next_arrival @actor_user_id=@admin_id,@branch_public_id=@branch_public_id,
        @arrival_channel='ONLINE',
        @arrival_public_id=@called OUTPUT,@display_number=@called_number OUTPUT;
    IF @called<>@arrival1 THROW 55853,N'Quầy online gọi sai hàng.',1;
    DECLARE @register_key1 uniqueidentifier=NEWID(),@register_key2 uniqueidentifier=NEWID();
    EXEC dbo.sp_clinic_register_arrival @actor_user_id=@admin_id,@arrival_public_id=@arrival1,
        @patient_public_id=@patient_public1,@payment_method='CASH',@idempotency_key=@register_key1,
        @encounter_public_id=@encounter1 OUTPUT,@queue_ticket_public_id=@ticket1 OUTPUT,
        @payment_public_id=@payment1 OUTPUT,@display_number=@called_number OUTPUT,@payment_amount=@amount OUTPUT;
    IF @called_number<>@number1 OR @amount<>200000 OR @payment1 IS NULL
        THROW 55854,N'Online chưa tạo hồ sơ, giữ số và thu phí khám.',1;
    EXEC dbo.sp_clinic_issue_arrival @actor_user_id=@admin_id,@branch_public_id=@branch_public_id,
        @appointment_public_id=@appointment_public_id,@identity_last4=@last4,
        @idempotency_key=@issue_key,@arrival_public_id=@called OUTPUT,@display_number=@called_number OUTPUT;
    IF @called<>@arrival1 OR @called_number<>@number1 THROW 55855,N'Retry phát số online không idempotent.',1;
    EXEC dbo.sp_clinic_call_next_arrival @actor_user_id=@admin_id,@branch_public_id=@branch_public_id,
        @arrival_channel='DIRECT',
        @arrival_public_id=@called OUTPUT,@display_number=@called_number OUTPUT;
    IF @called<>@arrival2 THROW 55856,N'Gọi số trực tiếp không đúng.',1;
    EXEC dbo.sp_clinic_register_arrival @actor_user_id=@admin_id,@arrival_public_id=@arrival2,
        @patient_public_id=@patient_public2,@doctor_public_id=@doctor_public2,
        @room_public_id=@room_public_id,@service_public_id=@service_public_id,
        @payment_method='CASH',@idempotency_key=@register_key2,
        @encounter_public_id=@encounter2 OUTPUT,@queue_ticket_public_id=@ticket2 OUTPUT,
        @payment_public_id=@payment2 OUTPUT,@display_number=@called_number OUTPUT,@payment_amount=@amount OUTPUT;
    IF @called_number<>@number2 OR @amount<>200000 OR @payment2 IS NULL
        THROW 55857,N'Trực tiếp chưa tạo hồ sơ, giữ số và thu phí khám.',1;
    IF NOT EXISTS (SELECT 1 FROM dbo.reception_arrivals ra JOIN dbo.patients p ON p.patient_id=ra.patient_id
        WHERE ra.public_id=@arrival2 AND p.public_id=@patient_public2 AND ra.status='REGISTERED')
        THROW 55875,N'Số trực tiếp chưa liên kết với hồ sơ đã chọn tại quầy tiếp nhận.',1;
    DECLARE @arrival3 uniqueidentifier,@arrival4 uniqueidentifier,@arrival5 uniqueidentifier,
        @number3 varchar(20),@number4 varchar(20),@number5 varchar(20),
        @issue_key3 uniqueidentifier=NEWID(),@issue_key4 uniqueidentifier=NEWID(),@issue_key5 uniqueidentifier=NEWID();
    EXEC dbo.sp_clinic_issue_arrival @actor_user_id=@admin_id,@branch_public_id=@branch_public_id,
        @display_name=N'Người đến thứ ba',@idempotency_key=@issue_key3,
        @arrival_public_id=@arrival3 OUTPUT,@display_number=@number3 OUTPUT;
    EXEC dbo.sp_clinic_issue_arrival @actor_user_id=@admin_id,@branch_public_id=@branch_public_id,
        @display_name=N'Người đến thứ tư',@idempotency_key=@issue_key4,
        @arrival_public_id=@arrival4 OUTPUT,@display_number=@number4 OUTPUT;
    IF @number3<>'D0002' OR @number4<>'D0003' THROW 55865,N'Dãy số trực tiếp không tăng độc lập.',1;
    EXEC dbo.sp_clinic_call_next_arrival @actor_user_id=@admin_id,@branch_public_id=@branch_public_id,
        @arrival_channel='DIRECT',@arrival_public_id=@called OUTPUT,@display_number=@called_number OUTPUT;
    IF @called<>@arrival3 THROW 55866,N'Không gọi đúng lượt đầu hàng.',1;
    EXEC dbo.sp_clinic_recall_arrival @actor_user_id=@admin_id,@arrival_public_id=@arrival3;
    IF (SELECT call_count FROM dbo.reception_arrivals WHERE public_id=@arrival3)<>2
        THROW 55867,N'Không ghi nhận số lần gọi lại.',1;
    EXEC dbo.sp_clinic_defer_arrival @actor_user_id=@admin_id,@arrival_public_id=@arrival3;
    EXEC dbo.sp_clinic_issue_arrival @actor_user_id=@admin_id,@branch_public_id=@branch_public_id,
        @display_name=N'Người đến sau lượt vắng',@idempotency_key=@issue_key5,
        @arrival_public_id=@arrival5 OUTPUT,@display_number=@number5 OUTPUT;
    IF @number5<>'D0004' THROW 55871,N'Số mới sau khi đưa lượt vắng xuống cuối không đúng.',1;
    EXEC dbo.sp_clinic_call_next_arrival @actor_user_id=@admin_id,@branch_public_id=@branch_public_id,
        @arrival_channel='DIRECT',@arrival_public_id=@called OUTPUT,@display_number=@called_number OUTPUT;
    IF @called<>@arrival4 THROW 55868,N'Lượt vắng không xuống cuối hàng.',1;
    EXEC dbo.sp_clinic_cancel_arrival @actor_user_id=@admin_id,@arrival_public_id=@arrival4,
        @reason=N'Hủy số thử nghiệm sau khi kiểm tra thứ tự.';
    EXEC dbo.sp_clinic_call_next_arrival @actor_user_id=@admin_id,@branch_public_id=@branch_public_id,
        @arrival_channel='DIRECT',@arrival_public_id=@called OUTPUT,@display_number=@called_number OUTPUT;
    IF @called<>@arrival3 THROW 55869,N'Lượt vắng không quay lại đúng hàng.',1;
    EXEC dbo.sp_clinic_cancel_arrival @actor_user_id=@admin_id,@arrival_public_id=@arrival3,
        @reason=N'Hủy số thử nghiệm sau khi kiểm tra gọi lại.';
    EXEC dbo.sp_clinic_call_next_arrival @actor_user_id=@admin_id,@branch_public_id=@branch_public_id,
        @arrival_channel='DIRECT',@arrival_public_id=@called OUTPUT,@display_number=@called_number OUTPUT;
    IF @called<>@arrival5 THROW 55872,N'Người đến mới không ở cuối hàng.',1;
    EXEC dbo.sp_clinic_cancel_arrival @actor_user_id=@admin_id,@arrival_public_id=@arrival5,
        @reason=N'Hủy số thử nghiệm sau khi kiểm tra người đến mới.';
    IF (SELECT COUNT(*) FROM dbo.registration_prepayments rp
        JOIN dbo.payments p ON p.payment_id=rp.payment_id AND p.status='SUCCEEDED'
        WHERE rp.encounter_id IN ((SELECT encounter_id FROM dbo.encounters WHERE public_id=@encounter1),
                                 (SELECT encounter_id FROM dbo.encounters WHERE public_id=@encounter2)))<>2
        THROW 55858,N'Hai khoản thu không được lưu cùng lượt khám.',1;
    IF (SELECT COUNT(*) FROM dbo.encounters WHERE public_id IN(@encounter1,@encounter2)
        AND room_id=@room_id AND status='WAITING')<>2
        THROW 55859,N'Hai bác sĩ không được phân vào cùng phòng sức chứa 2.',1;
    DECLARE @called_ticket uniqueidentifier,@called_encounter uniqueidentifier;
    EXEC dbo.sp_clinic_call_next_queue_ticket @actor_user_id=@admin_id,
        @branch_public_id=@branch_public_id,@queue_type='GENERAL',
        @queue_ticket_public_id=@called_ticket OUTPUT,@encounter_public_id=@called_encounter OUTPUT,
        @display_number=@called_number OUTPUT;
    IF @called_ticket<>@ticket1 THROW 55860,N'Không gọi được số online vào phòng khám.',1;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@doctor_user1;
    DECLARE @encounter_id1 bigint=(SELECT encounter_id FROM dbo.encounters WHERE public_id=@encounter1);
    EXEC dbo.sp_start_encounter @actor_user_id=@doctor_user1,@encounter_id=@encounter_id1,@room_id=@room_id;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;
    EXEC dbo.sp_clinic_call_next_queue_ticket @actor_user_id=@admin_id,
        @branch_public_id=@branch_public_id,@queue_type='GENERAL',
        @queue_ticket_public_id=@called_ticket OUTPUT,@encounter_public_id=@called_encounter OUTPUT,
        @display_number=@called_number OUTPUT;
    IF @called_ticket<>@ticket2 THROW 55861,N'Không gọi được số trực tiếp vào phòng khám.',1;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@doctor_user2;
    DECLARE @encounter_id2 bigint=(SELECT encounter_id FROM dbo.encounters WHERE public_id=@encounter2);
    EXEC dbo.sp_start_encounter @actor_user_id=@doctor_user2,@encounter_id=@encounter_id2,@room_id=@room_id;
    IF (SELECT COUNT(*) FROM dbo.encounters WHERE room_id=@room_id AND is_in_progress=1)<>2
        THROW 55862,N'Phòng sức chứa 2 không phục vụ đồng thời hai bác sĩ.',1;
    DECLARE @diagnosis_id bigint,@invoice_id bigint;
    EXEC dbo.sp_add_encounter_diagnosis @actor_user_id=@doctor_user2,
        @encounter_id=@encounter_id2,@diagnosis_code='Z00.0',
        @diagnosis_name=N'Khám tổng quát demo',@is_primary=1,
        @encounter_diagnosis_id=@diagnosis_id OUTPUT;
    EXEC dbo.sp_complete_encounter @actor_user_id=@doctor_user2,@encounter_id=@encounter_id2;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@doctor_user1;
    EXEC dbo.sp_add_encounter_diagnosis @actor_user_id=@doctor_user1,
        @encounter_id=@encounter_id1,@diagnosis_code='Z00.0',
        @diagnosis_name=N'Khám tổng quát demo',@is_primary=1,
        @encounter_diagnosis_id=@diagnosis_id OUTPUT;
    EXEC dbo.sp_complete_encounter @actor_user_id=@doctor_user1,@encounter_id=@encounter_id1;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;
    EXEC dbo.sp_create_invoice @actor_user_id=@admin_id,@encounter_id=@encounter_id1,
        @invoice_id=@invoice_id OUTPUT;
    EXEC dbo.sp_issue_invoice @actor_user_id=@admin_id,@invoice_id=@invoice_id;
    IF NOT EXISTS (SELECT 1 FROM dbo.invoices i
        JOIN dbo.registration_prepayments rp ON rp.applied_invoice_id=i.invoice_id
        JOIN dbo.payment_allocations pa ON pa.invoice_id=i.invoice_id AND pa.payment_id=rp.payment_id
        WHERE i.invoice_id=@invoice_id AND i.status='PAID' AND i.patient_payable_amount=200000
          AND pa.allocated_amount=200000)
        THROW 55863,N'Tiền khám đã thu không được đối trừ trên hóa đơn.',1;

    SELECT ra.display_number AS arrival_number,CASE WHEN ra.appointment_id IS NULL THEN 'WALK_IN' ELSE 'ONLINE' END AS channel,
        patient.full_name AS demo_patient,e.encounter_code,emp.full_name AS doctor,r.room_name,
        qt.display_number AS exam_number,p.payment_number,p.amount AS paid_vnd
    FROM dbo.reception_arrivals ra JOIN dbo.encounters e ON e.encounter_id=ra.encounter_id
    JOIN dbo.patients patient ON patient.patient_id=ra.patient_id
    JOIN dbo.queue_tickets qt ON qt.encounter_id=e.encounter_id
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    JOIN dbo.rooms r ON r.room_id=e.room_id
    JOIN dbo.registration_prepayments rp ON rp.arrival_id=ra.arrival_id
    JOIN dbo.payments p ON p.payment_id=rp.payment_id
    WHERE ra.public_id IN(@arrival1,@arrival2) ORDER BY ra.queue_number;
    DECLARE @refund_key uniqueidentifier=NEWID(),@refund_public_id uniqueidentifier,
            @refund_retry uniqueidentifier;
    EXEC dbo.sp_clinic_refund_registration @actor_user_id=@admin_id,
        @arrival_public_id=@arrival2,@amount=200000,@refund_method='CASH',
        @reason=N'Hoàn tiền demo trước khi phát hành hóa đơn.',
        @idempotency_key=@refund_key,@refund_public_id=@refund_public_id OUTPUT;
    EXEC dbo.sp_clinic_refund_registration @actor_user_id=@admin_id,
        @arrival_public_id=@arrival2,@amount=200000,@refund_method='CASH',
        @reason=N'Hoàn tiền demo trước khi phát hành hóa đơn.',
        @idempotency_key=@refund_key,@refund_public_id=@refund_retry OUTPUT;
    IF @refund_public_id<>@refund_retry OR
       (SELECT COUNT(*) FROM dbo.registration_refunds rr
        JOIN dbo.payment_refunds pr ON pr.payment_refund_id=rr.payment_refund_id
        WHERE pr.public_id=@refund_public_id AND pr.status='SUCCEEDED')<>1
        THROW 55864,N'Hoàn tiền không idempotent hoặc tạo chứng từ trùng.',1;
    ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=NULL;
    EXEC sys.sp_set_session_context @key=N'branch_id',@value=NULL;
    SELECT 'PASS' AS registration_workflow_test;
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=NULL;
    EXEC sys.sp_set_session_context @key=N'branch_id',@value=NULL;
    THROW;
END CATCH;
