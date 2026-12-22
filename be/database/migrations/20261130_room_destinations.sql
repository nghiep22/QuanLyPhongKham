-- Room directions and one default room per branch/service. No guessed production locations.
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
IF COL_LENGTH('dbo.rooms','location_description') IS NULL
 ALTER TABLE dbo.rooms ADD location_description nvarchar(300) NULL;
IF COL_LENGTH('dbo.encounter_services','destination_room_id') IS NULL
 ALTER TABLE dbo.encounter_services ADD destination_room_id bigint NULL REFERENCES dbo.rooms(room_id),
 destination_room_name_snapshot nvarchar(150) NULL,destination_location_snapshot nvarchar(600) NULL;
IF NOT EXISTS(SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID('dbo.rooms') AND name='UX_rooms_branch_pair')
 CREATE UNIQUE INDEX UX_rooms_branch_pair ON dbo.rooms(room_id,branch_id);
IF OBJECT_ID('dbo.room_service_assignments','U') IS NULL
 CREATE TABLE dbo.room_service_assignments(room_id bigint NOT NULL REFERENCES dbo.rooms(room_id),service_id bigint NOT NULL REFERENCES dbo.services(service_id),is_active bit NOT NULL DEFAULT(1),CONSTRAINT PK_room_service_assignments PRIMARY KEY(room_id,service_id));
IF OBJECT_ID('dbo.service_default_rooms','U') IS NULL
 CREATE TABLE dbo.service_default_rooms(
  branch_id bigint NOT NULL REFERENCES dbo.branches(branch_id),
  service_id bigint NOT NULL REFERENCES dbo.services(service_id),
  room_id bigint NOT NULL,
  updated_by_user_id bigint NULL REFERENCES dbo.users(user_id),
  updated_at_utc datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME(),
  CONSTRAINT PK_service_default_rooms PRIMARY KEY(branch_id,service_id),
  CONSTRAINT FK_service_default_rooms_branch_room FOREIGN KEY(room_id,branch_id) REFERENCES dbo.rooms(room_id,branch_id),
  CONSTRAINT FK_service_default_rooms_assignment FOREIGN KEY(room_id,service_id) REFERENCES dbo.room_service_assignments(room_id,service_id)
 );
GO
CREATE OR ALTER FUNCTION dbo.fn_room_location(@floor smallint,@description nvarchar(300))
RETURNS nvarchar(600)
AS BEGIN
 DECLARE @level nvarchar(100)=CASE WHEN @floor=0 THEN N'Tầng trệt' WHEN @floor<0 THEN CONCAT(N'Tầng hầm ',ABS(@floor)) WHEN @floor>0 THEN CONCAT(N'Tầng ',@floor) END;
 RETURN NULLIF(CONCAT(@level,CASE WHEN @level IS NOT NULL AND NULLIF(TRIM(@description),N'') IS NOT NULL THEN N' · ' END,NULLIF(TRIM(@description),N'')),N'');
END;
GO
CREATE OR ALTER FUNCTION dbo.fn_service_default_room(@branch_id bigint,@service_id bigint)
RETURNS TABLE AS RETURN (
 SELECT r.room_id,CONVERT(varchar(36),r.public_id) AS roomPublicId,r.room_code AS roomCode,
 r.room_name AS roomName,dbo.fn_room_location(r.floor_no,r.location_description) AS roomLocation
 FROM dbo.service_default_rooms cfg JOIN dbo.rooms r ON r.room_id=cfg.room_id AND r.branch_id=cfg.branch_id
 JOIN dbo.room_service_assignments a ON a.room_id=r.room_id AND a.service_id=cfg.service_id AND a.is_active=1
 JOIN dbo.services s ON s.service_id=cfg.service_id AND s.is_active=1
 WHERE cfg.branch_id=@branch_id AND cfg.service_id=@service_id AND r.is_active=1
 AND (s.service_type NOT IN('CONSULTATION','LAB','IMAGING','PROCEDURE','VACCINATION')
 OR r.room_type=CASE WHEN s.service_type='VACCINATION' THEN 'PROCEDURE' ELSE s.service_type END)
);
GO
CREATE OR ALTER VIEW dbo.v_catalog_service_rooms_v1 AS
 SELECT c.branch_id,c.service_id,r.public_id AS room_public_id,r.room_name,
 dbo.fn_room_location(r.floor_no,r.location_description) AS room_location,r.is_active
 FROM dbo.service_default_rooms c JOIN dbo.rooms r ON r.room_id=c.room_id;
GO
CREATE OR ALTER PROCEDURE dbo.sp_set_service_default_room
 @actor_user_id bigint,@branch_id bigint,@service_id bigint,@room_public_id uniqueidentifier=NULL
