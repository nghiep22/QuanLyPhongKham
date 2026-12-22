import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { closeSqlPool, getSqlPool } from '../../services/clinic-service/src/infrastructure/database/sql-database.js';

// Dùng lại fixture FEFO tới bước bắt đầu khám; mọi ca đều rollback, không để lại dữ liệu.
const read = (path: string) => readFileSync(new URL(path, import.meta.url), 'utf8').replaceAll('\r\n', '\n');
const source = read('./pharmacy-fefo.test.sql');
const start = source.indexOf('    BEGIN TRANSACTION;');
const end = source.indexOf('    DECLARE @medicine_public_id', start);
assert.ok(start >= 0 && end > start, 'FEFO fixture setup boundaries exist');
// PREVIEW_MIGRATION=1: nạp migration trong transaction của từng ca để thử trước khi áp dụng lên database.
const preview = process.env.PREVIEW_MIGRATION === '1'
  ? read('../migrations/20261222_service_result_correction.sql').split('\nGO\n')
    .filter((batch) => !/^SET /.test(batch.trim()) && batch.trim())
    .map((batch) => `EXEC(N'${batch.replaceAll("'", "''")}');`).join('\n') : '';
const fixture = source.slice(start, end).replace('BEGIN TRANSACTION;', () => `BEGIN TRANSACTION;\n${preview}`);

type Actor = 'admin_id' | 'doctor_user_id' | 'tech_id' | 'other_tech_id';
const check = (condition: string, message: string) => `IF NOT (${condition}) THROW 55995,N'${message}',1;`;
const as = (user: Actor) => `EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@${user};`;
const setup = as('doctor_user_id') + `
  DECLARE @lab uniqueidentifier,@payment uniqueidentifier,@pay_key uniqueidentifier=NEWID(),
    @first uniqueidentifier,@second uniqueidentifier,@tech_id bigint,@other_tech_id bigint;
  EXEC dbo.sp_clinic_order_encounter_service @actor_user_id=@doctor_user_id,@encounter_public_id=@encounter_public_id,
    @service_public_id=@lab_public_id,@quantity=1,@requires_prepayment=1,@encounter_service_public_id=@lab OUTPUT;
  ${as('admin_id')}
  EXEC dbo.sp_clinic_record_service_prepayment @actor_user_id=@admin_id,@encounter_service_public_id=@lab,
    @payment_method='CASH',@idempotency_key=@pay_key,@payment_public_id=@payment OUTPUT,@expected_amount=321000;`;
// Hai kỹ thuật viên tạm, cùng chi nhánh với lượt khám.
const technicians = as('admin_id') + ['tech_id', 'other_tech_id'].map((name) => `
  INSERT dbo.users(username,display_name,password_hash,status) VALUES(CONCAT('qa.',LEFT(CONVERT(varchar(36),NEWID()),20)),N'KTV kiểm thử','x','ACTIVE');
  SET @${name}=SCOPE_IDENTITY();
  INSERT dbo.user_roles(user_id,role_id,branch_id,is_active)
    SELECT @${name},role_id,@branch_id,1 FROM dbo.roles WHERE role_code='LAB_TECH';
  INSERT dbo.employees(user_id,employee_code,full_name,employee_type,primary_branch_id,employment_status,is_active,hire_date)
    VALUES(@${name},CONCAT('QA',LEFT(CONVERT(varchar(36),NEWID()),12)),N'KTV kiểm thử','LAB_TECH',@branch_id,'ACTIVE',1,'2026-01-01');`).join('');
const finalize = (actor: Actor = 'doctor_user_id') => as(actor) + `
  EXEC dbo.sp_clinic_finalize_service_result @actor_user_id=@${actor},@encounter_service_public_id=@lab,
    @summary=N'Kết quả nhập nhầm',@service_result_public_id=@first OUTPUT;`;
const correct = ({ actor = 'doctor_user_id' as Actor, expected = '@first', reason = 'Nhập nhầm mẫu bệnh phẩm', summary = "N'Kết quả đúng'" } = {}) =>
  as(actor) + `EXEC dbo.sp_clinic_correct_service_result @actor_user_id=@${actor},@encounter_service_public_id=@lab,
    @expected_result_public_id=${expected},@reason=N'${reason}',@summary=${summary},@service_result_public_id=@second OUTPUT;`;
const complete = as('doctor_user_id') + `DECLARE @diagnosis bigint;
  EXEC dbo.sp_add_encounter_diagnosis @actor_user_id=@doctor_user_id,@encounter_id=@encounter_id,@diagnosis_code='R69',
    @diagnosis_name=N'Chẩn đoán kiểm thử',@is_primary=1,@encounter_diagnosis_id=@diagnosis OUTPUT;
  EXEC dbo.sp_clinic_complete_encounter @actor_user_id=@doctor_user_id,@encounter_public_id=@encounter_public_id;`;
const versions = (count: number) => check(`(SELECT COUNT(*) FROM dbo.service_results r JOIN dbo.encounter_services es
  ON es.encounter_service_id=r.encounter_service_id WHERE es.public_id=@lab)=${count}`, 'Unexpected version count.');

