-- Local QA fixture for the browser test: enter 2, correct to 1, dispense once.
-- Retained for audit. Re-running does not create another prescription.
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
IF DB_NAME() <> N'PrivateClinicManagement' THROW 51000, N'Use the local QA database.', 1;
IF NOT EXISTS (SELECT 1 FROM dbo.encounters WHERE encounter_code='QA-RX-RETRY-20261130')
BEGIN
    BEGIN TRANSACTION;
    DECLARE @actor bigint=(SELECT user_id FROM dbo.users WHERE username='d26.doctor.08');
    DECLARE @doctor bigint=(SELECT d.doctor_id FROM dbo.doctors d JOIN dbo.employees e ON e.employee_id=d.employee_id WHERE e.user_id=@actor);
    DECLARE @branch bigint=(SELECT branch_id FROM dbo.branches WHERE branch_code='MAIN');
    DECLARE @medicine bigint=(SELECT medicine_id FROM dbo.medicines WHERE medicine_code='D26-MED-11');
    IF @actor IS NULL OR @doctor IS NULL OR @branch IS NULL OR @medicine IS NULL
        THROW 51001, N'Missing demo prerequisites.', 1;
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@actor;
    INSERT dbo.patients(patient_code,registration_branch_id,full_name,date_of_birth,gender)
        VALUES('QA-RX-RETRY-20261130',@branch,N'QA cấp thuốc sửa số lượng','19900101','OTHER');
    DECLARE @patient bigint=SCOPE_IDENTITY();
    INSERT dbo.encounters(encounter_code,branch_id,patient_id,attending_doctor_id,encounter_source,status,arrived_at_utc,created_by_user_id)
        VALUES('QA-RX-RETRY-20261130',@branch,@patient,@doctor,'WALK_IN','WAITING',SYSUTCDATETIME(),@actor);
    DECLARE @encounter bigint=SCOPE_IDENTITY();
    UPDATE dbo.encounters SET status='IN_PROGRESS',started_at_utc=SYSUTCDATETIME(),is_in_progress=1 WHERE encounter_id=@encounter;
    DECLARE @rx bigint,@item bigint;
    EXEC dbo.sp_create_prescription @actor_user_id=@actor,@encounter_id=@encounter,@valid_days=7,
        @clinical_notes=N'Ca mô phỏng QA: thử vượt 2 rồi sửa 1 trong cùng tab.',@prescription_id=@rx OUTPUT;
    EXEC dbo.sp_add_prescription_item @actor_user_id=@actor,@prescription_id=@rx,@medicine_id=@medicine,
        @prescribed_quantity=1,@dose=N'1 viên',@frequency=N'Ca mô phỏng QA',
        @usage_instruction=N'Dữ liệu kiểm thử phần mềm, không sử dụng điều trị.',@prescription_item_id=@item OUTPUT;
    EXEC dbo.sp_issue_prescription @actor_user_id=@actor,@prescription_id=@rx;
    COMMIT TRANSACTION;
END;
-- Run again after the browser completes dispensing to release the demo doctor's queue.
SELECT @encounter=e.encounter_id,@actor=emp.user_id
FROM dbo.encounters e JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
JOIN dbo.employees emp ON emp.employee_id=d.employee_id
WHERE e.encounter_code='QA-RX-RETRY-20261130' AND e.status='IN_PROGRESS'
  AND EXISTS(SELECT 1 FROM dbo.prescriptions p WHERE p.encounter_id=e.encounter_id AND p.status='DISPENSED');
IF @encounter IS NOT NULL AND EXISTS(SELECT 1 FROM dbo.encounters WHERE encounter_id=@encounter AND status='IN_PROGRESS')
  AND EXISTS(SELECT 1 FROM dbo.prescriptions WHERE encounter_id=@encounter AND status='DISPENSED')
BEGIN
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@actor;
    DECLARE @diagnosis bigint;
    EXEC dbo.sp_add_encounter_diagnosis @actor_user_id=@actor,@encounter_id=@encounter,
        @diagnosis_code='QA_TEST',@diagnosis_name=N'Ca mô phỏng kiểm thử phần mềm, không phải chẩn đoán điều trị',
        @is_primary=1,@encounter_diagnosis_id=@diagnosis OUTPUT;
    EXEC dbo.sp_complete_encounter @actor_user_id=@actor,@encounter_id=@encounter;
END;
EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=NULL;
SELECT p.public_id,p.prescription_code,p.status,e.encounter_code
FROM dbo.prescriptions p JOIN dbo.encounters e ON e.encounter_id=p.encounter_id
WHERE e.encounter_code='QA-RX-RETRY-20261130';
