SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE dbo.sp_clinic_update_diagnosis
    @actor_user_id bigint,@encounter_public_id uniqueidentifier,@diagnosis_public_id uniqueidentifier,
    @expected_row_ver varbinary(8),@diagnosis_code varchar(30),@diagnosis_name nvarchar(500),
    @diagnosis_type varchar(20),@is_primary bit,@reason nvarchar(500),@notes nvarchar(1000)=NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF LEN(TRIM(COALESCE(@reason,N'')))<10 OR NULLIF(TRIM(@diagnosis_code),'') IS NULL
      OR LEN(TRIM(COALESCE(@diagnosis_name,N'')))<2 OR @diagnosis_type NOT IN ('PROVISIONAL','DIFFERENTIAL','FINAL')
      OR @diagnosis_type IS NULL OR @is_primary IS NULL OR @expected_row_ver IS NULL
      THROW 53229,N'Thông tin sửa chẩn đoán không hợp lệ.',1;
    BEGIN TRY
      BEGIN TRANSACTION;
      DECLARE @id bigint,@branch bigint,@doctor_user bigint,@status varchar(20),@version binary(8),@diagnosis bigint;
      SELECT @id=e.encounter_id,@branch=e.branch_id,@doctor_user=emp.user_id,@status=e.status,@version=e.row_ver
      FROM dbo.encounters e WITH(UPDLOCK,HOLDLOCK)
      JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
      JOIN dbo.employees emp ON emp.employee_id=d.employee_id WHERE e.public_id=@encounter_public_id;
      IF @id IS NULL THROW 53802,N'Lượt khám không tồn tại.',1;
      EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch;
      IF @doctor_user IS NULL OR @doctor_user<>@actor_user_id THROW 53226,N'Chỉ bác sĩ phụ trách được sửa chẩn đoán.',1;
      IF @status<>'IN_PROGRESS' THROW 53227,N'Chỉ được sửa chẩn đoán khi đang khám.',1;
      IF @version<>@expected_row_ver THROW 53930,N'Hồ sơ đã thay đổi. Tải lại để đối chiếu.',1;
      SELECT @diagnosis=encounter_diagnosis_id FROM dbo.encounter_diagnoses WITH(UPDLOCK,HOLDLOCK)
        WHERE encounter_id=@id AND public_id=@diagnosis_public_id;
      IF @diagnosis IS NULL THROW 53803,N'Chẩn đoán không thuộc lượt khám.',1;
      DECLARE @before nvarchar(max)=(SELECT public_id,diagnosis_code_snapshot,diagnosis_name_snapshot,diagnosis_type,is_primary,notes
        FROM dbo.encounter_diagnoses WHERE encounter_id=@id ORDER BY encounter_diagnosis_id FOR JSON PATH,INCLUDE_NULL_VALUES);
      -- Demote first to preserve the unique filtered primary-diagnosis index.
      IF @is_primary=1 UPDATE dbo.encounter_diagnoses SET is_primary=0 WHERE encounter_id=@id AND is_primary=1;
      UPDATE dbo.encounter_diagnoses SET diagnosis_catalog_id=NULL,diagnosis_code_snapshot=TRIM(@diagnosis_code),
        diagnosis_name_snapshot=TRIM(@diagnosis_name),diagnosis_type=@diagnosis_type,is_primary=@is_primary,notes=@notes
        WHERE encounter_diagnosis_id=@diagnosis;
      UPDATE dbo.encounters SET updated_at_utc=SYSUTCDATETIME() WHERE encounter_id=@id;
      DECLARE @after nvarchar(max)=(SELECT public_id,diagnosis_code_snapshot,diagnosis_name_snapshot,diagnosis_type,is_primary,notes
        FROM dbo.encounter_diagnoses WHERE encounter_id=@id ORDER BY encounter_diagnosis_id FOR JSON PATH,INCLUDE_NULL_VALUES),
        @audit nvarchar(max),@entity varchar(100)=CONVERT(varchar(36),@diagnosis_public_id);
      SET @audit=(SELECT @reason AS reason,JSON_QUERY(@before) AS beforeDiagnoses,JSON_QUERY(@after) AS afterDiagnoses FOR JSON PATH,WITHOUT_ARRAY_WRAPPER);
      EXEC dbo.sp_write_audit @actor_user_id,@branch,'ENCOUNTER_DIAGNOSIS_CORRECTED','ENCOUNTER_DIAGNOSIS',@entity,NULL,@audit;
      COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO
GRANT EXECUTE ON dbo.sp_clinic_update_diagnosis TO clinic_api_executor;
GO

-- Adding a diagnosis also invalidates concurrent correction snapshots.
CREATE OR ALTER PROCEDURE dbo.sp_add_encounter_diagnosis
    @actor_user_id bigint,
    @encounter_id bigint,
    @diagnosis_catalog_id bigint=NULL,
    @diagnosis_code varchar(30),
    @diagnosis_name nvarchar(500),
    @diagnosis_type varchar(20)='FINAL',
    @is_primary bit=0,
    @notes nvarchar(1000)=NULL,
    @encounter_diagnosis_id bigint OUTPUT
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
        THROW 53226,N'Chỉ bác sĩ phụ trách được ghi chẩn đoán.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM dbo.encounters WITH (UPDLOCK,HOLDLOCK)
                       WHERE encounter_id=@encounter_id AND status='IN_PROGRESS')
            THROW 53227,N'Lượt khám không ở trạng thái IN_PROGRESS.',1;
        IF @is_primary=1 AND EXISTS (SELECT 1 FROM dbo.encounter_diagnoses WITH (UPDLOCK,HOLDLOCK)
                                    WHERE encounter_id=@encounter_id AND is_primary=1)
            THROW 53228,N'Lượt khám đã có chẩn đoán chính.',1;
        IF @diagnosis_catalog_id IS NOT NULL
        BEGIN
            SELECT @diagnosis_code=diagnosis_code,@diagnosis_name=diagnosis_name
            FROM dbo.diagnosis_catalog WHERE diagnosis_catalog_id=@diagnosis_catalog_id AND is_active=1;
            IF @@ROWCOUNT=0 THROW 53229,N'Mã chẩn đoán danh mục không hợp lệ.',1;
        END;
        INSERT dbo.encounter_diagnoses
            (encounter_id,diagnosis_catalog_id,diagnosis_code_snapshot,diagnosis_name_snapshot,
             diagnosis_type,is_primary,notes,recorded_by_user_id)
        VALUES
            (@encounter_id,@diagnosis_catalog_id,@diagnosis_code,@diagnosis_name,
             @diagnosis_type,@is_primary,@notes,@actor_user_id);
        SET @encounter_diagnosis_id=SCOPE_IDENTITY();
        UPDATE dbo.encounters SET updated_at_utc=SYSUTCDATETIME() WHERE encounter_id=@encounter_id;
        DECLARE @entity_id varchar(100);
        SELECT @entity_id=CONVERT(varchar(36),public_id) FROM dbo.encounter_diagnoses WHERE encounter_diagnosis_id=@encounter_diagnosis_id;
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'ENCOUNTER_DIAGNOSIS_ADDED',
             'ENCOUNTER_DIAGNOSIS',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO
