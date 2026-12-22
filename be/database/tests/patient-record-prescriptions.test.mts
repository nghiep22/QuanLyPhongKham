import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { closeSqlPool, getSqlPool } from '../../services/clinic-service/src/infrastructure/database/sql-database.js';

// Dùng lại fixture FEFO; mọi ca đều rollback, không để lại dữ liệu.
const read = (path: string) => readFileSync(new URL(path, import.meta.url), 'utf8').replaceAll('\r\n', '\n');
const source = read('./pharmacy-fefo.test.sql');
const start = source.indexOf('    BEGIN TRANSACTION;');
const end = source.indexOf('    EXEC dbo.sp_clinic_issue_prescription', start);
assert.ok(start >= 0 && end > start, 'FEFO fixture setup boundaries exist');
// PREVIEW_MIGRATION=1: nạp migration trong transaction của từng ca để thử trước khi áp dụng lên database.
const preview = process.env.PREVIEW_MIGRATION === '1'
  ? read('../migrations/20261222_patient_record_prescriptions.sql').split('\nGO\n')
    .filter((batch) => batch.includes('CREATE OR ALTER'))
    .map((batch) => `EXEC(N'${batch.replaceAll("'", "''")}');`).join('\n') : '';
// Kê ba viên, lô gần hạn chỉ có hai: đủ để thử giao một phần.
const fixture = source.slice(start, end).replace('BEGIN TRANSACTION;', () => `BEGIN TRANSACTION;\n${preview}`)
  .replace('@prescribed_quantity=1,', '@prescribed_quantity=3,');
assert.ok(fixture.includes('@prescribed_quantity=3,'), 'Fixture quantity replaced');

const as = (user: string) => `EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@${user};`;
const issue = as('doctor_user_id') + 'EXEC dbo.sp_clinic_issue_prescription @actor_user_id=@doctor_user_id,@prescription_public_id=@prescription_public_id;';
const prepare = as('admin_id') + `
  DECLARE @key1 uniqueidentifier=NEWID(),@medicine_key uniqueidentifier=NEWID(),@return_key uniqueidentifier=NEWID(),
    @return uniqueidentifier,@receipt varchar(40),
    @quarantine uniqueidentifier=(SELECT public_id FROM dbo.inventory_locations WHERE branch_id=@branch_id AND location_code='MAIN-QA');
  EXEC dbo.sp_clinic_open_dispensation @actor_user_id=@admin_id,@prescription_public_id=@prescription_public_id,
    @location_public_id=@location_public_id,@dispensation_public_id=@dispensation_public_id OUTPUT;
  EXEC dbo.sp_clinic_dispense_item @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id,
    @prescription_item_public_id=@item_public_id,@batch_public_id=@old_public_id,@quantity=2,
    @idempotency_key=@key1,@dispensation_item_public_id=@dispensed_public_id OUTPUT;`;
const rest = `DECLARE @key2 uniqueidentifier=NEWID(),@second uniqueidentifier;
  EXEC dbo.sp_clinic_dispense_item @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id,
    @prescription_item_public_id=@item_public_id,@batch_public_id=@new_public_id,@quantity=1,
    @idempotency_key=@key2,@dispensation_item_public_id=@second OUTPUT;`;
const close = 'EXEC dbo.sp_clinic_complete_dispensation @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id;';
const handover = (amount: number) => `
  EXEC dbo.sp_clinic_pay_medicine_at_reception @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id,
    @expected_amount=${amount},@payment_method='CASH',@idempotency_key=@medicine_key;
  SELECT @receipt=payment_number FROM dbo.payments WHERE idempotency_key=@medicine_key;
  EXEC dbo.sp_clinic_handover_medicine @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id,
    @payment_receipt_checked=1,@receipt_number=@receipt;`;
const giveBack = `EXEC dbo.sp_clinic_return_medicine @actor_user_id=@admin_id,@dispensation_item_public_id=@dispensed_public_id,
    @quantity=2,@return_location_public_id=@quarantine,@reason=N'Bệnh nhân trả lại thuốc còn thừa',
    @idempotency_key=@return_key,@return_public_id=@return OUTPUT;`;
const cancel = as('doctor_user_id') + `EXEC dbo.sp_clinic_cancel_prescription @actor_user_id=@doctor_user_id,
    @prescription_public_id=@prescription_public_id,@reason=N'Lý do nội bộ không gửi bệnh nhân';`;