AS BEGIN
 SET NOCOUNT ON; SET XACT_ABORT ON;
 EXEC dbo.sp_assert_permission @actor_user_id,'MASTER_DATA_MANAGE',@branch_id;
 BEGIN TRY
 BEGIN TRANSACTION;
 DECLARE @room bigint,@type varchar(30),@service_type varchar(30);
 SELECT @service_type=service_type FROM dbo.services WITH(UPDLOCK,HOLDLOCK) WHERE service_id=@service_id AND is_active=1;
 IF @service_type IS NULL THROW 53630,N'Dịch vụ không còn hoạt động.',1;
 IF @room_public_id IS NOT NULL BEGIN
 SELECT @room=room_id,@type=room_type FROM dbo.rooms WITH(UPDLOCK,HOLDLOCK)
 WHERE public_id=@room_public_id AND branch_id=@branch_id AND is_active=1;
 IF @room IS NULL THROW 53630,N'Phòng mặc định phải đang hoạt động và thuộc đúng chi nhánh.',1;
 IF @service_type IN('CONSULTATION','LAB','IMAGING','PROCEDURE','VACCINATION')
 AND @type<>CASE WHEN @service_type='VACCINATION' THEN 'PROCEDURE' ELSE @service_type END
 THROW 53630,N'Loại phòng không phù hợp với dịch vụ.',1;
 IF NOT EXISTS(SELECT 1 FROM dbo.room_service_assignments WITH(UPDLOCK,HOLDLOCK) WHERE room_id=@room AND service_id=@service_id)
 INSERT dbo.room_service_assignments(room_id,service_id) VALUES(@room,@service_id);
 ELSE UPDATE dbo.room_service_assignments SET is_active=1 WHERE room_id=@room AND service_id=@service_id;
 UPDATE dbo.service_default_rooms WITH(UPDLOCK,HOLDLOCK) SET room_id=@room,updated_by_user_id=@actor_user_id,updated_at_utc=SYSUTCDATETIME()
 WHERE branch_id=@branch_id AND service_id=@service_id;
 IF @@ROWCOUNT=0 INSERT dbo.service_default_rooms(branch_id,service_id,room_id,updated_by_user_id) VALUES(@branch_id,@service_id,@room,@actor_user_id);
 END ELSE DELETE dbo.service_default_rooms WHERE branch_id=@branch_id AND service_id=@service_id;
 DECLARE @entity varchar(100)=CONVERT(varchar(100),@service_id);
 EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'SERVICE_DEFAULT_ROOM_SET','SERVICE',@entity;
 COMMIT;
 END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK; THROW; END CATCH;
END;
GO
GRANT SELECT ON dbo.v_catalog_service_rooms_v1 TO clinic_api_executor;
GRANT EXECUTE ON dbo.sp_set_service_default_room TO clinic_api_executor;
GO

CREATE OR ALTER VIEW dbo.v_catalog_rooms_v1
AS
SELECT
    r.room_id, r.public_id, r.branch_id, b.public_id AS branch_public_id,
    b.branch_code, b.branch_name, r.room_code, r.room_name, r.room_type,
    r.floor_no, r.location_description, dbo.fn_room_location(r.floor_no,r.location_description) AS room_location, r.capacity, r.is_active,
    CONVERT(varbinary(8), r.row_ver) AS row_version
FROM dbo.rooms r
JOIN dbo.branches b ON b.branch_id = r.branch_id;
GO

CREATE OR ALTER PROCEDURE dbo.sp_create_room
    @actor_user_id bigint,
    @branch_id bigint,
    @room_code varchar(30),
    @room_name nvarchar(150),
    @room_type varchar(30),
    @floor_no smallint = NULL,
    @capacity smallint = 1,
    @room_id bigint OUTPUT,
    @location_description nvarchar(300)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'MASTER_DATA_MANAGE',@branch_id;
    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM dbo.branches WITH (UPDLOCK,HOLDLOCK)
                       WHERE branch_id=@branch_id AND is_active=1)
            THROW 52990,N'Chi nhánh không tồn tại hoặc đã ngừng.',1;
        INSERT dbo.rooms(branch_id,room_code,room_name,room_type,floor_no,capacity,is_active,location_description)
        VALUES(@branch_id,@room_code,@room_name,@room_type,@floor_no,@capacity,1,NULLIF(TRIM(@location_description),N''));
        SET @room_id=SCOPE_IDENTITY();
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@room_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'ROOM_CREATED','ROOM',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_update_room
    @actor_user_id bigint,
    @branch_id bigint,
    @room_id bigint,
    @room_name nvarchar(150),
    @room_type varchar(30),
    @floor_no smallint = NULL,
    @capacity smallint,
    @is_active bit,
    @expected_row_ver varbinary(8),
    @location_description nvarchar(300)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'MASTER_DATA_MANAGE',@branch_id;
    BEGIN TRY
        BEGIN TRANSACTION;
        IF @capacity<(SELECT COUNT(*) FROM dbo.encounters WITH (UPDLOCK,HOLDLOCK)
                      WHERE room_id=@room_id AND is_in_progress=1)
            THROW 53602,N'Sức chứa mới thấp hơn số lượt đang khám trong phòng.',1;
        IF EXISTS (SELECT 1 FROM dbo.doctor_working_schedules w
            WHERE w.room_id=@room_id AND w.is_active=1
              AND (w.effective_to IS NULL OR w.effective_to>=CONVERT(date,SYSUTCDATETIME()))
              AND @capacity<(SELECT COUNT(*) FROM dbo.doctor_working_schedules overlap_schedule
                  WHERE overlap_schedule.room_id=@room_id AND overlap_schedule.is_active=1
                    AND overlap_schedule.weekday_iso=w.weekday_iso
                    AND overlap_schedule.local_start_time<w.local_end_time
                    AND overlap_schedule.local_end_time>w.local_start_time
                    AND overlap_schedule.effective_from<=COALESCE(w.effective_to,CONVERT(date,'99991231'))
                    AND w.effective_from<=COALESCE(overlap_schedule.effective_to,CONVERT(date,'99991231'))))
            THROW 53602,N'Sức chứa mới thấp hơn số bác sĩ đã xếp ca trong phòng.',1;
        IF EXISTS (SELECT 1 FROM dbo.appointment_slots s
            WHERE s.room_id=@room_id AND s.status<>'CANCELLED' AND s.ends_at_utc>SYSUTCDATETIME()
              AND @capacity<(SELECT COUNT(*) FROM dbo.appointment_slots overlap_slot
                  WHERE overlap_slot.room_id=@room_id AND overlap_slot.status<>'CANCELLED'
                    AND overlap_slot.starts_at_utc<=s.starts_at_utc
                    AND overlap_slot.ends_at_utc>s.starts_at_utc))
            THROW 53602,N'Sức chứa mới thấp hơn số slot đã phân trong phòng.',1;
        UPDATE dbo.rooms
           SET location_description=CASE WHEN @location_description IS NULL THEN location_description ELSE NULLIF(TRIM(@location_description),N'') END,
               room_name=@room_name, room_type=@room_type, floor_no=@floor_no,
               capacity=@capacity, is_active=@is_active, updated_at_utc=SYSUTCDATETIME()
         WHERE room_id=@room_id AND branch_id=@branch_id AND row_ver=@expected_row_ver;
        IF @@ROWCOUNT=0
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM dbo.rooms WHERE room_id=@room_id AND branch_id=@branch_id)
                THROW 53600,N'Phòng không tồn tại trong chi nhánh.',1;
            THROW 53601,N'Phòng đã được cập nhật bởi phiên khác.',1;
        END;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@room_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'ROOM_UPDATED','ROOM',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER FUNCTION dbo.fn_walk_in_room_routes(@branch_id bigint,@business_date date)
