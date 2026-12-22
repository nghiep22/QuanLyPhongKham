SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
-- Lý do đính chính nằm cùng phiên bản kết quả để bác sĩ đọc được; NULL với phiên bản đầu.
IF COL_LENGTH(N'dbo.service_results', N'correction_reason') IS NULL
    ALTER TABLE dbo.service_results ADD correction_reason nvarchar(500) NULL;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_get_encounter
    @actor_user_id bigint,
    @encounter_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @encounter_id bigint,@branch_id bigint,@doctor_user_id bigint,@doctor_id bigint;
    SELECT @encounter_id=e.encounter_id,@branch_id=e.branch_id,@doctor_id=e.attending_doctor_id,
           @doctor_user_id=emp.user_id
    FROM dbo.encounters e JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id WHERE e.public_id=@encounter_public_id;
    IF @encounter_id IS NULL THROW 53802,N'Lượt khám không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    IF @doctor_user_id IS NULL OR @doctor_user_id<>@actor_user_id
        THROW 53261,N'Chỉ bác sĩ phụ trách được đọc hồ sơ khám.',1;

    DECLARE @signature_schema varchar(30),@stored_signature_hash binary(32),
            @computed_signature_hash binary(32),@signature_is_verified bit=NULL;
    SELECT @signature_schema=canonical_schema_version,@stored_signature_hash=payload_sha256
    FROM dbo.encounter_signatures WHERE encounter_id=@encounter_id;
    IF @signature_schema IS NOT NULL
    BEGIN
        EXEC dbo.sp_compute_encounter_signature_hash @encounter_id=@encounter_id,
            @canonical_schema_version=@signature_schema,@payload_sha256=@computed_signature_hash OUTPUT;
        SET @signature_is_verified=IIF(@computed_signature_hash=@stored_signature_hash,1,0);
    END;

    SELECT CONVERT(varchar(36),e.public_id) AS publicId,e.encounter_code AS code,
           e.encounter_source AS source,e.status,e.arrived_at_utc AS arrivedAtUtc,
           e.started_at_utc AS startedAtUtc,e.completed_at_utc AS completedAtUtc,e.signed_at_utc AS signedAtUtc,
           release_state.released_at_utc AS patientReleasedAtUtc,release_user.display_name AS patientReleasedBy,
           e.chief_complaint AS chiefComplaint,e.history_of_present_illness AS historyOfPresentIllness,
           e.physical_examination AS physicalExamination,e.clinical_assessment AS clinicalAssessment,
           e.treatment_plan AS treatmentPlan,e.follow_up_instructions AS followUpInstructions,
           e.follow_up_date AS followUpDate,e.row_ver AS rowVersion,
           CONVERT(varchar(36),p.public_id) AS patientPublicId,p.patient_code AS patientCode,
           p.full_name AS patientName,p.date_of_birth AS patientDateOfBirth,p.gender AS patientGender,
           CONVERT(varchar(36),d.public_id) AS doctorPublicId,emp.full_name AS doctorName,
           CONVERT(varchar(36),r.public_id) AS roomPublicId,r.room_name AS roomName,dbo.fn_room_location(r.floor_no,r.location_description) AS roomLocation,
           qt.display_number AS queueDisplayNumber,qt.status AS queueStatus,
           sig.canonical_schema_version AS signatureSchemaVersion,sig.payload_sha256 AS signatureSha256,
           sig.signed_at_utc AS signatureSignedAtUtc,@signature_is_verified AS signatureIsVerified
    FROM dbo.encounters e JOIN dbo.patients p ON p.patient_id=e.patient_id
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    LEFT JOIN dbo.rooms r ON r.room_id=e.room_id
    LEFT JOIN dbo.queue_tickets qt ON qt.encounter_id=e.encounter_id
    LEFT JOIN dbo.encounter_signatures sig ON sig.encounter_id=e.encounter_id
    LEFT JOIN dbo.clinical_record_releases release_state ON release_state.encounter_id=e.encounter_id
    LEFT JOIN dbo.users release_user ON release_user.user_id=release_state.released_by_user_id
    WHERE e.encounter_id=@encounter_id;

    SELECT CONVERT(varchar(36),v.public_id) AS publicId,v.measured_at_utc AS measuredAtUtc,
           v.temperature_c AS temperatureC,v.pulse_bpm AS pulseBpm,v.respiratory_rate_bpm AS respiratoryRateBpm,
           v.systolic_bp_mmhg AS systolicBpMmhg,v.diastolic_bp_mmhg AS diastolicBpMmhg,
           v.spo2_percent AS spo2Percent,v.height_cm AS heightCm,v.weight_kg AS weightKg,v.bmi,
           v.pain_score AS painScore,v.notes,u.display_name AS measuredBy
    FROM dbo.encounter_vital_signs v JOIN dbo.users u ON u.user_id=v.measured_by_user_id
    WHERE v.encounter_id=@encounter_id ORDER BY v.measured_at_utc DESC,v.vital_sign_id DESC;

    SELECT CONVERT(varchar(36),dx.public_id) AS publicId,dx.diagnosis_code_snapshot AS code,
           dx.diagnosis_name_snapshot AS name,dx.diagnosis_type AS type,dx.is_primary AS isPrimary,
           dx.notes,dx.created_at_utc AS createdAtUtc,u.display_name AS recordedBy
    FROM dbo.encounter_diagnoses dx JOIN dbo.users u ON u.user_id=dx.recorded_by_user_id
    WHERE dx.encounter_id=@encounter_id ORDER BY dx.is_primary DESC,dx.created_at_utc,dx.encounter_diagnosis_id;

    SELECT CONVERT(varchar(36),es.public_id) AS publicId,CONVERT(varchar(36),svc.public_id) AS catalogPublicId,
           es.service_code_snapshot AS code,es.service_name_snapshot AS name,es.service_type_snapshot AS type,
           CONVERT(varchar(30),es.quantity) AS quantity,CONVERT(varchar(30),es.unit_price_snapshot) AS unitPrice,
           es.status,es.notes,CONVERT(varchar(36),dest.public_id) AS destinationRoomPublicId,
           es.destination_room_name_snapshot AS destinationRoomName,es.destination_location_snapshot AS destinationRoomLocation,
           es.requires_prepayment AS requiresPrepayment,
           dbo.fn_clinic_service_payment_number(es.encounter_service_id) AS prepaymentNumber,pay.paid_at_utc AS prepaidAtUtc,
           es.result_schema_snapshot_json AS resultSchemaJson,
           CONVERT(varchar(36),sr.public_id) AS resultPublicId,
           sr.result_version AS resultVersion,sr.status AS resultStatus,sr.summary AS resultSummary,
           sr.conclusion AS resultConclusion,sr.result_json AS resultJson,sr.verified_at_utc AS resultFinalizedAtUtc,
           sr.correction_reason AS resultCorrectionReason,
           (SELECT ru.display_name FROM dbo.users ru WHERE ru.user_id=sr.entered_by_user_id) AS resultEnteredBy,
           (SELECT CONVERT(varchar(36),h.public_id) AS publicId,h.result_version AS [version],h.summary,h.conclusion,
               JSON_QUERY(h.result_json) AS result,h.correction_reason AS correctionReason,hu.display_name AS enteredBy,
               CONCAT(CONVERT(varchar(23),h.verified_at_utc,126),'Z') AS finalizedAtUtc
            FROM dbo.service_results h JOIN dbo.users hu ON hu.user_id=h.entered_by_user_id
            WHERE h.encounter_service_id=es.encounter_service_id AND h.result_version<sr.result_version
            ORDER BY h.result_version DESC FOR JSON PATH,INCLUDE_NULL_VALUES) AS previousVersionsJson
    FROM dbo.encounter_services es JOIN dbo.services svc ON svc.service_id=es.service_id
    LEFT JOIN dbo.rooms dest ON dest.room_id=es.destination_room_id
    LEFT JOIN dbo.encounter_service_prepayments esp ON esp.encounter_service_id=es.encounter_service_id
    LEFT JOIN dbo.payments pay ON pay.payment_id=esp.payment_id AND pay.status='SUCCEEDED'
    OUTER APPLY (SELECT TOP(1) x.* FROM dbo.service_results x
        WHERE x.encounter_service_id=es.encounter_service_id ORDER BY x.result_version DESC) sr
    WHERE es.encounter_id=@encounter_id ORDER BY es.ordered_at_utc,es.encounter_service_id;

    SELECT CONVERT(varchar(36),a.public_id) AS publicId,a.amendment_no AS number,a.reason,
           a.amendment_content AS content,a.amendment_hash AS hash,a.amended_at_utc AS amendedAtUtc,
           u.display_name AS amendedBy
    FROM dbo.encounter_amendments a JOIN dbo.users u ON u.user_id=a.amended_by_user_id
    WHERE a.encounter_id=@encounter_id ORDER BY a.amendment_no;

    DECLARE @business_date date;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    SELECT CONVERT(varchar(36),svc.public_id) AS publicId,svc.service_code AS code,
           svc.service_name AS name,svc.service_type AS type,CONVERT(varchar(30),bp.price_amount) AS priceAmount,
           route.roomPublicId AS defaultRoomPublicId,route.roomName AS defaultRoomName,route.roomLocation AS defaultRoomLocation
    FROM dbo.services svc CROSS APPLY (SELECT TOP(1) p.price_amount FROM dbo.service_branch_prices p
        WHERE p.service_id=svc.service_id AND p.branch_id=@branch_id AND p.is_available=1
          AND p.effective_from<=@business_date AND (p.effective_to IS NULL OR p.effective_to>=@business_date)
        ORDER BY p.effective_from DESC) bp
    OUTER APPLY dbo.fn_service_default_room(@branch_id,svc.service_id) route
    WHERE svc.is_active=1 ORDER BY svc.service_name;
