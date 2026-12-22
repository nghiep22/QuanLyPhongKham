import assert from 'node:assert/strict';
import { closeSqlPool, getSqlPool, sql } from '../../services/clinic-service/src/infrastructure/database/sql-database.js';

// Run with npx tsx be/database/tests/clinical-care.test.mts. All fixture writes roll back.
const pool = await getSqlPool();
const transaction = new sql.Transaction(pool);
await transaction.begin();
try {
  const fixture = await transaction.request().query(`
    SET NOCOUNT ON;
    DECLARE @suffix varchar(16)=LEFT(REPLACE(CONVERT(varchar(36),NEWID()),'-',''),16);
    INSERT dbo.users(username,password_hash,display_name) VALUES(CONCAT('care-admin-',@suffix),'fixture',N'QA');
    DECLARE @admin bigint=SCOPE_IDENTITY();
    INSERT dbo.user_roles(user_id,role_id,granted_by_user_id) SELECT @admin,role_id,@admin FROM dbo.roles WHERE role_code='ADMIN';
    EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin;
    INSERT dbo.branches(branch_code,branch_name,address_line,timezone_name)
      VALUES(CONCAT('CA',@suffix),N'Care QA',N'QA','SE Asia Standard Time');
    DECLARE @branch bigint=SCOPE_IDENTITY();
    INSERT dbo.branches(branch_code,branch_name,address_line,timezone_name)
      VALUES(CONCAT('CB',@suffix),N'Other QA',N'QA','SE Asia Standard Time');
    DECLARE @other bigint=SCOPE_IDENTITY();
    INSERT dbo.users(username,password_hash,display_name) VALUES(CONCAT('care-nurse-',@suffix),'fixture',N'Nurse QA');
    DECLARE @nurse bigint=SCOPE_IDENTITY();
    INSERT dbo.users(username,password_hash,display_name) VALUES(CONCAT('care-lab-',@suffix),'fixture',N'Lab QA');
    DECLARE @lab bigint=SCOPE_IDENTITY();
    INSERT dbo.employees(user_id,primary_branch_id,employee_code,employee_type,full_name,hire_date)
      VALUES(@nurse,@branch,CONCAT('N',@suffix),'NURSE',N'Nurse QA','20260101'),
            (@lab,@branch,CONCAT('L',@suffix),'LAB_TECH',N'Lab QA','20260101');
    INSERT dbo.employees(primary_branch_id,employee_code,employee_type,full_name,hire_date)
      VALUES(@branch,CONCAT('D',@suffix),'DOCTOR',N'Doctor QA','20260101');
    DECLARE @employee bigint=SCOPE_IDENTITY();
    INSERT dbo.doctors(employee_id,medical_license_no) VALUES(@employee,CONCAT('CARE',@suffix));
    DECLARE @doctor bigint=SCOPE_IDENTITY();
    INSERT dbo.doctor_branch_assignments(doctor_id,branch_id,effective_from) VALUES(@doctor,@branch,'20200101'),(@doctor,@other,'20200101');
    INSERT dbo.user_roles(user_id,role_id,branch_id,granted_by_user_id)
      SELECT @nurse,role_id,@branch,@admin FROM dbo.roles WHERE role_code='NURSE';
    INSERT dbo.user_roles(user_id,role_id,branch_id,granted_by_user_id)
      SELECT @lab,role_id,@branch,@admin FROM dbo.roles WHERE role_code='LAB_TECH';
    INSERT dbo.patients(patient_code,registration_branch_id,full_name,date_of_birth,gender)
      VALUES(CONCAT('P',@suffix),@branch,N'Care QA','19900101','OTHER');
    DECLARE @patient bigint=SCOPE_IDENTITY();
    INSERT dbo.encounters(encounter_code,branch_id,patient_id,attending_doctor_id,encounter_source,status,
      arrived_at_utc,created_by_user_id)
      VALUES(CONCAT('E',@suffix),@branch,@patient,@doctor,'WALK_IN','WAITING',SYSUTCDATETIME(),@admin);
    DECLARE @encounter bigint=SCOPE_IDENTITY();
    UPDATE dbo.encounters SET status='IN_PROGRESS',started_at_utc=SYSUTCDATETIME(),is_in_progress=1 WHERE encounter_id=@encounter;
    INSERT dbo.encounters(encounter_code,branch_id,patient_id,attending_doctor_id,encounter_source,status,arrived_at_utc,created_by_user_id)
      VALUES(CONCAT('F',@suffix),@other,@patient,@doctor,'WALK_IN','WAITING',SYSUTCDATETIME(),@admin);
    DECLARE @service bigint=(SELECT TOP(1) service_id FROM dbo.services WHERE service_type='LAB');
    INSERT dbo.encounter_services(encounter_id,service_id,service_code_snapshot,service_name_snapshot,service_type_snapshot,
      quantity,unit_price_snapshot,ordered_by_user_id)
      VALUES(@encounter,@service,'QA-LAB',N'Care lab QA','LAB',1,180000,@admin);
    DECLARE @order bigint=SCOPE_IDENTITY();
    INSERT dbo.payments(payment_number,branch_id,patient_id,amount,payment_method,idempotency_key,received_by_user_id)
      VALUES(CONCAT('PAY',@suffix),@branch,@patient,180000,'CASH',NEWID(),@admin);
    INSERT dbo.encounter_service_prepayments(encounter_service_id,payment_id) VALUES(@order,SCOPE_IDENTITY());
    INSERT dbo.invoices(invoice_number,encounter_id,patient_id,branch_id,subtotal_amount,created_by_user_id)
      VALUES(CONCAT('INV',@suffix),@encounter,@patient,@branch,183000,@admin);
    SELECT @admin AS adminId,@nurse AS nurseId,@lab AS labId,@branch AS branchId,
      (SELECT public_id FROM dbo.encounters WHERE encounter_id=@encounter) AS encounterId,
      (SELECT public_id FROM dbo.encounter_services WHERE encounter_service_id=@order) AS serviceId,
      (SELECT public_id FROM dbo.invoices WHERE invoice_id=SCOPE_IDENTITY()) AS invoiceId;
  `);
  const ids = fixture.recordset[0];
  async function actor(id: number) {
    await transaction.request().input('id', sql.BigInt, id).query("EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@id;");
  }
  async function workspace(id: number) {
    await actor(id);
    return transaction.request().input('actor_user_id', sql.BigInt, id).execute('dbo.sp_clinic_care_workspace');
  }
  if (process.argv[2] === 'lab-vitals') {
  await actor(ids.labId);
  await assert.rejects(transaction.request().input('actor_user_id', sql.BigInt, ids.labId)
    .input('encounter_public_id', sql.UniqueIdentifier, ids.encounterId).input('pulse_bpm', sql.SmallInt, 72)
    .output('vital_sign_public_id', sql.UniqueIdentifier).execute('dbo.sp_clinic_add_vital_signs'),
  (e: { number?: number }) => e.number === 53224);
    console.log('PASS technician cannot record nurse vital signs');
  } else {
  const nurse = await workspace(ids.nurseId);
  const nurseSets = nurse.recordsets as unknown as Array<Array<Record<string, unknown>>>;
  assert.equal(nurseSets[0][0].role, 'NURSE');
  assert.equal(nurseSets[1].length, 1, 'only the active encounter at the assigned branch');
  assert.equal(nurseSets[2].length, 0, 'nurse receives no technician service work');
  const lab = await workspace(ids.labId);
  const labSets = lab.recordsets as unknown as Array<Array<Record<string, unknown>>>;
  assert.equal(labSets[1].length, 0, 'technician receives no nursing records');
  assert.equal(labSets[2].length, 1);
  await assert.rejects(workspace(ids.adminId), (e: { number?: number }) => e.number === 53224);
  await actor(ids.nurseId);
  const vital = () => transaction.request().input('actor_user_id', sql.BigInt, ids.nurseId)
    .input('encounter_public_id', sql.UniqueIdentifier, ids.encounterId).input('pulse_bpm', sql.SmallInt, 72)
    .output('vital_sign_public_id', sql.UniqueIdentifier).execute('dbo.sp_clinic_add_vital_signs');
  assert.ok((await vital()).output.vital_sign_public_id);
  const finalize = (id: number) => transaction.request().input('actor_user_id', sql.BigInt, id)
    .input('encounter_service_public_id', sql.UniqueIdentifier, ids.serviceId).input('summary', sql.NVarChar(sql.MAX), 'QA result')
    .output('service_result_public_id', sql.UniqueIdentifier).execute('dbo.sp_clinic_finalize_service_result');
  await actor(ids.labId);
  await finalize(ids.labId);
  const after = await workspace(ids.labId);
  const finished = (after.recordsets as unknown as Array<Array<Record<string, unknown>>>)[2];
  assert.equal(finished.filter((row) => row.status !== 'COMPLETED').length, 0, 'completed result leaves the pending work');
  // Kết quả do chính kỹ thuật viên nhập vẫn hiện để đính chính khi lượt còn đang khám.
  assert.deepEqual(finished.map((row) => [row.status, row.resultSummary, row.resultVersion]), [['COMPLETED', 'QA result', 1]]);
  await actor(ids.adminId);
  const bill = await transaction.request().input('actor_user_id', sql.BigInt, ids.adminId)
    .input('invoice_public_id', sql.UniqueIdentifier, ids.invoiceId).execute('dbo.sp_clinic_get_invoice');
  assert.equal(bill.recordset[0].unappliedPrepaymentAmount, '180000.00');
  assert.equal(bill.recordset[0].estimatedBalanceDue, '3000.00');
  await transaction.request().input('id', sql.UniqueIdentifier, ids.invoiceId)
    .query('UPDATE dbo.invoices SET subtotal_amount=100000 WHERE public_id=@id;');
  const overpaid = await transaction.request().input('actor_user_id', sql.BigInt, ids.adminId)
    .input('invoice_public_id', sql.UniqueIdentifier, ids.invoiceId).execute('dbo.sp_clinic_get_invoice');
  assert.equal(overpaid.recordset[0].unappliedPrepaymentAmount, '180000.00');
  assert.equal(overpaid.recordset[0].estimatedBalanceDue, '0.00', 'overpayment is not a negative collection');
  await transaction.request().input('id', sql.UniqueIdentifier, ids.invoiceId).query(`
    UPDATE esp SET applied_invoice_id=i.invoice_id FROM dbo.encounter_service_prepayments esp
    JOIN dbo.encounter_services es ON es.encounter_service_id=esp.encounter_service_id
    JOIN dbo.invoices i ON i.encounter_id=es.encounter_id WHERE i.public_id=@id;
  `);
  const applied = await transaction.request().input('actor_user_id', sql.BigInt, ids.adminId)
    .input('invoice_public_id', sql.UniqueIdentifier, ids.invoiceId).execute('dbo.sp_clinic_get_invoice');
  assert.equal(applied.recordset[0].unappliedPrepaymentAmount, '0.00', 'allocated prepayments are excluded');
  await actor(ids.nurseId);
  await assert.rejects(finalize(ids.nurseId), (e: { number?: number }) => e.number === 53259);
  console.log('PASS care role isolation, vital signs, result finalization, draft prepayment preview');
  }
} finally {
  await transaction.rollback().catch(() => {});
  await pool.request().query("EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=NULL; EXEC sys.sp_set_session_context @key=N'branch_id',@value=NULL;");
  await closeSqlPool();
}