RETURNS TABLE
AS RETURN
(
    SELECT r.room_id,r.room_code,r.room_name,dbo.fn_room_location(r.floor_no,r.location_description) AS roomLocation,rsa.service_id,coverage.doctor_id,
           CONVERT(varchar(36),r.public_id) AS roomPublicId,
           CONVERT(varchar(36),s.public_id) AS servicePublicId,
           CONVERT(varchar(36),d.public_id) AS doctorPublicId,emp.full_name AS doctorName,
           (SELECT COUNT(*) FROM dbo.encounters e WHERE e.room_id=r.room_id
             AND e.status IN ('WAITING','IN_PROGRESS')) AS pendingCount
    FROM dbo.room_service_assignments rsa
    JOIN dbo.rooms r ON r.room_id=rsa.room_id AND r.is_active=1
    JOIN dbo.branches b ON b.branch_id=r.branch_id AND b.is_active=1
    JOIN dbo.services s ON s.service_id=rsa.service_id AND s.is_active=1
    JOIN dbo.room_doctor_coverage coverage ON coverage.room_id=r.room_id AND coverage.is_accepting=1
    JOIN dbo.doctors d ON d.doctor_id=coverage.doctor_id AND d.is_active=1
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id AND emp.is_active=1 AND emp.employment_status='ACTIVE'
    JOIN dbo.users u ON u.user_id=emp.user_id AND u.status='ACTIVE'
    JOIN dbo.doctor_services ds ON ds.doctor_id=d.doctor_id AND ds.service_id=s.service_id AND ds.is_active=1
    WHERE rsa.is_active=1 AND r.branch_id=@branch_id
      AND (NOT EXISTS(SELECT 1 FROM dbo.service_default_rooms cfg WHERE cfg.branch_id=@branch_id AND cfg.service_id=rsa.service_id)
        OR EXISTS(SELECT 1 FROM dbo.service_default_rooms cfg WHERE cfg.branch_id=@branch_id AND cfg.service_id=rsa.service_id AND cfg.room_id=r.room_id))
      AND (s.service_type NOT IN ('CONSULTATION','LAB','IMAGING','PROCEDURE','VACCINATION')
        OR r.room_type=CASE WHEN s.service_type='VACCINATION' THEN 'PROCEDURE' ELSE s.service_type END)
      AND (d.license_issued_date IS NULL OR d.license_issued_date<=@business_date)
      AND (d.license_expiry_date IS NULL OR d.license_expiry_date>=@business_date)
      AND EXISTS(SELECT 1 FROM dbo.doctor_branch_assignments a WHERE a.doctor_id=d.doctor_id
        AND a.branch_id=@branch_id AND a.is_active=1 AND a.effective_from<=@business_date
        AND (a.effective_to IS NULL OR a.effective_to>=@business_date))
      AND EXISTS(SELECT 1 FROM dbo.service_branch_prices p WHERE p.service_id=s.service_id
        AND p.branch_id=@branch_id AND p.is_available=1 AND p.effective_from<=@business_date
        AND (p.effective_to IS NULL OR p.effective_to>=@business_date))
);
GO