END;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_care_workspace
    @actor_user_id bigint
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_actor @actor_user_id;
    DECLARE @branch_id bigint,@kind varchar(20);
    SELECT @branch_id=emp.primary_branch_id,@kind=emp.employee_type
    FROM dbo.employees emp JOIN dbo.branches b ON b.branch_id=emp.primary_branch_id AND b.is_active=1
    WHERE emp.user_id=@actor_user_id AND emp.is_active=1 AND emp.employment_status='ACTIVE'
      AND emp.employee_type IN ('NURSE','LAB_TECH','TECHNICIAN');
    IF @branch_id IS NULL THROW 53224,N'Không có phân công chăm sóc tại chi nhánh.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    IF NOT EXISTS (SELECT 1 FROM dbo.v_clinic_principal_v1 p WHERE p.user_id=@actor_user_id
        AND (p.role_branch_id IS NULL OR p.role_branch_id=@branch_id)
        AND ((@kind='NURSE' AND p.role_code='NURSE')
          OR (@kind IN ('LAB_TECH','TECHNICIAN') AND p.role_code='LAB_TECH')))
        THROW 53224,N'Vai trò không phù hợp phân công chăm sóc.',1;
    SELECT CASE WHEN @kind='NURSE' THEN 'NURSE' ELSE 'LAB_TECH' END AS role,
        CONVERT(varchar(36),public_id) AS branchPublicId,branch_name AS branchName
    FROM dbo.branches WHERE branch_id=@branch_id;

    SELECT CONVERT(varchar(36),e.public_id) AS publicId,e.encounter_code AS code,e.status,
        pat.patient_code AS patientCode,pat.full_name AS patientName,pat.date_of_birth AS dateOfBirth,
        pat.gender,r.room_name AS roomName,q.display_number AS displayNumber,
        (SELECT CONCAT(CONVERT(varchar(23),v.measured_at_utc,126),'Z') AS measuredAtUtc,v.temperature_c AS temperatureC,v.pulse_bpm AS pulseBpm,
            v.respiratory_rate_bpm AS respiratoryRateBpm,v.pain_score AS painScore,
            v.systolic_bp_mmhg AS systolicBpMmhg,v.diastolic_bp_mmhg AS diastolicBpMmhg,
            v.spo2_percent AS spo2Percent,v.height_cm AS heightCm,v.weight_kg AS weightKg,v.bmi,
            v.notes,emp.full_name AS measuredBy
         FROM dbo.encounter_vital_signs v JOIN dbo.employees emp ON emp.user_id=v.measured_by_user_id
         WHERE v.encounter_id=e.encounter_id ORDER BY v.measured_at_utc DESC,v.vital_sign_id DESC
         FOR JSON PATH,INCLUDE_NULL_VALUES) AS vitalSignsJson
    FROM dbo.encounters e JOIN dbo.patients pat ON pat.patient_id=e.patient_id
    LEFT JOIN dbo.rooms r ON r.room_id=e.room_id LEFT JOIN dbo.queue_tickets q ON q.encounter_id=e.encounter_id
    WHERE @kind='NURSE' AND e.branch_id=@branch_id AND e.status IN ('WAITING','IN_PROGRESS')
    ORDER BY e.arrived_at_utc,e.encounter_id;

    SELECT CONVERT(varchar(36),es.public_id) AS publicId,CONVERT(varchar(36),svc.public_id) AS catalogPublicId,
        es.service_code_snapshot AS code,es.service_name_snapshot AS name,es.service_type_snapshot AS type,
        CONVERT(varchar(30),es.quantity) AS quantity,CONVERT(varchar(30),es.unit_price_snapshot) AS unitPrice,
        CONVERT(varchar(36),dest.public_id) AS destinationRoomPublicId,es.destination_room_name_snapshot AS destinationRoomName,
        es.destination_location_snapshot AS destinationRoomLocation,
        es.status,es.notes,es.requires_prepayment AS requiresPrepayment,dbo.fn_clinic_service_payment_number(es.encounter_service_id) AS prepaymentNumber,
        p.paid_at_utc AS prepaidAtUtc,es.result_schema_snapshot_json AS resultSchemaJson,
        e.encounter_code AS encounterCode,pat.patient_code AS patientCode,pat.full_name AS patientName,
        pat.date_of_birth AS dateOfBirth,pat.gender,es.destination_room_name_snapshot AS roomName,q.display_number AS displayNumber,
        CONVERT(varchar(36),sr.public_id) AS resultPublicId,sr.result_version AS resultVersion,sr.status AS resultStatus,
        sr.summary AS resultSummary,sr.conclusion AS resultConclusion,sr.result_json AS resultJson,
        sr.verified_at_utc AS resultFinalizedAtUtc,sr.correction_reason AS resultCorrectionReason,
        (SELECT ru.display_name FROM dbo.users ru WHERE ru.user_id=sr.entered_by_user_id) AS resultEnteredBy,
        (SELECT CONVERT(varchar(36),h.public_id) AS publicId,h.result_version AS [version],h.summary,h.conclusion,
            JSON_QUERY(h.result_json) AS result,h.correction_reason AS correctionReason,hu.display_name AS enteredBy,
            CONCAT(CONVERT(varchar(23),h.verified_at_utc,126),'Z') AS finalizedAtUtc
         FROM dbo.service_results h JOIN dbo.users hu ON hu.user_id=h.entered_by_user_id
         WHERE h.encounter_service_id=es.encounter_service_id AND h.result_version<sr.result_version
         ORDER BY h.result_version DESC FOR JSON PATH,INCLUDE_NULL_VALUES) AS previousVersionsJson
    FROM dbo.encounter_services es LEFT JOIN dbo.rooms dest ON dest.room_id=es.destination_room_id JOIN dbo.services svc ON svc.service_id=es.service_id JOIN dbo.encounters e ON e.encounter_id=es.encounter_id
    JOIN dbo.patients pat ON pat.patient_id=e.patient_id LEFT JOIN dbo.rooms r ON r.room_id=e.room_id
    LEFT JOIN dbo.queue_tickets q ON q.encounter_id=e.encounter_id
    LEFT JOIN dbo.encounter_service_prepayments esp ON esp.encounter_service_id=es.encounter_service_id
    LEFT JOIN dbo.payments p ON p.payment_id=esp.payment_id AND p.status='SUCCEEDED'
    OUTER APPLY (SELECT TOP(1) x.* FROM dbo.service_results x
        WHERE x.encounter_service_id=es.encounter_service_id ORDER BY x.result_version DESC) sr
    WHERE @kind IN ('LAB_TECH','TECHNICIAN') AND e.branch_id=@branch_id AND e.status='IN_PROGRESS'
      AND es.service_type_snapshot IN ('LAB','IMAGING','PROCEDURE')
      -- Kết quả do chính kỹ thuật viên này nhập còn hiện tới khi hoàn tất khám để đính chính khi cần.
      AND (es.status IN ('ORDERED','IN_PROGRESS') OR (es.status='COMPLETED' AND sr.entered_by_user_id=@actor_user_id))
    ORDER BY CASE WHEN es.status='COMPLETED' THEN 1 ELSE 0 END,es.ordered_at_utc,es.encounter_service_id;
    DECLARE @entity_id varchar(100)=(SELECT CONVERT(varchar(36),public_id) FROM dbo.branches WHERE branch_id=@branch_id);
    EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'CARE_WORKSPACE_VIEWED','BRANCH',@entity_id;