const expire = 'UPDATE dbo.prescriptions SET valid_until=DATEADD(DAY,-1,@business_date) WHERE public_id=@prescription_public_id;';
const publish = `
  DECLARE @diagnosis bigint,@hash binary(32),@portal bigint;
  ${as('doctor_user_id')}
  EXEC dbo.sp_add_encounter_diagnosis @actor_user_id=@doctor_user_id,@encounter_id=@encounter_id,@diagnosis_code='R69',
    @diagnosis_name=N'Chẩn đoán kiểm thử',@is_primary=1,@encounter_diagnosis_id=@diagnosis OUTPUT;
  UPDATE dbo.encounter_services SET status='COMPLETED',performed_at_utc=SYSUTCDATETIME(),performed_by_user_id=@doctor_user_id WHERE encounter_id=@encounter_id;
  UPDATE dbo.encounters SET status='COMPLETED',is_in_progress=0,completed_at_utc=SYSUTCDATETIME() WHERE encounter_id=@encounter_id;
  EXEC dbo.sp_clinic_sign_encounter @actor_user_id=@doctor_user_id,@encounter_public_id=@encounter_public_id,@payload_sha256=@hash OUTPUT;
  EXEC dbo.sp_clinic_release_encounter_to_patient @actor_user_id=@doctor_user_id,@encounter_public_id=@encounter_public_id;
  INSERT dbo.users(username,password_hash,display_name,status) VALUES(CONCAT(N'portal-',@suffix),REPLICATE('x',60),N'Bệnh nhân','ACTIVE');
  SET @portal=SCOPE_IDENTITY();
  INSERT dbo.user_roles(user_id,role_id,branch_id,granted_by_user_id) SELECT @portal,role_id,NULL,@admin_id FROM dbo.roles WHERE role_code='PATIENT';
  INSERT dbo.user_patient_access(user_id,patient_id,relationship_type,status,is_booking_allowed,verified_by_user_id,verified_branch_id,verified_at_utc)
    VALUES(@portal,@patient_id,'SELF','ACTIVE',1,@admin_id,@branch_id,SYSUTCDATETIME());`;
const open = as('portal') + `SELECT 1 AS recordFollows;
  EXEC dbo.sp_clinic_get_patient_clinical_record @actor_user_id=@portal,@patient_public_id=@patient_public_id,@encounter_public_id=@encounter_public_id;`;

const cases: Array<{ name: string; body: string; status: string | null; delivered?: string; returned?: string; resealed?: boolean }> = [
  // Ký hồ sơ đã chặn đơn nháp; ca này ép trạng thái sau khi ký để thử lớp lọc của thủ tục đọc, nên dấu ký không còn khớp.
  { name: 'draft prescription stays hidden', status: null, resealed: true,
    body: issue + publish + `UPDATE dbo.prescriptions SET status='DRAFT',issued_at_utc=NULL,valid_until=NULL WHERE public_id=@prescription_public_id;` },
  { name: 'issued prescription not collected yet', body: issue + publish, status: 'NOT_DELIVERED', delivered: '0.000', returned: '0.000' },
  { name: 'prepared but not handed over still counts as not collected', body: issue + prepare + close + publish,
    status: 'NOT_DELIVERED', delivered: '0.000', returned: '0.000' },
  { name: 'partial handover', body: issue + prepare + close + handover(4000) + publish, status: 'PARTIALLY_DELIVERED', delivered: '2.000', returned: '0.000' },
  { name: 'full handover, then a return', body: issue + prepare + rest + close + handover(6000) + giveBack + publish,
    status: 'DELIVERED', delivered: '3.000', returned: '2.000' },
  { name: 'uncollected prescription past its validity', body: issue + expire + publish, status: 'EXPIRED', delivered: '0.000', returned: '0.000' },
  { name: 'cancelled prescription is marked, without the internal reason', body: issue + cancel + publish,
    status: 'CANCELLED', delivered: '0.000', returned: '0.000' },
];

const pool = await getSqlPool();
try {
  for (const test of cases) {
    const result = await pool.request().query(`
      SET NOCOUNT ON; SET XACT_ABORT ON; SET ANSI_NULLS ON; SET QUOTED_IDENTIFIER ON;
      SET ANSI_PADDING ON; SET ANSI_WARNINGS ON; SET CONCAT_NULL_YIELDS_NULL ON; SET ARITHABORT ON; SET NUMERIC_ROUNDABORT OFF;
      BEGIN TRY
        ${fixture}
        UPDATE dbo.prescriptions SET clinical_notes=N'Ghi chú nội bộ' WHERE public_id=@prescription_public_id;
        ${test.body}
        ${open}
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
    const sets = result.recordsets as unknown as Array<Array<Record<string, unknown>>>;
    const outcome = sets.at(-1)?.[0];
    assert.equal(outcome?.actual, 0, `${test.name}: ${String(outcome?.reason ?? '')}`);
    const record = sets.slice(sets.findIndex((rows) => rows[0]?.recordFollows === 1) + 1, -1);
    assert.equal(record.length, 7, `${test.name}: unexpected recordsets`);
    assert.equal(record[0]![0]!.signatureIsVerified, !test.resealed, `${test.name}: signature`);
    const [headers, items] = [record[5]!, record[6]!];
    assert.deepEqual(headers.map((row) => row.status), test.status ? [test.status] : [], test.name);
    assert.deepEqual(items.map((row) => [row.prescribedQuantity, row.deliveredQuantity, row.returnedQuantity]),
      test.status ? [['3.000', test.delivered, test.returned]] : [], test.name);
    if (test.status) assert.equal(items[0]!.prescriptionPublicId, headers[0]!.publicId);
    assert.doesNotMatch(JSON.stringify([headers, items]), /nội bộ|FEFO-OLD|FEFO-NEW|MAIN-PH/, `${test.name}: internal data leaked`);
    console.log(`PASS ${test.name}`);
  }
} finally { await closeSqlPool(); }