CREATE OR ALTER PROCEDURE dbo.sp_order_encounter_service
    @actor_user_id bigint,
    @encounter_id bigint,
    @service_id bigint,
    @quantity decimal(12,3)=1,
    @discount_amount decimal(19,2)=0,
    @notes nvarchar(1000)=NULL,
    @encounter_service_id bigint OUTPUT,
    @requires_prepayment bit=0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint,@doctor_user_id bigint;
    SELECT @branch_id=e.branch_id,@doctor_user_id=emp.user_id
    FROM dbo.encounters e JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id WHERE e.encounter_id=@encounter_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    IF @doctor_user_id IS NULL OR @doctor_user_id<>@actor_user_id
        THROW 53230,N'Chỉ bác sĩ phụ trách được chỉ định dịch vụ.',1;
    IF @quantity<=0 THROW 53257,N'Số lượng dịch vụ phải lớn hơn 0.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM dbo.encounters WITH (UPDLOCK,HOLDLOCK)
                       WHERE encounter_id=@encounter_id AND status='IN_PROGRESS')
            THROW 53231,N'Lượt khám không ở trạng thái IN_PROGRESS.',1;
        DECLARE @business_date date;
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        IF EXISTS(SELECT 1 FROM dbo.service_default_rooms WHERE branch_id=@branch_id AND service_id=@service_id)
           AND NOT EXISTS(SELECT 1 FROM dbo.fn_service_default_room(@branch_id,@service_id))
            THROW 53281,N'Phòng mặc định của dịch vụ không còn nhận thực hiện. Liên hệ quản lý danh mục.',1;
        INSERT dbo.encounter_services
            (encounter_id,service_id,service_code_snapshot,service_name_snapshot,
             service_type_snapshot,result_schema_snapshot_json,result_schema_snapshot_captured,
             requires_prepayment,quantity,unit_price_snapshot,discount_amount,
             status,ordered_by_user_id,notes)
        SELECT @encounter_id,s.service_id,s.service_code,s.service_name,s.service_type,
               s.result_schema_json,1,@requires_prepayment,@quantity,bp.price_amount,@discount_amount,
               'ORDERED',@actor_user_id,@notes
        FROM dbo.services s CROSS APPLY (SELECT TOP(1) p.price_amount
            FROM dbo.service_branch_prices p WHERE p.service_id=s.service_id AND p.branch_id=@branch_id
              AND p.is_available=1 AND p.effective_from<=@business_date
              AND (p.effective_to IS NULL OR p.effective_to>=@business_date)
            ORDER BY p.effective_from DESC) bp
        WHERE s.service_id=@service_id AND s.is_active=1;
        IF @@ROWCOUNT=0 THROW 53232,N'Dịch vụ không tồn tại hoặc đã ngừng.',1;
        SET @encounter_service_id=SCOPE_IDENTITY();
        UPDATE es SET destination_room_id=route.room_id,destination_room_name_snapshot=route.roomName,
            destination_location_snapshot=route.roomLocation
        FROM dbo.encounter_services es CROSS APPLY dbo.fn_service_default_room(@branch_id,@service_id) route
        WHERE es.encounter_service_id=@encounter_service_id;
        DECLARE @entity_id varchar(100);
        SELECT @entity_id=CONVERT(varchar(36),public_id) FROM dbo.encounter_services WHERE encounter_service_id=@encounter_service_id;
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'ENCOUNTER_SERVICE_ORDERED',
             'ENCOUNTER_SERVICE',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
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
           pay.payment_number AS prepaymentNumber,pay.paid_at_utc AS prepaidAtUtc,
           es.result_schema_snapshot_json AS resultSchemaJson,
           CONVERT(varchar(36),sr.public_id) AS resultPublicId,
           sr.result_version AS resultVersion,sr.status AS resultStatus,sr.summary AS resultSummary,
           sr.conclusion AS resultConclusion,sr.result_json AS resultJson,sr.verified_at_utc AS resultFinalizedAtUtc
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

