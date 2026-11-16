/*
  Dữ liệu thử giao diện đơn thuốc tại chi nhánh MAIN.
  Một bệnh nhân giả, một lượt khám đang mở của doctor.demo, ba đơn có 3/5/6 thuốc.
  Đơn 01 được phát hành để thử nút In đơn thuốc; hai đơn còn DRAFT để thử Thêm thuốc.
  Tên hoạt chất lấy từ danh mục D26 hiện có. Liều và cách dùng chỉ để kiểm tra
  hiển thị, không phải phác đồ; không dùng các đơn này để điều trị hay cấp phát.
  Chạy lại an toàn: nhận diện theo mã bệnh nhân, lượt khám và clinical_notes.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET ARITHABORT ON;
SET NUMERIC_ROUNDABORT OFF;

IF DB_NAME() <> N'PrivateClinicManagement'
    THROW 54200, N'Chỉ chạy dữ liệu thử trên PrivateClinicManagement.', 1;

DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE branch_code='MAIN');
DECLARE @doctor_user_id bigint=(SELECT user_id FROM dbo.users WHERE username='doctor.demo' AND status='ACTIVE');
DECLARE @doctor_id bigint=(SELECT d.doctor_id FROM dbo.doctors d
    JOIN dbo.employees e ON e.employee_id=d.employee_id WHERE e.user_id=@doctor_user_id);
IF @branch_id IS NULL OR @doctor_user_id IS NULL OR @doctor_id IS NULL
    THROW 54201, N'Cần chi nhánh MAIN và tài khoản doctor.demo.', 1;
IF EXISTS (SELECT 1 FROM dbo.encounters WHERE attending_doctor_id=@doctor_id
           AND is_in_progress=1 AND encounter_code<>'DEMO-MULTI-RX-ENC')
    THROW 54202, N'doctor.demo đang có lượt khám khác; kết thúc lượt đó trước khi nạp dữ liệu thử.', 1;

DECLARE @items TABLE (case_no int, sort_order smallint, medicine_code varchar(30), PRIMARY KEY(case_no,sort_order));
INSERT @items VALUES
    (1,1,'D26-MED-01'),(1,2,'D26-MED-11'),(1,3,'D26-MED-17'),
    (2,1,'D26-MED-09'),(2,2,'D26-MED-06'),(2,3,'D26-MED-07'),
    (2,4,'D26-MED-08'),(2,5,'D26-MED-31'),
    (3,1,'D26-MED-13'),(3,2,'D26-MED-14'),(3,3,'D26-MED-15'),
    (3,4,'D26-MED-12'),(3,5,'D26-MED-02'),(3,6,'D26-MED-27');
IF EXISTS (SELECT 1 FROM @items i LEFT JOIN dbo.medicines m ON m.medicine_code=i.medicine_code
           WHERE m.medicine_id IS NULL OR m.is_active=0)
    THROW 54203, N'Cần nạp clinic-showcase-data.sql để có danh mục thuốc D26.', 1;

BEGIN TRY
    BEGIN TRANSACTION;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@doctor_user_id;

    IF NOT EXISTS (SELECT 1 FROM dbo.patients WHERE patient_code='DEMO-RX-PAT')
        INSERT dbo.patients(patient_code,registration_branch_id,full_name,date_of_birth,gender,created_by_user_id)
        VALUES('DEMO-RX-PAT',@branch_id,N'Bệnh nhân THỬ ĐƠN THUỐC','1990-01-01','OTHER',@doctor_user_id);
    DECLARE @patient_id bigint=(SELECT patient_id FROM dbo.patients WHERE patient_code='DEMO-RX-PAT');

    IF NOT EXISTS (SELECT 1 FROM dbo.encounters WHERE encounter_code='DEMO-MULTI-RX-ENC')
        INSERT dbo.encounters(encounter_code,branch_id,patient_id,attending_doctor_id,
            encounter_source,status,arrived_at_utc,chief_complaint,clinical_assessment,created_by_user_id)
        VALUES('DEMO-MULTI-RX-ENC',@branch_id,@patient_id,@doctor_id,'WALK_IN','WAITING',
            SYSUTCDATETIME(),N'DỮ LIỆU THỬ — không phải lượt khám thật',
            N'Thử giao diện đơn nhiều thuốc; không có chẩn đoán điều trị',@doctor_user_id);
    UPDATE dbo.encounters SET status='IN_PROGRESS',started_at_utc=SYSUTCDATETIME(),is_in_progress=1
    WHERE encounter_code='DEMO-MULTI-RX-ENC' AND status='WAITING';
    DECLARE @encounter_public_id uniqueidentifier=(SELECT public_id FROM dbo.encounters
        WHERE encounter_code='DEMO-MULTI-RX-ENC' AND patient_id=@patient_id
          AND attending_doctor_id=@doctor_id AND status='IN_PROGRESS');
    IF @encounter_public_id IS NULL
        THROW 54204, N'Lượt khám thử không hợp lệ hoặc đã kết thúc.', 1;

    DECLARE @case_no int=1,@rx_public_id uniqueidentifier,@med_public_id uniqueidentifier,
        @item_public_id uniqueidentifier,@sort_order smallint,@medicine_code varchar(30),
        @marker nvarchar(50),@dose nvarchar(100),@usage nvarchar(1000);
    WHILE @case_no<=3
    BEGIN
        SET @marker=CONCAT(N'[DEMO-MULTI-RX-',RIGHT(CONCAT('0',@case_no),2),N']');
        SELECT @rx_public_id=public_id FROM dbo.prescriptions
        WHERE encounter_id=(SELECT encounter_id FROM dbo.encounters WHERE public_id=@encounter_public_id)
          AND LEFT(clinical_notes,LEN(@marker))=@marker AND status<>'CANCELLED';
        -- Đơn đã phát hành là bất biến: hủy đúng đơn mẫu cũ rồi tạo đơn mẫu thay thế.
        IF @case_no=1 AND @rx_public_id IS NOT NULL AND EXISTS
            (SELECT 1 FROM dbo.prescription_items pi JOIN dbo.prescriptions p
                ON p.prescription_id=pi.prescription_id
             WHERE p.public_id=@rx_public_id AND pi.dose=N'Dữ liệu thử')
        BEGIN
            EXEC dbo.sp_clinic_cancel_prescription @doctor_user_id,@rx_public_id,
                N'Thay đơn dữ liệu thử cũ để hiển thị liều và cách dùng';
            SET @rx_public_id=NULL;
        END;
        IF @rx_public_id IS NULL
            EXEC dbo.sp_clinic_create_prescription @doctor_user_id,@encounter_public_id,30,
                @marker,N'DỮ LIỆU THỬ — KHÔNG DÙNG ĐIỀU TRỊ, KHÔNG CẤP PHÁT',@rx_public_id OUTPUT;

        DECLARE med_cursor CURSOR LOCAL FAST_FORWARD FOR
            SELECT sort_order,medicine_code FROM @items WHERE case_no=@case_no ORDER BY sort_order;
        OPEN med_cursor;
        FETCH NEXT FROM med_cursor INTO @sort_order,@medicine_code;
        WHILE @@FETCH_STATUS=0
        BEGIN
            SELECT @med_public_id=public_id,
                @dose=CASE WHEN route=N'Đường hít' THEN N'1 nhát xịt'
                           WHEN route=N'Bôi ngoài da' THEN N'Bôi lớp mỏng'
                           WHEN base_unit=N'Gói' THEN N'1 gói' ELSE N'1 viên' END,
                @usage=CASE WHEN route=N'Đường hít' THEN N'Hít qua miệng'
                            WHEN route=N'Bôi ngoài da' THEN N'Bôi ngoài da'
                            ELSE N'Uống với nước' END
            FROM dbo.medicines WHERE medicine_code=@medicine_code;
            IF NOT EXISTS (SELECT 1 FROM dbo.prescription_items pi
                JOIN dbo.prescriptions p ON p.prescription_id=pi.prescription_id
                WHERE p.public_id=@rx_public_id AND pi.medicine_id=(SELECT medicine_id FROM dbo.medicines
                    WHERE medicine_code=@medicine_code))
                EXEC dbo.sp_clinic_add_prescription_item @doctor_user_id,@rx_public_id,@med_public_id,
                    1,@dose,N'Theo chỉ định bác sĩ',NULL,NULL,@usage,@sort_order,NULL,@item_public_id OUTPUT;
            -- Chỉ sửa các dòng nháp do phiên bản seed cũ tạo, không đụng dữ liệu bác sĩ đã nhập.
            UPDATE pi SET dose=@dose,frequency=N'Theo chỉ định bác sĩ',usage_instruction=@usage
            FROM dbo.prescription_items pi JOIN dbo.prescriptions p ON p.prescription_id=pi.prescription_id
            WHERE p.public_id=@rx_public_id AND p.status='DRAFT'
              AND pi.medicine_id=(SELECT medicine_id FROM dbo.medicines WHERE medicine_code=@medicine_code)
              AND pi.dose=N'Dữ liệu thử' AND pi.frequency=N'Không áp dụng'
              AND pi.usage_instruction=N'DỮ LIỆU THỬ — KHÔNG DÙNG ĐIỀU TRỊ';
            FETCH NEXT FROM med_cursor INTO @sort_order,@medicine_code;
        END;
        CLOSE med_cursor;
        DEALLOCATE med_cursor;

        IF @case_no=1
            EXEC dbo.sp_clinic_issue_prescription @doctor_user_id,@rx_public_id;
        SET @rx_public_id=NULL;
        SET @case_no+=1;
    END;

    IF EXISTS (SELECT 1 FROM (VALUES(1,3),(2,5),(3,6)) c(case_no,expected_count)
        OUTER APPLY (SELECT COUNT(*) actual_count FROM dbo.prescriptions p
            JOIN dbo.prescription_items pi ON pi.prescription_id=p.prescription_id
            WHERE p.encounter_id=(SELECT encounter_id FROM dbo.encounters WHERE public_id=@encounter_public_id)
              AND LEFT(p.clinical_notes,18)=CONCAT(N'[DEMO-MULTI-RX-',RIGHT(CONCAT('0',c.case_no),2),N']')
              AND p.status<>'CANCELLED') actual
        WHERE actual.actual_count<>c.expected_count)
        THROW 54205, N'Số dòng thuốc thử không đúng.', 1;

    COMMIT TRANSACTION;
    SELECT p.prescription_code,p.status,COUNT(pi.prescription_item_id) AS medicine_count,
        STRING_AGG(pi.medicine_name_snapshot,N', ') WITHIN GROUP (ORDER BY pi.sort_order) AS medicines
    FROM dbo.prescriptions p JOIN dbo.prescription_items pi ON pi.prescription_id=p.prescription_id
    WHERE p.encounter_id=(SELECT encounter_id FROM dbo.encounters WHERE encounter_code='DEMO-MULTI-RX-ENC')
      AND LEFT(p.clinical_notes,15)=N'[DEMO-MULTI-RX-' AND p.status<>'CANCELLED'
    GROUP BY p.prescription_code,p.status ORDER BY p.prescription_code;
END TRY
BEGIN CATCH
    IF CURSOR_STATUS('local','med_cursor')>=-1
    BEGIN
        IF CURSOR_STATUS('local','med_cursor')>=0 CLOSE med_cursor;
        DEALLOCATE med_cursor;
    END;
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
