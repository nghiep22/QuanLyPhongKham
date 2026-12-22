-- NV-09: hồ sơ đã công bố trả kèm đơn thuốc đã phát hành và số lượng đã giao.
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_get_patient_clinical_record
    @actor_user_id bigint,
    @patient_public_id uniqueidentifier,
    @encounter_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_actor @actor_user_id;
    DECLARE @encounter_id bigint;
    SELECT @encounter_id=e.encounter_id
    FROM dbo.encounters e
    JOIN dbo.patients p ON p.patient_id=e.patient_id
    JOIN dbo.v_patient_identity_members member ON member.patient_id=e.patient_id
    JOIN dbo.patients canonical ON canonical.patient_id=member.canonical_patient_id
      AND canonical.public_id=@patient_public_id AND canonical.status='ACTIVE'
    JOIN dbo.user_patient_access access_link ON access_link.patient_id=canonical.patient_id
    JOIN dbo.clinical_record_releases release_state ON release_state.encounter_id=e.encounter_id
    WHERE e.public_id=@encounter_public_id AND e.status='SIGNED'
      AND access_link.user_id=@actor_user_id AND access_link.status='ACTIVE'
      AND access_link.revoked_at_utc IS NULL
      AND EXISTS
      (
        SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id=ur.role_id
        WHERE ur.user_id=@actor_user_id AND ur.is_active=1 AND r.is_active=1 AND r.role_code='PATIENT'
          AND ur.valid_from_utc<=SYSUTCDATETIME()
          AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
    );
    IF @encounter_id IS NULL THROW 53806,N'Không tìm thấy hồ sơ lâm sàng đã công bố.',1;

    DECLARE @signature_schema varchar(30),@stored_signature_hash binary(32),
            @computed_signature_hash binary(32),@signature_is_verified bit;
    SELECT @signature_schema=canonical_schema_version,@stored_signature_hash=payload_sha256
    FROM dbo.encounter_signatures WHERE encounter_id=@encounter_id;
    EXEC dbo.sp_compute_encounter_signature_hash @encounter_id=@encounter_id,
        @canonical_schema_version=@signature_schema,@payload_sha256=@computed_signature_hash OUTPUT;
    SET @signature_is_verified=IIF(@computed_signature_hash=@stored_signature_hash,1,0);

    SELECT CONVERT(varchar(36),e.public_id) AS publicId,e.encounter_code AS code,
           e.arrived_at_utc AS arrivedAtUtc,e.completed_at_utc AS completedAtUtc,
           e.signed_at_utc AS signedAtUtc,release_state.released_at_utc AS releasedAtUtc,
           e.chief_complaint AS chiefComplaint,e.history_of_present_illness AS historyOfPresentIllness,
           e.physical_examination AS physicalExamination,e.clinical_assessment AS clinicalAssessment,
           e.treatment_plan AS treatmentPlan,e.follow_up_instructions AS followUpInstructions,
           e.follow_up_date AS followUpDate,
           CONVERT(varchar(36),p.public_id) AS patientPublicId,p.patient_code AS patientCode,
           p.full_name AS patientName,p.date_of_birth AS patientDateOfBirth,p.gender AS patientGender,
           CONVERT(varchar(36),b.public_id) AS branchPublicId,b.branch_name AS branchName,
           b.timezone_name AS timezoneName,CONVERT(varchar(36),d.public_id) AS doctorPublicId,
           emp.full_name AS doctorName,sig.canonical_schema_version AS signatureSchemaVersion,
           sig.payload_sha256 AS signatureSha256,sig.signed_at_utc AS signatureSignedAtUtc,
           @signature_is_verified AS signatureIsVerified,
           primary_dx.diagnosis_code_snapshot AS primaryDiagnosisCode,
           primary_dx.diagnosis_name_snapshot AS primaryDiagnosisName
    FROM dbo.encounters e
    JOIN dbo.patients p ON p.patient_id=e.patient_id
    JOIN dbo.branches b ON b.branch_id=e.branch_id
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    JOIN dbo.encounter_signatures sig ON sig.encounter_id=e.encounter_id
    JOIN dbo.clinical_record_releases release_state ON release_state.encounter_id=e.encounter_id
    OUTER APPLY
    (
      SELECT TOP(1) dx.diagnosis_code_snapshot,dx.diagnosis_name_snapshot
      FROM dbo.encounter_diagnoses dx
      WHERE dx.encounter_id=e.encounter_id AND dx.is_primary=1
      ORDER BY dx.encounter_diagnosis_id
    ) primary_dx
    WHERE e.encounter_id=@encounter_id;

    SELECT CONVERT(varchar(36),v.public_id) AS publicId,v.measured_at_utc AS measuredAtUtc,
           v.temperature_c AS temperatureC,v.pulse_bpm AS pulseBpm,
           v.respiratory_rate_bpm AS respiratoryRateBpm,v.systolic_bp_mmhg AS systolicBpMmhg,
           v.diastolic_bp_mmhg AS diastolicBpMmhg,v.spo2_percent AS spo2Percent,
           v.height_cm AS heightCm,v.weight_kg AS weightKg,v.bmi,v.pain_score AS painScore,v.notes
    FROM dbo.encounter_vital_signs v WHERE v.encounter_id=@encounter_id
    ORDER BY v.measured_at_utc DESC,v.vital_sign_id DESC;

    SELECT CONVERT(varchar(36),dx.public_id) AS publicId,dx.diagnosis_code_snapshot AS code,
           dx.diagnosis_name_snapshot AS name,dx.diagnosis_type AS type,dx.is_primary AS isPrimary,
           dx.notes,dx.created_at_utc AS createdAtUtc
    FROM dbo.encounter_diagnoses dx WHERE dx.encounter_id=@encounter_id
    ORDER BY dx.is_primary DESC,dx.created_at_utc,dx.encounter_diagnosis_id;

    SELECT CONVERT(varchar(36),es.public_id) AS publicId,es.service_code_snapshot AS code,
           es.service_name_snapshot AS name,es.service_type_snapshot AS type,es.status,es.notes,
           CONVERT(varchar(36),sr.public_id) AS resultPublicId,sr.result_version AS resultVersion,
           sr.status AS resultStatus,sr.summary AS resultSummary,sr.conclusion AS resultConclusion,
           sr.result_json AS resultJson,release_state.released_at_utc AS resultReleasedAtUtc
    FROM dbo.encounter_services es
    JOIN dbo.clinical_record_releases release_state ON release_state.encounter_id=es.encounter_id
    OUTER APPLY
    (
      SELECT TOP(1) x.* FROM dbo.service_results x
      WHERE x.encounter_service_id=es.encounter_service_id AND x.status IN ('FINAL','AMENDED')
      ORDER BY x.result_version DESC
    ) sr
    WHERE es.encounter_id=@encounter_id AND es.status<>'CANCELLED'
    ORDER BY es.ordered_at_utc,es.encounter_service_id;

    SELECT CONVERT(varchar(36),a.public_id) AS publicId,a.amendment_no AS number,a.reason,
           a.amendment_content AS content,a.amended_at_utc AS amendedAtUtc
    FROM dbo.encounter_amendments a WHERE a.encounter_id=@encounter_id
    ORDER BY a.amendment_no;

    -- Đơn đã phát hành của lượt khám. Đơn nháp, ghi chú chuyên môn, lý do hủy, lô và vị trí kho không trả cho bệnh nhân.
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.encounters WHERE encounter_id=@encounter_id),@business_date date;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    DECLARE @items TABLE(prescription_item_id bigint PRIMARY KEY,prescription_id bigint NOT NULL,
        prescribed decimal(18,3) NOT NULL,delivered decimal(18,3) NOT NULL,returned decimal(18,3) NOT NULL);
    INSERT @items(prescription_item_id,prescription_id,prescribed,delivered,returned)
    SELECT pi.prescription_item_id,pi.prescription_id,pi.prescribed_quantity,COALESCE(given.delivered,0),COALESCE(given.returned,0)
    FROM dbo.prescriptions rx
    JOIN dbo.prescription_items pi ON pi.prescription_id=rx.prescription_id
    OUTER APPLY
    (
      SELECT SUM(di.quantity) AS delivered,SUM(di.quantity-dbo.fn_net_dispensed_quantity(di.dispensation_item_id)) AS returned
      FROM dbo.dispensation_items di JOIN dbo.dispensations d ON d.dispensation_id=di.dispensation_id
      WHERE di.prescription_item_id=pi.prescription_item_id AND d.handed_over_at_utc IS NOT NULL
        AND NOT EXISTS (SELECT 1 FROM dbo.dispensation_item_reversals r WHERE r.dispensation_item_id=di.dispensation_item_id)
    ) given
    WHERE rx.encounter_id=@encounter_id AND rx.issued_at_utc IS NOT NULL AND rx.status<>'DRAFT';

    SELECT CONVERT(varchar(36),rx.public_id) AS publicId,rx.prescription_code AS code,
           rx.issued_at_utc AS issuedAtUtc,rx.valid_until AS validUntil,rx.general_instructions AS generalInstructions,
           CASE WHEN rx.status='CANCELLED' THEN 'CANCELLED'
                WHEN total.lines>0 AND total.lines=total.completed THEN 'DELIVERED'
                WHEN total.started>0 THEN 'PARTIALLY_DELIVERED'
                WHEN rx.status='EXPIRED' OR rx.valid_until<@business_date THEN 'EXPIRED'
                ELSE 'NOT_DELIVERED' END AS status
    FROM dbo.prescriptions rx
    CROSS APPLY
    (
      SELECT COUNT(*) AS lines,COUNT(CASE WHEN i.delivered>=i.prescribed THEN 1 END) AS completed,
             COUNT(CASE WHEN i.delivered>0 THEN 1 END) AS started
      FROM @items i WHERE i.prescription_id=rx.prescription_id
    ) total
    WHERE rx.encounter_id=@encounter_id AND rx.issued_at_utc IS NOT NULL AND rx.status<>'DRAFT'
    ORDER BY rx.issued_at_utc,rx.prescription_id;

    SELECT CONVERT(varchar(36),rx.public_id) AS prescriptionPublicId,CONVERT(varchar(36),pi.public_id) AS publicId,
           pi.medicine_name_snapshot AS medicineName,pi.strength_snapshot AS strength,
           pi.dosage_form_snapshot AS dosageForm,pi.route_snapshot AS route,m.base_unit AS unit,
           pi.dose,pi.frequency,pi.duration_days AS durationDays,pi.timing_instruction AS timingInstruction,
           pi.usage_instruction AS usageInstruction,CONVERT(varchar(30),i.prescribed) AS prescribedQuantity,
           CONVERT(varchar(30),i.delivered) AS deliveredQuantity,CONVERT(varchar(30),i.returned) AS returnedQuantity
    FROM @items i
    JOIN dbo.prescription_items pi ON pi.prescription_item_id=i.prescription_item_id
    JOIN dbo.prescriptions rx ON rx.prescription_id=pi.prescription_id
    JOIN dbo.medicines m ON m.medicine_id=pi.medicine_id
    ORDER BY rx.issued_at_utc,rx.prescription_id,pi.sort_order,pi.prescription_item_id;

    DECLARE @record_entity_id varchar(100)=CONVERT(varchar(36),@encounter_public_id);
    EXEC dbo.sp_write_audit @actor_user_id,NULL,'PATIENT_CLINICAL_RECORD_READ',
         'ENCOUNTER',@record_entity_id;
END;
GO