CREATE OR ALTER PROCEDURE dbo.sp_clinic_get_reception
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),
            @business_date date;
    IF @branch_id IS NULL THROW 53750,N'Chi nhánh không tồn tại hoặc đã ngừng hoạt động.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;

    SELECT CONVERT(varchar(36),b.public_id) AS publicId,b.branch_code AS code,b.branch_name AS name,
           b.timezone_name AS timezoneName,b.medical_license_no AS medicalLicenseNo,
           b.phone,b.email,b.address_line AS addressLine,b.ward,b.district,b.province,
           @business_date AS businessDate,
           COALESCE((SELECT qs.status FROM dbo.queue_sessions qs WHERE qs.branch_id=@branch_id
             AND qs.queue_date_local=@business_date AND qs.queue_type='GENERAL'),'NONE') AS queueSessionStatus,
           COALESCE((SELECT qs.last_number FROM dbo.queue_sessions qs WHERE qs.branch_id=@branch_id
             AND qs.queue_date_local=@business_date AND qs.queue_type='GENERAL'),0) AS queueLastNumber,
           ((SELECT COUNT(*) FROM dbo.queue_tickets qt JOIN dbo.queue_sessions qs ON qs.queue_session_id=qt.queue_session_id
             WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date AND qs.queue_type='GENERAL'
               AND qt.status IN ('WAITING','CALLED','SERVING','SKIPPED'))
            +(SELECT COUNT(*) FROM dbo.reception_arrivals ra JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
              WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date AND qs.queue_type='GENERAL'
                AND ra.status IN ('WAITING','CALLED'))) AS openTicketCount,
           (SELECT COUNT(*) FROM dbo.appointments a JOIN dbo.appointment_slots s ON s.slot_id=a.slot_id
             WHERE a.branch_id=@branch_id AND s.service_date_local=@business_date
               AND a.status IN ('PENDING','CONFIRMED','CHECKED_IN','IN_PROGRESS')) AS activeAppointmentCount,
           b.check_in_early_minutes AS checkInEarlyMinutes,
           b.check_in_late_minutes AS checkInLateMinutes,b.walk_in_max_wait_minutes AS walkInMaxWaitMinutes
    FROM dbo.branches b WHERE b.branch_id=@branch_id;

    SELECT CONVERT(varchar(36),qt.public_id) AS publicId,CONVERT(varchar(36),e.public_id) AS encounterPublicId,
           qt.display_number AS displayNumber,qt.priority_level AS priorityLevel,qt.status,
           qt.issued_at_utc AS issuedAtUtc,qt.called_at_utc AS calledAtUtc,
           COALESCE(a.scheduled_start_utc,walk_slot.starts_at_utc) AS plannedStartUtc,
           CONVERT(char(5),COALESCE(appointment_slot.start_time_local,walk_slot.start_time_local),108) AS plannedStartTimeLocal,
           CASE WHEN e.status='WAITING' AND e.arrived_at_utc IS NOT NULL
                AND NOT EXISTS(SELECT 1 FROM dbo.queue_tickets busy
                  JOIN dbo.encounters active_encounter ON active_encounter.encounter_id=busy.encounter_id
                  JOIN dbo.queue_sessions busy_session ON busy_session.queue_session_id=busy.queue_session_id
                  WHERE active_encounter.attending_doctor_id=e.attending_doctor_id
                    AND busy.queue_ticket_id<>qt.queue_ticket_id AND busy.status='CALLED'
                    AND busy_session.queue_date_local=@business_date AND busy_session.branch_id=@branch_id)
                THEN CONVERT(bit,1) ELSE CONVERT(bit,0) END AS eligibleToCall,
           CASE WHEN COALESCE(a.scheduled_start_utc,walk_slot.starts_at_utc,qt.issued_at_utc)<=SYSUTCDATETIME() THEN 0
                ELSE DATEDIFF(MINUTE,SYSUTCDATETIME(),COALESCE(a.scheduled_start_utc,walk_slot.starts_at_utc,qt.issued_at_utc)) END AS estimatedWaitMinutes,
           qt.service_started_at_utc AS serviceStartedAtUtc,e.encounter_code AS encounterCode,
           e.encounter_source AS encounterSource,a.booking_channel AS bookingChannel,
           CONVERT(varchar(36),p.public_id) AS patientPublicId,p.patient_code AS patientCode,
           p.full_name AS patientName,p.date_of_birth AS patientDateOfBirth,p.gender AS patientGender,
           p.phone AS patientPhone,CONVERT(varchar(36),d.public_id) AS doctorPublicId,
           emp.full_name AS doctorName,CONVERT(varchar(36),r.public_id) AS roomPublicId,r.room_name AS roomName,dbo.fn_room_location(r.floor_no,r.location_description) AS roomLocation,
           initial_service.initialServiceCode,initial_service.initialServiceName,
           initial_service.initialServiceQuantity,initial_service.initialServiceUnitPrice,
           initial_service.initialServiceLineTotal,initial_service.initialServiceCurrencyCode
    FROM dbo.queue_tickets qt JOIN dbo.queue_sessions qs ON qs.queue_session_id=qt.queue_session_id
    JOIN dbo.encounters e ON e.encounter_id=qt.encounter_id JOIN dbo.patients p ON p.patient_id=e.patient_id
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    LEFT JOIN dbo.appointments a ON a.appointment_id=e.appointment_id
    LEFT JOIN dbo.appointment_slots appointment_slot ON appointment_slot.slot_id=a.slot_id
    LEFT JOIN dbo.appointment_slots walk_slot ON walk_slot.walk_in_encounter_id=e.encounter_id
    LEFT JOIN dbo.rooms r ON r.room_id=e.room_id
    OUTER APPLY
    (
        SELECT TOP (1) es.service_code_snapshot AS initialServiceCode,
               es.service_name_snapshot AS initialServiceName,
               CONVERT(varchar(30),es.quantity) AS initialServiceQuantity,
               CONVERT(varchar(30),es.unit_price_snapshot) AS initialServiceUnitPrice,
               CONVERT(varchar(30),es.line_amount) AS initialServiceLineTotal,
               CONVERT(varchar(3),'VND') AS initialServiceCurrencyCode
        FROM dbo.encounter_services es
        WHERE es.encounter_id=e.encounter_id
        ORDER BY es.ordered_at_utc,es.encounter_service_id
    ) initial_service
    WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date AND qs.queue_type='GENERAL'
      AND qs.status='OPEN' AND qt.status IN ('WAITING','CALLED','SERVING','SKIPPED')
    ORDER BY CASE qt.status WHEN 'SERVING' THEN 0 WHEN 'CALLED' THEN 1 WHEN 'WAITING' THEN 2 ELSE 3 END,
             qt.priority_level DESC,COALESCE(a.scheduled_start_utc,walk_slot.starts_at_utc),qt.issued_at_utc,qt.queue_number;

    SELECT CONVERT(varchar(36),a.public_id) AS publicId,a.appointment_code AS code,
           CONVERT(varchar(36),p.public_id) AS patientPublicId,p.patient_code AS patientCode,p.full_name AS patientName,
           CONVERT(varchar(36),d.public_id) AS doctorPublicId,emp.full_name AS doctorName,
           CONVERT(varchar(36),svc.public_id) AS servicePublicId,svc.service_name AS serviceName,
           CONVERT(varchar(36),r.public_id) AS roomPublicId,r.room_name AS roomName,dbo.fn_room_location(r.floor_no,r.location_description) AS roomLocation,
           a.scheduled_start_utc AS scheduledStartUtc,a.scheduled_end_utc AS scheduledEndUtc,
           CONVERT(char(5),sl.start_time_local,108) AS startTimeLocal,a.chief_complaint AS chiefComplaint
    FROM dbo.appointments a JOIN dbo.appointment_slots sl ON sl.slot_id=a.slot_id
    JOIN dbo.patients p ON p.patient_id=a.patient_id JOIN dbo.doctors d ON d.doctor_id=a.doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id JOIN dbo.services svc ON svc.service_id=a.service_id
    JOIN dbo.rooms r ON r.room_id=sl.room_id
    WHERE a.branch_id=@branch_id AND sl.service_date_local=@business_date AND a.status='CONFIRMED'
      AND NOT EXISTS(SELECT 1 FROM dbo.encounters e WHERE e.appointment_id=a.appointment_id AND e.status<>'CANCELLED')
    ORDER BY a.scheduled_start_utc,a.appointment_id;

    SELECT CONVERT(varchar(36),d.public_id) AS publicId,emp.full_name AS fullName
    FROM dbo.doctors d JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    WHERE d.is_active=1 AND emp.is_active=1 AND emp.employment_status='ACTIVE'
      AND (d.license_issued_date IS NULL OR d.license_issued_date<=@business_date)
      AND (d.license_expiry_date IS NULL OR d.license_expiry_date>=@business_date)
      AND EXISTS(SELECT 1 FROM dbo.doctor_branch_assignments a WHERE a.doctor_id=d.doctor_id
          AND a.branch_id=@branch_id AND a.is_active=1 AND a.effective_from<=@business_date
          AND (a.effective_to IS NULL OR a.effective_to>=@business_date))
    ORDER BY emp.full_name;

    SELECT CONVERT(varchar(36),public_id) AS publicId,room_code AS code,room_name AS name,dbo.fn_room_location(floor_no,location_description) AS location
    FROM dbo.rooms WHERE branch_id=@branch_id AND is_active=1 ORDER BY room_name;

    SELECT CONVERT(varchar(36),svc.public_id) AS publicId,svc.service_code AS code,svc.service_name AS name,svc.service_type AS serviceType,
           (SELECT category_name FROM dbo.service_categories WHERE service_category_id=svc.service_category_id) AS categoryName,
           CONVERT(varchar(30),bp.price_amount) AS priceAmount,bp.currency_code AS currencyCode
    FROM dbo.services svc CROSS APPLY(SELECT TOP(1) p.price_amount,p.currency_code
        FROM dbo.service_branch_prices p WHERE p.branch_id=@branch_id AND p.service_id=svc.service_id
          AND p.is_available=1 AND p.effective_from<=@business_date
          AND (p.effective_to IS NULL OR p.effective_to>=@business_date) ORDER BY p.effective_from DESC) bp
    WHERE svc.is_active=1 ORDER BY svc.service_name;

    SELECT CONVERT(varchar(36),d.public_id) AS doctorPublicId,CONVERT(varchar(36),svc.public_id) AS servicePublicId
    FROM dbo.doctor_services ds JOIN dbo.doctors d ON d.doctor_id=ds.doctor_id
    JOIN dbo.services svc ON svc.service_id=ds.service_id
    WHERE ds.is_active=1 AND d.is_active=1 AND svc.is_active=1
      AND EXISTS(SELECT 1 FROM dbo.doctor_branch_assignments a WHERE a.doctor_id=d.doctor_id
          AND a.branch_id=@branch_id AND a.is_active=1 AND a.effective_from<=@business_date
          AND (a.effective_to IS NULL OR a.effective_to>=@business_date));

    SELECT CONVERT(varchar(36),d.public_id) AS doctorPublicId,
           CONVERT(varchar(36),r.public_id) AS roomPublicId,
           CONVERT(varchar(36),svc.public_id) AS servicePublicId,
           s.starts_at_utc AS startsAtUtc,
           CONVERT(char(5),s.start_time_local,108) AS startTimeLocal
    FROM dbo.appointment_slots s
    JOIN dbo.branches b ON b.branch_id=s.branch_id AND b.is_active=1
    JOIN dbo.doctors d ON d.doctor_id=s.doctor_id AND d.is_active=1
      AND (d.license_issued_date IS NULL OR d.license_issued_date<=@business_date)
      AND (d.license_expiry_date IS NULL OR d.license_expiry_date>=@business_date)
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id AND emp.is_active=1 AND emp.employment_status='ACTIVE'
    JOIN dbo.doctor_branch_assignments dba ON dba.doctor_id=d.doctor_id AND dba.branch_id=@branch_id
      AND dba.is_active=1 AND dba.effective_from<=@business_date
      AND (dba.effective_to IS NULL OR dba.effective_to>=@business_date)
    JOIN dbo.rooms r ON r.room_id=s.room_id AND r.is_active=1
    JOIN dbo.doctor_services ds ON ds.doctor_id=d.doctor_id AND ds.is_active=1
    JOIN dbo.services svc ON svc.service_id=ds.service_id AND svc.is_active=1
    WHERE s.branch_id=@branch_id AND s.service_date_local=@business_date AND s.status='OPEN'
      AND (svc.service_type NOT IN ('CONSULTATION','LAB','IMAGING','PROCEDURE','VACCINATION')
           OR r.room_type = CASE WHEN svc.service_type='VACCINATION' THEN 'PROCEDURE' ELSE svc.service_type END)
      AND s.walk_in_encounter_id IS NULL AND s.starts_at_utc>=SYSUTCDATETIME()
      AND s.starts_at_utc<=DATEADD(MINUTE,b.walk_in_max_wait_minutes,SYSUTCDATETIME())
      AND COALESCE(ds.custom_duration_min,svc.default_duration_min)<=DATEDIFF(MINUTE,s.starts_at_utc,s.ends_at_utc)
      AND EXISTS(SELECT 1 FROM dbo.service_branch_prices bp WHERE bp.branch_id=@branch_id
          AND bp.service_id=svc.service_id AND bp.is_available=1 AND bp.effective_from<=@business_date
          AND (bp.effective_to IS NULL OR bp.effective_to>=@business_date))
      AND NOT EXISTS(SELECT 1 FROM dbo.appointments a WHERE a.slot_id=s.slot_id AND a.occupies_slot=1)
    ORDER BY s.starts_at_utc,d.public_id,r.public_id,svc.public_id;
    SELECT servicePublicId,roomPublicId,doctorPublicId,room_name AS roomName,roomLocation,doctorName,pendingCount
    FROM dbo.fn_walk_in_room_routes(@branch_id,@business_date)
    ORDER BY pendingCount,room_code,room_id;

