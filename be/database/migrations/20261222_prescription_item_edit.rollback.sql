-- Triển khai lại clinic-service và Admin Web bản cũ trước khi rollback: bản mới cần phiên bản của từng dòng thuốc.
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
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
           pi.allergy_override_reason AS allergyOverrideReason,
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
DROP PROCEDURE IF EXISTS dbo.sp_clinic_update_prescription_item;
DROP PROCEDURE IF EXISTS dbo.sp_clinic_remove_prescription_item;
GO
