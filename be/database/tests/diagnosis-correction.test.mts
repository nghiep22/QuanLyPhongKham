import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { closeSqlPool, getSqlPool } from '../../services/clinic-service/src/infrastructure/database/sql-database.js';

// Run after 20261208_clinical_diagnosis_correction.sql. Every fixture rolls back.
const pool = await getSqlPool();
try {
  for (const scenario of ['promote', 'stale', 'completed', 'other-doctor', 'foreign-diagnosis', 'duplicate-code']) {
    const suffix = randomUUID().replaceAll('-', '').slice(0, 16);
    const result = await pool.request().input('suffix', suffix).input('scenario', scenario).query(`
      SET NOCOUNT ON; SET XACT_ABORT ON;
      BEGIN TRY
        BEGIN TRANSACTION;
        INSERT dbo.users(username,password_hash,display_name) VALUES(CONCAT('dc-admin-',@suffix),'fixture',N'QA');
        DECLARE @admin bigint=SCOPE_IDENTITY();
        INSERT dbo.user_roles(user_id,role_id,granted_by_user_id) SELECT @admin,role_id,@admin FROM dbo.roles WHERE role_code='ADMIN';
        EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin;
        INSERT dbo.branches(branch_code,branch_name,address_line,timezone_name) VALUES(CONCAT('DC',@suffix),N'QA',N'QA','SE Asia Standard Time');
        DECLARE @branch bigint=SCOPE_IDENTITY();
        INSERT dbo.users(username,password_hash,display_name) VALUES(CONCAT('dc-doctor-',@suffix),'fixture',N'QA');
        DECLARE @user bigint=SCOPE_IDENTITY();
        INSERT dbo.user_roles(user_id,role_id,branch_id,granted_by_user_id)
          SELECT @user,role_id,@branch,@admin FROM dbo.roles WHERE role_code='DOCTOR';
        INSERT dbo.employees(user_id,primary_branch_id,employee_code,employee_type,full_name,hire_date)
          VALUES(@user,@branch,CONCAT('D',@suffix),'DOCTOR',N'QA','20260101');
        DECLARE @emp bigint=SCOPE_IDENTITY();
        INSERT dbo.doctors(employee_id,medical_license_no) VALUES(@emp,CONCAT('DC',@suffix));
        DECLARE @doc bigint=SCOPE_IDENTITY();
        INSERT dbo.doctor_branch_assignments(doctor_id,branch_id,effective_from) VALUES(@doc,@branch,'20200101');
        INSERT dbo.patients(patient_code,registration_branch_id,full_name,date_of_birth,gender)
          VALUES(CONCAT('P',@suffix),@branch,N'QA','19900101','OTHER');
        DECLARE @patient bigint=SCOPE_IDENTITY();
        INSERT dbo.encounters(encounter_code,branch_id,patient_id,attending_doctor_id,encounter_source,status,arrived_at_utc,created_by_user_id)
          VALUES(CONCAT('E',@suffix),@branch,@patient,@doc,'WALK_IN','WAITING',SYSUTCDATETIME(),@admin);
        DECLARE @enc bigint=SCOPE_IDENTITY(),@enc_public uniqueidentifier,@version binary(8),@diagnosis uniqueidentifier,@target uniqueidentifier;
        UPDATE dbo.encounters SET status='IN_PROGRESS',started_at_utc=SYSUTCDATETIME(),is_in_progress=1 WHERE encounter_id=@enc;
        INSERT dbo.encounter_diagnoses(encounter_id,diagnosis_code_snapshot,diagnosis_name_snapshot,diagnosis_type,is_primary,recorded_by_user_id)
          VALUES(@enc,'R51',N'Provisional headache','PROVISIONAL',1,@user),(@enc,'J06',N'Infection','FINAL',0,@user);
        SELECT @diagnosis=public_id FROM dbo.encounter_diagnoses WHERE encounter_id=@enc AND diagnosis_code_snapshot='J06';
        SELECT @enc_public=public_id,@version=row_ver FROM dbo.encounters WHERE encounter_id=@enc;
        SET @target=@diagnosis;
        DECLARE @actor bigint=@user,@code varchar(30)='J06.9';
        IF @scenario='stale' UPDATE dbo.encounters SET updated_at_utc=SYSUTCDATETIME() WHERE encounter_id=@enc;
        IF @scenario='completed' UPDATE dbo.encounters SET status='COMPLETED',completed_at_utc=SYSUTCDATETIME(),is_in_progress=0 WHERE encounter_id=@enc;
        IF @scenario='other-doctor' SET @actor=@admin;
        IF @scenario='foreign-diagnosis' SET @target=NEWID();
        IF @scenario='duplicate-code' SET @code='R51';
        EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@actor;
        EXEC dbo.sp_clinic_update_diagnosis @actor_user_id=@actor,@encounter_public_id=@enc_public,@diagnosis_public_id=@target,
          @expected_row_ver=@version,@diagnosis_code=@code,@diagnosis_name=N'Final infection',@diagnosis_type='FINAL',
          @is_primary=1,@reason=N'Corrected after test results';
        IF @scenario<>'promote' THROW 55995,N'Invalid correction unexpectedly succeeded.',1;
        IF (SELECT COUNT(*) FROM dbo.encounter_diagnoses WHERE encounter_id=@enc AND is_primary=1)<>1
          OR NOT EXISTS(SELECT 1 FROM dbo.encounter_diagnoses WHERE public_id=@diagnosis AND is_primary=1 AND diagnosis_code_snapshot='J06.9')
          OR EXISTS(SELECT 1 FROM dbo.encounters WHERE encounter_id=@enc AND row_ver=@version)
          THROW 55995,N'Primary diagnosis or rowversion was not updated.',1;
        IF NOT EXISTS(SELECT 1 FROM dbo.audit_logs WHERE action_code='ENCOUNTER_DIAGNOSIS_CORRECTED' AND entity_id=CONVERT(varchar(36),@diagnosis))
          THROW 55995,N'Correction audit is missing.',1;
        ROLLBACK TRANSACTION;
        SELECT 0 AS errorNumber;
      END TRY BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        SELECT ERROR_NUMBER() AS errorNumber;
      END CATCH;
    `);
    const expected: Record<string, number[]> = { promote: [0], stale: [53930], completed: [53227], 'other-doctor': [53226], 'foreign-diagnosis': [53803], 'duplicate-code': [2601, 2627] };
    assert.ok(expected[scenario]!.includes(Number(result.recordset[0].errorNumber)), `${scenario}: ${result.recordset[0].errorNumber}`);
    console.log(`PASS ${scenario}`);
  }
} finally { await closeSqlPool(); }