END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_encounters
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier,
    @statuses varchar(200)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),
            @doctor_id bigint=(SELECT d.doctor_id FROM dbo.doctors d JOIN dbo.employees emp ON emp.employee_id=d.employee_id
                WHERE emp.user_id=@actor_user_id AND emp.is_active=1 AND emp.employment_status='ACTIVE' AND d.is_active=1);
    IF @branch_id IS NULL THROW 53801,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    IF @doctor_id IS NULL THROW 53260,N'Chỉ bác sĩ có hồ sơ nhân sự được xem danh sách lượt khám.',1;
    SELECT TOP(100) CONVERT(varchar(36),e.public_id) AS publicId,e.encounter_code AS code,
           e.encounter_source AS source,e.status,e.arrived_at_utc AS arrivedAtUtc,
           e.started_at_utc AS startedAtUtc,e.completed_at_utc AS completedAtUtc,e.chief_complaint AS chiefComplaint,
           CONVERT(varchar(36),p.public_id) AS patientPublicId,p.patient_code AS patientCode,
           p.full_name AS patientName,p.date_of_birth AS patientDateOfBirth,p.gender AS patientGender,
           CONVERT(varchar(36),d.public_id) AS doctorPublicId,emp.full_name AS doctorName,
           CONVERT(varchar(36),r.public_id) AS roomPublicId,r.room_name AS roomName,dbo.fn_room_location(r.floor_no,r.location_description) AS roomLocation,
           qt.display_number AS queueDisplayNumber,qt.status AS queueStatus
    FROM dbo.encounters e JOIN dbo.patients p ON p.patient_id=e.patient_id
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    LEFT JOIN dbo.rooms r ON r.room_id=e.room_id
    LEFT JOIN dbo.queue_tickets qt ON qt.encounter_id=e.encounter_id
    WHERE e.branch_id=@branch_id AND e.attending_doctor_id=@doctor_id
      AND e.status IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@statuses,','))
    ORDER BY e.arrived_at_utc DESC,e.encounter_id DESC;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_get_appointment
    @actor_user_id bigint,@appointment_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @appointment_id bigint=(SELECT appointment_id FROM dbo.appointments WHERE public_id=@appointment_public_id);
    IF @appointment_id IS NULL THROW 53745,N'Lịch hẹn không tồn tại.',1;
    EXEC dbo.sp_assert_appointment_access @actor_user_id,@appointment_id,1;
    SELECT CONVERT(varchar(36),a.public_id) AS publicId,a.appointment_code AS code,a.status,
        a.booking_channel AS bookingChannel,a.scheduled_start_utc AS scheduledStartUtc,
        a.scheduled_end_utc AS scheduledEndUtc,a.hold_expires_at_utc AS holdExpiresAtUtc,
        a.chief_complaint AS chiefComplaint,a.patient_note AS patientNote,a.cancellation_reason AS cancellationReason,
        sl.service_date_local AS serviceDateLocal,CONVERT(char(5),sl.start_time_local,108) AS startTimeLocal,
        CONVERT(char(5),sl.end_time_local,108) AS endTimeLocal,CONVERT(varchar(36),sl.public_id) AS slotPublicId,
        CONVERT(varchar(36),b.public_id) AS branchPublicId,b.branch_name AS branchName,b.timezone_name AS timezoneName,
        CONVERT(varchar(36),p.public_id) AS patientPublicId,p.patient_code AS patientCode,p.full_name AS patientName,
        CONVERT(varchar(36),d.public_id) AS doctorPublicId,e.full_name AS doctorName,
        CONVERT(varchar(36),svc.public_id) AS servicePublicId,svc.service_code AS serviceCode,svc.service_name AS serviceName,
        r.room_name AS roomName,dbo.fn_room_location(r.floor_no,r.location_description) AS roomLocation,a.row_ver AS rowVersion
    FROM dbo.appointments a JOIN dbo.appointment_slots sl ON sl.slot_id=a.slot_id
    JOIN dbo.branches b ON b.branch_id=a.branch_id JOIN dbo.patients p ON p.patient_id=a.patient_id
    JOIN dbo.doctors d ON d.doctor_id=a.doctor_id JOIN dbo.employees e ON e.employee_id=d.employee_id
    JOIN dbo.services svc ON svc.service_id=a.service_id JOIN dbo.rooms r ON r.room_id=sl.room_id
    WHERE a.appointment_id=@appointment_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_admin_appointments
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier,
    @service_date_local date,
    @status varchar(20)=NULL,
    @query nvarchar(100)=NULL,
    @service_date_to date=NULL,
    @overdue_only bit=0
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id),
            @doctor_only bit = 0, @doctor_id bigint;
    IF @branch_id IS NULL THROW 53740,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'APPOINTMENTS_MANAGE',@branch_id;
    SET @service_date_to=COALESCE(@service_date_to,@service_date_local);
    IF @service_date_local IS NULL OR @service_date_to<@service_date_local
       OR DATEDIFF(DAY,@service_date_local,@service_date_to)>30
        THROW 53700,N'Khoảng ngày tra cứu tối đa 31 ngày.',1;
    IF EXISTS (SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles role ON role.role_id = ur.role_id
               WHERE ur.user_id = @actor_user_id AND role.role_code = 'DOCTOR' AND ur.is_active = 1
                 AND ur.valid_from_utc <= SYSUTCDATETIME()
                 AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc > SYSUTCDATETIME())
                 AND (ur.branch_id IS NULL OR ur.branch_id = @branch_id))
       AND NOT EXISTS (SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles role ON role.role_id = ur.role_id
                       WHERE ur.user_id = @actor_user_id AND role.role_code IN ('ADMIN','MANAGER','RECEPTIONIST')
                         AND ur.is_active = 1 AND ur.valid_from_utc <= SYSUTCDATETIME()
                         AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc > SYSUTCDATETIME())
                         AND (ur.branch_id IS NULL OR ur.branch_id = @branch_id))
    BEGIN
        SET @doctor_only = 1;
        SELECT @doctor_id = d.doctor_id FROM dbo.doctors d
        JOIN dbo.employees emp ON emp.employee_id = d.employee_id WHERE emp.user_id = @actor_user_id;
    END;
    SELECT TOP(201) CONVERT(varchar(36),a.public_id) AS publicId,a.appointment_code AS code,a.status,
        a.booking_channel AS bookingChannel,a.scheduled_start_utc AS scheduledStartUtc,
        a.scheduled_end_utc AS scheduledEndUtc,a.hold_expires_at_utc AS holdExpiresAtUtc,
        a.chief_complaint AS chiefComplaint,a.patient_note AS patientNote,a.cancellation_reason AS cancellationReason,
        sl.service_date_local AS serviceDateLocal,CONVERT(char(5),sl.start_time_local,108) AS startTimeLocal,
        CONVERT(char(5),sl.end_time_local,108) AS endTimeLocal,CONVERT(varchar(36),sl.public_id) AS slotPublicId,
        CONVERT(varchar(36),b.public_id) AS branchPublicId,b.branch_name AS branchName,b.timezone_name AS timezoneName,
        CONVERT(varchar(36),p.public_id) AS patientPublicId,p.patient_code AS patientCode,p.full_name AS patientName,
        CONVERT(varchar(36),d.public_id) AS doctorPublicId,e.full_name AS doctorName,
        CONVERT(varchar(36),svc.public_id) AS servicePublicId,svc.service_code AS serviceCode,svc.service_name AS serviceName,
        r.room_name AS roomName,dbo.fn_room_location(r.floor_no,r.location_description) AS roomLocation,a.row_ver AS rowVersion
    FROM dbo.appointments a JOIN dbo.appointment_slots sl ON sl.slot_id=a.slot_id
    JOIN dbo.branches b ON b.branch_id=a.branch_id JOIN dbo.patients p ON p.patient_id=a.patient_id
    JOIN dbo.doctors d ON d.doctor_id=a.doctor_id JOIN dbo.employees e ON e.employee_id=d.employee_id
    JOIN dbo.services svc ON svc.service_id=a.service_id JOIN dbo.rooms r ON r.room_id=sl.room_id
    WHERE a.branch_id=@branch_id AND sl.service_date_local BETWEEN @service_date_local AND @service_date_to
      AND (@overdue_only=0 OR (a.status='CONFIRMED' AND a.scheduled_end_utc<=SYSUTCDATETIME()))
      AND (@doctor_only = 0 OR a.doctor_id = @doctor_id)
      AND (@status IS NULL OR a.status=@status)
      AND (@query IS NULL OR a.appointment_code LIKE '%'+CONVERT(varchar(100),@query)+'%'
           OR p.patient_code LIKE '%'+CONVERT(varchar(100),@query)+'%' OR p.full_name LIKE N'%'+@query+N'%')
    ORDER BY a.scheduled_start_utc,a.appointment_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_service_prepayments
    @actor_user_id bigint,@branch_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1);
    IF @branch_id IS NULL THROW 53810,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    SELECT TOP (200) CONVERT(varchar(36),es.public_id) AS publicId,
           CONVERT(varchar(36),e.public_id) AS encounterPublicId,e.encounter_code AS encounterCode,
           p.full_name AS patientName,p.patient_code AS patientCode,
           es.service_name_snapshot AS serviceName,es.service_code_snapshot AS serviceCode,
           CONVERT(varchar(30),es.line_amount) AS amount,es.status,
           q.display_number AS displayNumber,d_emp.full_name AS doctorName,
           CONVERT(varchar(36),dest.public_id) AS destinationRoomPublicId,es.destination_room_name_snapshot AS destinationRoomName,
           es.destination_location_snapshot AS destinationRoomLocation,
           pay.payment_number AS paymentNumber,pay.paid_at_utc AS paidAtUtc
    FROM dbo.encounter_services es
    LEFT JOIN dbo.rooms dest ON dest.room_id=es.destination_room_id
    JOIN dbo.encounters e ON e.encounter_id=es.encounter_id
    JOIN dbo.patients p ON p.patient_id=e.patient_id
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees d_emp ON d_emp.employee_id=d.employee_id
    LEFT JOIN dbo.queue_tickets q ON q.encounter_id=e.encounter_id
    LEFT JOIN dbo.encounter_service_prepayments esp ON esp.encounter_service_id=es.encounter_service_id
    LEFT JOIN dbo.payments pay ON pay.payment_id=esp.payment_id AND pay.status='SUCCEEDED'
    WHERE e.branch_id=@branch_id AND e.status IN ('IN_PROGRESS','COMPLETED','SIGNED') AND es.requires_prepayment=1
      AND es.status IN ('ORDERED','IN_PROGRESS','COMPLETED')
    ORDER BY CASE WHEN pay.payment_id IS NULL THEN 0 ELSE 1 END,es.ordered_at_utc DESC;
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
        es.status,es.notes,es.requires_prepayment AS requiresPrepayment,p.payment_number AS prepaymentNumber,
        p.paid_at_utc AS prepaidAtUtc,es.result_schema_snapshot_json AS resultSchemaJson,
        e.encounter_code AS encounterCode,pat.patient_code AS patientCode,pat.full_name AS patientName,
        pat.date_of_birth AS dateOfBirth,pat.gender,es.destination_room_name_snapshot AS roomName,q.display_number AS displayNumber
    FROM dbo.encounter_services es LEFT JOIN dbo.rooms dest ON dest.room_id=es.destination_room_id JOIN dbo.services svc ON svc.service_id=es.service_id JOIN dbo.encounters e ON e.encounter_id=es.encounter_id
    JOIN dbo.patients pat ON pat.patient_id=e.patient_id LEFT JOIN dbo.rooms r ON r.room_id=e.room_id
    LEFT JOIN dbo.queue_tickets q ON q.encounter_id=e.encounter_id
    LEFT JOIN dbo.encounter_service_prepayments esp ON esp.encounter_service_id=es.encounter_service_id
    LEFT JOIN dbo.payments p ON p.payment_id=esp.payment_id AND p.status='SUCCEEDED'
    WHERE @kind IN ('LAB_TECH','TECHNICIAN') AND e.branch_id=@branch_id AND e.status='IN_PROGRESS'
      AND es.status IN ('ORDERED','IN_PROGRESS') AND es.service_type_snapshot IN ('LAB','IMAGING','PROCEDURE')
    ORDER BY es.ordered_at_utc,es.encounter_service_id;
    DECLARE @entity_id varchar(100)=(SELECT CONVERT(varchar(36),public_id) FROM dbo.branches WHERE branch_id=@branch_id);
    EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'CARE_WORKSPACE_VIEWED','BRANCH',@entity_id;
END;
GO
