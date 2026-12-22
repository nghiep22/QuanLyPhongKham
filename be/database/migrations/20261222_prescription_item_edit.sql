-- NV-10: sửa/xóa dòng thuốc khi đơn còn DRAFT, đối chiếu phiên bản và kiểm tra lại dị ứng.
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_update_prescription_item
    @actor_user_id bigint,@prescription_public_id uniqueidentifier,@item_public_id uniqueidentifier,
    @expected_version binary(8),@medicine_public_id uniqueidentifier,
    @prescribed_quantity decimal(18,3),@dose nvarchar(100),@frequency nvarchar(100),
    @duration_days smallint=NULL,@timing_instruction nvarchar(200)=NULL,
    @usage_instruction nvarchar(1000),@sort_order smallint=NULL,
    @allergy_override_reason nvarchar(500)=NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @prescription_id bigint,@branch_id bigint,@patient_id bigint,@status varchar(30),@doctor_user_id bigint,
            @id bigint,@current_version binary(8),@medicine_id bigint,@allergen nvarchar(200),
            @before nvarchar(max),@after nvarchar(max),@entity_id varchar(100)=CONVERT(varchar(36),@item_public_id);
    IF @prescribed_quantity IS NULL OR @prescribed_quantity<=0 OR NULLIF(TRIM(@dose),N'') IS NULL
       OR NULLIF(TRIM(@frequency),N'') IS NULL OR NULLIF(TRIM(@usage_instruction),N'') IS NULL
        THROW 53909,N'Dòng kê thuốc không hợp lệ.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        SELECT @prescription_id=p.prescription_id,@branch_id=p.branch_id,@patient_id=p.patient_id,
               @status=p.status,@doctor_user_id=emp.user_id
        FROM dbo.prescriptions p WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.doctors d ON d.doctor_id=p.doctor_id
        JOIN dbo.employees emp ON emp.employee_id=d.employee_id
        WHERE p.public_id=@prescription_public_id;
        IF @prescription_id IS NULL THROW 53903,N'Đơn thuốc không tồn tại.',1;
        EXEC dbo.sp_assert_permission @actor_user_id,'PRESCRIPTIONS_WRITE',@branch_id;
        IF @doctor_user_id IS NULL OR @doctor_user_id<>@actor_user_id
            THROW 53303,N'Chỉ bác sĩ kê đơn được sửa thuốc trong đơn.',1;
        IF @status<>'DRAFT' THROW 53304,N'Đơn thuốc không ở trạng thái DRAFT.',1;
        SELECT @id=prescription_item_id,@current_version=row_ver
        FROM dbo.prescription_items WITH (UPDLOCK,HOLDLOCK)
        WHERE public_id=@item_public_id AND prescription_id=@prescription_id;
        IF @id IS NULL THROW 54140,N'Dòng thuốc không còn trong đơn.',1;
        IF @expected_version IS NULL OR @current_version<>@expected_version
            THROW 54141,N'Dòng thuốc đã thay đổi sau khi mở.',1;
        SELECT @medicine_id=medicine_id FROM dbo.medicines WHERE public_id=@medicine_public_id AND is_active=1;
        IF @medicine_id IS NULL THROW 53305,N'Thuốc không tồn tại hoặc đã ngừng.',1;

        -- Luôn kiểm tra lại dị ứng, kể cả khi giữ nguyên thuốc: dị ứng có thể vừa được ghi nhận.
        SELECT TOP(1) @allergen=a.canonical_name
        FROM dbo.medicine_allergens ma
        JOIN dbo.allergens a ON a.allergen_id=ma.allergen_id AND a.is_active=1
        JOIN dbo.patient_allergies pa ON pa.patient_id IN
          (SELECT patient_id FROM dbo.v_patient_identity_members WHERE canonical_patient_id=
            (SELECT canonical_patient_id FROM dbo.v_patient_identity_members WHERE patient_id=@patient_id))
          AND pa.is_active=1
          AND pa.allergy_type='DRUG'
          AND (pa.allergen_id=a.allergen_id OR (pa.allergen_id IS NULL AND TRIM(pa.allergen_name)=a.canonical_name))
        WHERE ma.medicine_id=@medicine_id AND ma.is_active=1
        ORDER BY CASE pa.severity WHEN 'SEVERE' THEN 0 WHEN 'MODERATE' THEN 1 WHEN 'MILD' THEN 2 ELSE 3 END,
          a.canonical_name;
        IF @allergen IS NOT NULL AND LEN(TRIM(COALESCE(@allergy_override_reason,N'')))<10
            THROW 53910,N'Cảnh báo dị ứng hoạt chất; cần quyền override và lý do tối thiểu 10 ký tự.',1;
        IF @allergen IS NOT NULL
            EXEC dbo.sp_assert_permission @actor_user_id,'PRESCRIPTIONS_ALLERGY_OVERRIDE',@branch_id;

        SET @before=(SELECT CONVERT(varchar(36),m.public_id) AS medicinePublicId,pi.medicine_name_snapshot AS medicineName,
            pi.strength_snapshot AS strength,pi.prescribed_quantity AS prescribedQuantity,pi.dose,pi.frequency,
            pi.duration_days AS durationDays,pi.timing_instruction AS timingInstruction,
            pi.usage_instruction AS usageInstruction,pi.allergy_override_reason AS allergyOverrideReason
            FROM dbo.prescription_items pi JOIN dbo.medicines m ON m.medicine_id=pi.medicine_id
            WHERE pi.prescription_item_id=@id FOR JSON PATH,INCLUDE_NULL_VALUES,WITHOUT_ARRAY_WRAPPER);
        UPDATE pi SET medicine_id=m.medicine_id,
               medicine_name_snapshot=CONCAT(m.generic_name,CASE WHEN m.brand_name IS NULL THEN N'' ELSE CONCAT(N' (',m.brand_name,N')') END),
               strength_snapshot=m.strength,dosage_form_snapshot=m.dosage_form,route_snapshot=m.route,
               prescribed_quantity=@prescribed_quantity,dose=@dose,frequency=@frequency,duration_days=@duration_days,
               timing_instruction=@timing_instruction,usage_instruction=@usage_instruction,
               sort_order=COALESCE(@sort_order,pi.sort_order),
               allergy_override_reason=CASE WHEN @allergen IS NOT NULL THEN TRIM(@allergy_override_reason) END,
               allergy_override_by_user_id=CASE WHEN @allergen IS NOT NULL THEN @actor_user_id END
        FROM dbo.prescription_items pi JOIN dbo.medicines m ON m.medicine_id=@medicine_id
        WHERE pi.prescription_item_id=@id;
        SET @after=(SELECT CONVERT(varchar(36),m.public_id) AS medicinePublicId,pi.medicine_name_snapshot AS medicineName,
            pi.strength_snapshot AS strength,pi.prescribed_quantity AS prescribedQuantity,pi.dose,pi.frequency,
            pi.duration_days AS durationDays,pi.timing_instruction AS timingInstruction,
            pi.usage_instruction AS usageInstruction,pi.allergy_override_reason AS allergyOverrideReason
            FROM dbo.prescription_items pi JOIN dbo.medicines m ON m.medicine_id=pi.medicine_id
            WHERE pi.prescription_item_id=@id FOR JSON PATH,INCLUDE_NULL_VALUES,WITHOUT_ARRAY_WRAPPER);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'PRESCRIPTION_ITEM_UPDATED',
             'PRESCRIPTION_ITEM',@entity_id,@before,@after;
        IF @allergen IS NOT NULL
        BEGIN
            DECLARE @audit_json nvarchar(max)=CONCAT(N'{"allergen":"',STRING_ESCAPE(@allergen,'json'),
                N'","reason":"',STRING_ESCAPE(@allergy_override_reason,'json'),N'"}');
            EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'PRESCRIPTION_ALLERGY_OVERRIDE',
                 'PRESCRIPTION_ITEM',@entity_id,NULL,@audit_json;
        END;
        COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_remove_prescription_item
    @actor_user_id bigint,@prescription_public_id uniqueidentifier,@item_public_id uniqueidentifier,
    @expected_version binary(8)
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @prescription_id bigint,@branch_id bigint,@patient_id bigint,@status varchar(30),@doctor_user_id bigint,
            @id bigint,@current_version binary(8),@before nvarchar(max),
            @entity_id varchar(100)=CONVERT(varchar(36),@item_public_id);
    BEGIN TRY
        BEGIN TRANSACTION;
        SELECT @prescription_id=p.prescription_id,@branch_id=p.branch_id,@patient_id=p.patient_id,
               @status=p.status,@doctor_user_id=emp.user_id
        FROM dbo.prescriptions p WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.doctors d ON d.doctor_id=p.doctor_id
        JOIN dbo.employees emp ON emp.employee_id=d.employee_id
        WHERE p.public_id=@prescription_public_id;
        IF @prescription_id IS NULL THROW 53903,N'Đơn thuốc không tồn tại.',1;
        EXEC dbo.sp_assert_permission @actor_user_id,'PRESCRIPTIONS_WRITE',@branch_id;
        IF @doctor_user_id IS NULL OR @doctor_user_id<>@actor_user_id
            THROW 53303,N'Chỉ bác sĩ kê đơn được xóa thuốc trong đơn.',1;
        IF @status<>'DRAFT' THROW 53304,N'Đơn thuốc không ở trạng thái DRAFT.',1;
        SELECT @id=prescription_item_id,@current_version=row_ver
        FROM dbo.prescription_items WITH (UPDLOCK,HOLDLOCK)
        WHERE public_id=@item_public_id AND prescription_id=@prescription_id;
        IF @id IS NULL THROW 54140,N'Dòng thuốc không còn trong đơn.',1;
        IF @expected_version IS NULL OR @current_version<>@expected_version
            THROW 54141,N'Dòng thuốc đã thay đổi sau khi mở.',1;
        SET @before=(SELECT CONVERT(varchar(36),m.public_id) AS medicinePublicId,pi.medicine_name_snapshot AS medicineName,
            pi.strength_snapshot AS strength,pi.prescribed_quantity AS prescribedQuantity,pi.dose,pi.frequency,
            pi.duration_days AS durationDays,pi.timing_instruction AS timingInstruction,
            pi.usage_instruction AS usageInstruction,pi.allergy_override_reason AS allergyOverrideReason
            FROM dbo.prescription_items pi JOIN dbo.medicines m ON m.medicine_id=pi.medicine_id
            WHERE pi.prescription_item_id=@id FOR JSON PATH,INCLUDE_NULL_VALUES,WITHOUT_ARRAY_WRAPPER);
        DELETE dbo.prescription_items WHERE prescription_item_id=@id;
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'PRESCRIPTION_ITEM_REMOVED',
             'PRESCRIPTION_ITEM',@entity_id,@before;
        COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_get_prescription
    @actor_user_id bigint,@prescription_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @prescription_id bigint,@branch_id bigint,@doctor_user_id bigint;
    SELECT @prescription_id=p.prescription_id,@branch_id=p.branch_id,@doctor_user_id=e.user_id
    FROM dbo.prescriptions p JOIN dbo.doctors d ON d.doctor_id=p.doctor_id
    JOIN dbo.employees e ON e.employee_id=d.employee_id WHERE p.public_id=@prescription_public_id;
    IF @prescription_id IS NULL THROW 53903,N'Đơn thuốc không tồn tại.',1;
    EXEC dbo.sp_assert_actor @actor_user_id;
    IF NOT EXISTS (SELECT 1 FROM dbo.v_clinic_principal_v1 q WHERE q.user_id=@actor_user_id
       AND (q.role_branch_id IS NULL OR q.role_branch_id=@branch_id)
       AND (q.permission_code='PHARMACY_DISPENSE' OR q.permission_code='INVENTORY_MANAGE'
            OR (q.permission_code='PRESCRIPTIONS_WRITE' AND @doctor_user_id=@actor_user_id)))
        THROW 51002,N'Không có quyền xem đơn thuốc này.',1;
    SELECT CONVERT(varchar(36),p.public_id) AS publicId,p.prescription_code AS code,p.status,
           CONVERT(varchar(36),e.public_id) AS encounterPublicId,CONVERT(varchar(36),pat.public_id) AS patientPublicId,
           pat.patient_code AS patientCode,pat.full_name AS patientName,
           pat.date_of_birth AS patientDateOfBirth,pat.gender AS patientGender,
           pat.phone AS patientPhone,pat.address_line AS patientAddressLine,
           pat.health_insurance_no AS patientHealthInsuranceNo,
           CONVERT(varchar(36),b.public_id) AS branchPublicId,b.branch_code AS branchCode,
           b.branch_name AS branchName,b.timezone_name AS timezoneName,
           b.medical_license_no AS branchMedicalLicenseNo,b.phone AS branchPhone,b.email AS branchEmail,
           b.address_line AS branchAddressLine,b.ward AS branchWard,b.district AS branchDistrict,
           b.province AS branchProvince,
           CONVERT(varchar(36),doc.public_id) AS prescriberPublicId,emp.full_name AS prescriberFullName,
           doc.medical_license_no AS prescriberMedicalLicenseNo,doc.academic_title AS prescriberAcademicTitle,
           p.issued_at_utc AS issuedAtUtc,p.valid_until AS validUntil,
           p.clinical_notes AS clinicalNotes,p.general_instructions AS generalInstructions,
           (SELECT COUNT(*) FROM dbo.prescription_items pi WHERE pi.prescription_id=p.prescription_id) AS itemCount
    FROM dbo.prescriptions p JOIN dbo.encounters e ON e.encounter_id=p.encounter_id
    JOIN dbo.patients pat ON pat.patient_id=p.patient_id
    JOIN dbo.branches b ON b.branch_id=p.branch_id
    JOIN dbo.doctors doc ON doc.doctor_id=p.doctor_id
    JOIN dbo.employees emp ON emp.employee_id=doc.employee_id
    WHERE p.prescription_id=@prescription_id;
    SELECT CONVERT(varchar(36),pi.public_id) AS publicId,CONVERT(varchar(36),m.public_id) AS medicinePublicId,
           pi.medicine_name_snapshot AS medicineName,pi.strength_snapshot AS strength,
           pi.dosage_form_snapshot AS dosageForm,pi.route_snapshot AS route,
           CONVERT(varchar(30),pi.prescribed_quantity) AS prescribedQuantity,
           CONVERT(varchar(30),pi.dispensed_quantity) AS dispensedQuantity,
           pi.dose,pi.frequency,pi.duration_days AS durationDays,
           pi.timing_instruction AS timingInstruction,pi.usage_instruction AS usageInstruction,
           pi.allergy_override_reason AS allergyOverrideReason,pi.row_ver AS rowVersion,
           JSON_QUERY(COALESCE((SELECT a.canonical_name AS allergenName
               FROM dbo.medicine_allergens ma JOIN dbo.allergens a ON a.allergen_id=ma.allergen_id
               WHERE ma.medicine_id=pi.medicine_id AND ma.is_active=1 AND a.is_active=1
               ORDER BY a.canonical_name FOR JSON PATH),N'[]')) AS allergensJson
    FROM dbo.prescription_items pi JOIN dbo.medicines m ON m.medicine_id=pi.medicine_id
    WHERE pi.prescription_id=@prescription_id ORDER BY pi.sort_order,pi.prescription_item_id;
    SELECT CONVERT(varchar(36),d.public_id) AS publicId,d.dispensation_code AS code,d.status,
           CONVERT(varchar(36),l.public_id) AS locationPublicId,d.opened_at_utc AS openedAtUtc,
           d.completed_at_utc AS completedAtUtc,d.handed_over_at_utc AS handedOverAtUtc
    FROM dbo.dispensations d JOIN dbo.inventory_locations l ON l.inventory_location_id=d.inventory_location_id
    WHERE d.prescription_id=@prescription_id ORDER BY d.opened_at_utc DESC;
    SELECT CONVERT(varchar(36),di.public_id) AS publicId,CONVERT(varchar(36),d.public_id) AS dispensationPublicId,
           CONVERT(varchar(36),pi.public_id) AS prescriptionItemPublicId,
           CONVERT(varchar(36),mb.public_id) AS batchPublicId,
           mb.batch_number AS batchNumber,CONVERT(varchar(30),di.quantity) AS quantity,
           CONVERT(varchar(30),di.unit_price_snapshot) AS unitPrice,
           di.dispensed_at_utc AS dispensedAtUtc,CONVERT(bit,CASE WHEN r.dispensation_item_id IS NULL THEN 0 ELSE 1 END) AS reversed,
           di.allergy_override_reason AS allergyOverrideReason,
           CONVERT(varchar(30),di.quantity-dbo.fn_net_dispensed_quantity(di.dispensation_item_id)) AS returnedQuantity
    FROM dbo.dispensation_items di JOIN dbo.dispensations d ON d.dispensation_id=di.dispensation_id
    JOIN dbo.prescription_items pi ON pi.prescription_item_id=di.prescription_item_id
    JOIN dbo.medicine_batches mb ON mb.medicine_batch_id=di.medicine_batch_id
    LEFT JOIN dbo.dispensation_item_reversals r ON r.dispensation_item_id=di.dispensation_item_id
    WHERE d.prescription_id=@prescription_id ORDER BY di.dispensed_at_utc DESC;
    SELECT a.allergen_name AS allergenName,a.severity,a.reaction
    FROM dbo.patient_allergies a
    JOIN dbo.v_patient_identity_members am ON am.patient_id=a.patient_id
    JOIN dbo.v_patient_identity_members pm ON pm.canonical_patient_id=am.canonical_patient_id
    JOIN dbo.prescriptions p ON p.patient_id=pm.patient_id
    WHERE p.prescription_id=@prescription_id AND a.is_active=1 AND a.allergy_type='DRUG';
    SELECT CONVERT(varchar(36),pi.public_id) AS prescriptionItemPublicId,
           CONVERT(varchar(36),m.public_id) AS medicinePublicId,
           pi.medicine_name_snapshot AS medicineName,a.canonical_name AS allergenName,
           pa.severity,pa.reaction,pi.allergy_override_reason AS prescribingOverrideReason
    FROM dbo.prescriptions p
    JOIN dbo.prescription_items pi ON pi.prescription_id=p.prescription_id
    JOIN dbo.medicines m ON m.medicine_id=pi.medicine_id
    JOIN dbo.medicine_allergens ma ON ma.medicine_id=m.medicine_id AND ma.is_active=1
    JOIN dbo.allergens a ON a.allergen_id=ma.allergen_id AND a.is_active=1
    JOIN dbo.v_patient_identity_members pm ON pm.patient_id=p.patient_id
    JOIN dbo.v_patient_identity_members am ON am.canonical_patient_id=pm.canonical_patient_id
    JOIN dbo.patient_allergies pa ON pa.patient_id=am.patient_id AND pa.is_active=1
      AND pa.allergy_type='DRUG'
      AND (pa.allergen_id=a.allergen_id OR (pa.allergen_id IS NULL AND TRIM(pa.allergen_name)=a.canonical_name))
    WHERE p.prescription_id=@prescription_id
    ORDER BY pi.sort_order,pi.prescription_item_id,
      CASE pa.severity WHEN 'SEVERE' THEN 0 WHEN 'MODERATE' THEN 1 WHEN 'MILD' THEN 2 ELSE 3 END,
      a.canonical_name;
END;
GO
GRANT EXECUTE ON dbo.sp_clinic_update_prescription_item TO clinic_api_executor;
GRANT EXECUTE ON dbo.sp_clinic_remove_prescription_item TO clinic_api_executor;
GO