const cases = [
  { name: 'correction adds a version and keeps the old one', expected: 0, body: setup + finalize() + correct() + versions(2)
    + check(`EXISTS(SELECT 1 FROM dbo.service_results n JOIN dbo.service_results o ON o.service_result_id=n.supersedes_result_id
      WHERE n.public_id=@second AND n.result_version=2 AND n.status='AMENDED' AND n.summary=N'Kết quả đúng'
        AND o.public_id=@first AND o.status='FINAL' AND o.summary=N'Kết quả nhập nhầm')`, 'Wrong versions.')
    + check(`EXISTS(SELECT 1 FROM dbo.audit_logs WHERE action_code='SERVICE_RESULT_CORRECTED' AND entity_id=CONVERT(varchar(36),@second))`, 'Audit missing.') },
  { name: 'a corrected result can be corrected again', expected: 0, body: setup + finalize() + correct()
    + 'DECLARE @v2 uniqueidentifier=@second;' + correct({ expected: '@v2' }) + versions(3) },
  { name: 'retry or stale screen does not add another version', expected: 53286, body: setup + finalize() + correct() + correct() },
  { name: 'short reason is rejected', expected: 53229, body: setup + finalize() + correct({ reason: 'ngắn' }) },
  { name: 'empty correction is rejected', expected: 53258, body: setup + finalize() + correct({ summary: "N'  '" }) },
  { name: 'order without a result cannot be corrected', expected: 53285, body: setup + 'SET @first=NEWID();' + correct() },
  { name: 'actor without an assignment is rejected', expected: 53259, body: setup + finalize() + correct({ actor: 'admin_id' }) },
  { name: 'technician corrects their own result', expected: 0, body: setup + technicians + finalize('tech_id') + correct({ actor: 'tech_id' }) + versions(2) },
  { name: 'technician cannot correct a colleague result', expected: 53287, body: setup + technicians + finalize('tech_id') + correct({ actor: 'other_tech_id' }) },
  { name: 'attending doctor corrects a technician result', expected: 0, body: setup + technicians + finalize('tech_id') + correct() + versions(2) },
  { name: 'completed encounter is locked', expected: 53285, body: setup + finalize() + complete + correct() },
  { name: 'corrected encounter completes and signs with a verifiable hash', expected: 0, body: setup + finalize() + correct() + complete + `
    DECLARE @hash binary(32),@again binary(32);
    EXEC dbo.sp_clinic_sign_encounter @actor_user_id=@doctor_user_id,@encounter_public_id=@encounter_public_id,@payload_sha256=@hash OUTPUT;
    EXEC dbo.sp_compute_encounter_signature_hash @encounter_id=@encounter_id,@canonical_schema_version='CLINIC_RECORD_V3',@payload_sha256=@again OUTPUT;`
    + check('@hash IS NOT NULL AND @hash=@again', 'Signature mismatch.') },
  // Hai ca cuối trả thêm recordset của procedure đọc để kiểm tra dữ liệu giao diện nhận.
  { name: 'encounter detail returns the latest version with history', expected: 0, body: setup + finalize() + correct()
    + 'EXEC dbo.sp_clinic_get_encounter @actor_user_id=@doctor_user_id,@encounter_public_id=@encounter_public_id;', reads: true },
  { name: 'technician workspace keeps their finished result', expected: 0, body: setup + technicians + finalize('tech_id') + correct({ actor: 'tech_id' })
    + 'EXEC dbo.sp_clinic_care_workspace @actor_user_id=@tech_id;', reads: true },
  { name: 'technician workspace hides a colleague finished result', expected: 0, body: setup + technicians + finalize('tech_id') + as('other_tech_id')
    + 'EXEC dbo.sp_clinic_care_workspace @actor_user_id=@other_tech_id;', hidden: true },
] as Array<{ name: string; expected: number; body: string; reads?: boolean; hidden?: boolean }>;

const pool = await getSqlPool();
try {
  for (const test of cases) {
    const result = await pool.request().query(`
      SET NOCOUNT ON; SET XACT_ABORT ON; SET ANSI_NULLS ON; SET QUOTED_IDENTIFIER ON;
      SET ANSI_PADDING ON; SET ANSI_WARNINGS ON; SET CONCAT_NULL_YIELDS_NULL ON; SET ARITHABORT ON; SET NUMERIC_ROUNDABORT OFF;
      BEGIN TRY
        ${fixture}
        ${test.body}
        ROLLBACK TRANSACTION; SELECT 0 AS actual;
      END TRY BEGIN CATCH
        DECLARE @error int=ERROR_NUMBER(),@message nvarchar(4000)=ERROR_MESSAGE();
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        SELECT @error AS actual,@message AS reason;
      END CATCH;
      EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=NULL;
      EXEC sys.sp_set_session_context @key=N'branch_id',@value=NULL;
      EXEC sys.sp_set_session_context @key=N'request_id',@value=NULL;
    `);
    const recordsets = result.recordsets as unknown as Array<Array<Record<string, unknown>>>;
    const actual = recordsets.at(-1)?.[0];
    assert.equal(actual?.actual, test.expected, `${test.name}: ${String(actual?.reason ?? '')}`);
    const corrected = recordsets.flat().filter((row) => row.resultPublicId != null);
    if (test.hidden) assert.equal(corrected.length, 0, test.name);
    if (test.reads) {
      const row = corrected.find((item) => item.resultVersion === 2);
      assert.ok(row, `${test.name}: corrected row missing`);
      assert.equal(row.resultCorrectionReason, 'Nhập nhầm mẫu bệnh phẩm');
      const history = JSON.parse(String(row.previousVersionsJson)) as Array<Record<string, unknown>>;
      assert.deepEqual(history.map((item) => [item.version, item.summary, item.correctionReason]), [[1, 'Kết quả nhập nhầm', null]]);
    }
    console.log(`PASS ${test.name}`);
  }
} finally { await closeSqlPool(); }