END;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_correct_service_result
    @actor_user_id bigint,@encounter_service_public_id uniqueidentifier,
    @expected_result_public_id uniqueidentifier,@reason nvarchar(500),
    @summary nvarchar(max)=NULL,@conclusion nvarchar(max)=NULL,@result_json nvarchar(max)=NULL,
    @service_result_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    SET @reason=TRIM(@reason);
    IF LEN(COALESCE(@reason,N''))<10 OR @expected_result_public_id IS NULL
        THROW 53229,N'Lý do đính chính phải có ít nhất 10 ký tự.',1;
    IF @result_json IS NOT NULL AND ISJSON(@result_json)<>1
        THROW 53233,N'result_json không hợp lệ.',1;
    IF NULLIF(TRIM(COALESCE(@summary,N'')),N'') IS NULL AND NULLIF(TRIM(COALESCE(@conclusion,N'')),N'') IS NULL
       AND (@result_json IS NULL OR NOT EXISTS (SELECT 1 FROM OPENJSON(@result_json) v
            WHERE v.[type] IN (2,3) OR (v.[type]=1 AND NULLIF(TRIM(v.value),N'') IS NOT NULL)
               OR (v.[type] IN (4,5) AND EXISTS (SELECT 1 FROM OPENJSON(v.value) n
                    WHERE n.[type] IN (2,3,4,5) OR (n.[type]=1 AND NULLIF(TRIM(n.value),N'') IS NOT NULL)))))
        THROW 53258,N'Kết quả đính chính không được để trống.',1;
    DECLARE @branch_id bigint,@doctor_user_id bigint,@service_type varchar(30),@service_id bigint;
    SELECT @service_id=es.encounter_service_id,@branch_id=e.branch_id,@doctor_user_id=emp.user_id,
           @service_type=es.service_type_snapshot
    FROM dbo.encounter_services es JOIN dbo.encounters e ON e.encounter_id=es.encounter_id
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    WHERE es.public_id=@encounter_service_public_id;
    IF @service_id IS NULL THROW 53803,N'Chỉ định không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    DECLARE @is_doctor bit=IIF(@doctor_user_id=@actor_user_id,1,0);
    IF @is_doctor=0 AND NOT EXISTS (
        SELECT 1 FROM dbo.employees emp WHERE emp.user_id=@actor_user_id
          AND emp.employee_type IN ('LAB_TECH','TECHNICIAN')
          AND @service_type IN ('LAB','IMAGING','PROCEDURE')
          AND emp.primary_branch_id=@branch_id AND emp.is_active=1 AND emp.employment_status='ACTIVE')
        THROW 53259,N'Chỉ bác sĩ phụ trách hoặc kỹ thuật viên chi nhánh được đính chính kết quả.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @status varchar(20),@encounter_status varchar(20),@schema nvarchar(max),
                @current_id bigint,@current_public_id uniqueidentifier,@current_version int,
                @current_status varchar(20),@current_user_id bigint,@new_id bigint;
        SELECT @status=es.status,@encounter_status=e.status,@schema=es.result_schema_snapshot_json
        FROM dbo.encounter_services es WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.encounters e WITH (UPDLOCK,HOLDLOCK) ON e.encounter_id=es.encounter_id
        WHERE es.encounter_service_id=@service_id;
        SELECT TOP(1) @current_id=service_result_id,@current_public_id=public_id,@current_version=result_version,
               @current_status=status,@current_user_id=entered_by_user_id
        FROM dbo.service_results WITH (UPDLOCK,HOLDLOCK)
        WHERE encounter_service_id=@service_id ORDER BY result_version DESC;
        IF @encounter_status<>'IN_PROGRESS' OR @status<>'COMPLETED' OR @current_id IS NULL
           OR @current_status NOT IN ('FINAL','AMENDED')
            THROW 53285,N'Chỉ đính chính được kết quả đã chốt khi lượt khám còn đang khám.',1;
        IF @is_doctor=0 AND @current_user_id<>@actor_user_id
            THROW 53287,N'Kỹ thuật viên chỉ đính chính kết quả do mình nhập.',1;
        IF @current_public_id<>@expected_result_public_id
            THROW 53286,N'Kết quả đã có phiên bản mới. Tải lại để đối chiếu.',1;
        EXEC dbo.sp_assert_service_result_schema @schema_json=@schema,@result_json=@result_json,@validate_result=1;
        INSERT dbo.service_results
            (encounter_service_id,result_version,status,summary,conclusion,result_json,supersedes_result_id,
             correction_reason,entered_by_user_id,verified_by_user_id,verified_at_utc)
        VALUES
            (@service_id,@current_version+1,'AMENDED',@summary,@conclusion,@result_json,@current_id,
             @reason,@actor_user_id,@actor_user_id,SYSUTCDATETIME());
        SET @new_id=SCOPE_IDENTITY();
        SELECT @service_result_public_id=public_id FROM dbo.service_results WHERE service_result_id=@new_id;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@service_result_public_id),
                @audit_json nvarchar(max)=CONCAT(N'{"supersedes":"',CONVERT(varchar(36),@current_public_id),
                    N'","version":',@current_version+1,N',"reason":"',STRING_ESCAPE(@reason,'json'),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'SERVICE_RESULT_CORRECTED',
             'SERVICE_RESULT',@entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO
GRANT EXECUTE ON dbo.sp_clinic_correct_service_result TO clinic_api_executor;
GO
