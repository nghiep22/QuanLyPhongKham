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
  ? read('../migrations/20261222_service_order_cancellation.sql').split('\nGO\n')
    .filter((batch) => /^(CREATE|GRANT)/.test(batch.trim()))
    .map((batch) => `EXEC(N'${batch.replaceAll("'", "''")}');`).join('\n') : '';
const fixture = source.slice(start, end).replace('BEGIN TRANSACTION;', () => `BEGIN TRANSACTION;\n${preview}`);

const check = (condition: string, message: string) => `IF NOT (${condition}) THROW 55995,N'${message}',1;`;
const as = (user: 'admin_id' | 'doctor_user_id') => `EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@${user};`;
const order = as('doctor_user_id') + `
  DECLARE @lab uniqueidentifier,@version binary(8),@payment uniqueidentifier,@refund uniqueidentifier,
    @pay_key uniqueidentifier=NEWID(),@refund_key uniqueidentifier=NEWID();
  EXEC dbo.sp_clinic_order_encounter_service @actor_user_id=@doctor_user_id,@encounter_public_id=@encounter_public_id,
    @service_public_id=@lab_public_id,@quantity=1,@requires_prepayment=1,@encounter_service_public_id=@lab OUTPUT;`;
const pay = as('admin_id') + `
  EXEC dbo.sp_clinic_record_service_prepayment @actor_user_id=@admin_id,@encounter_service_public_id=@lab,
    @payment_method='CASH',@idempotency_key=@pay_key,@payment_public_id=@payment OUTPUT,@expected_amount=321000;`;
const version = `SELECT @version=row_ver FROM dbo.encounters WHERE encounter_id=@encounter_id;`;
const cancel = (service = '@lab', actor: 'admin_id' | 'doctor_user_id' = 'doctor_user_id', reason = 'Bệnh nhân từ chối xét nghiệm') =>
  as(actor) + `EXEC dbo.sp_clinic_cancel_service_order @actor_user_id=@${actor},@encounter_public_id=@encounter_public_id,
    @service_public_id=${service},@expected_row_ver=@version,@reason=N'${reason}';`;
const refund = (amount = 321000, actor: 'admin_id' | 'doctor_user_id' = 'admin_id') => as(actor) + `
  EXEC dbo.sp_clinic_refund_service_prepayment @actor_user_id=@${actor},@service_public_id=@lab,@amount=${amount},
    @refund_method='CASH',@reason=N'Hoàn tiền chỉ định đã hủy',@idempotency_key=@refund_key,@refund_public_id=@refund OUTPUT;`;
const finalize = as('doctor_user_id') + `DECLARE @result uniqueidentifier;
  EXEC dbo.sp_clinic_finalize_service_result @actor_user_id=@doctor_user_id,@encounter_service_public_id=@lab,
    @summary=N'Kết quả kiểm thử',@service_result_public_id=@result OUTPUT;`;
const complete = as('doctor_user_id') + `DECLARE @diagnosis bigint;
  EXEC dbo.sp_add_encounter_diagnosis @actor_user_id=@doctor_user_id,@encounter_id=@encounter_id,@diagnosis_code='R69',
    @diagnosis_name=N'Chẩn đoán kiểm thử',@is_primary=1,@encounter_diagnosis_id=@diagnosis OUTPUT;
  EXEC dbo.sp_clinic_complete_encounter @actor_user_id=@doctor_user_id,@encounter_public_id=@encounter_public_id;`;
const invoice = as('admin_id') + `DECLARE @invoice uniqueidentifier,@issue_key uniqueidentifier=NEWID();
  EXEC dbo.sp_clinic_create_invoice @actor_user_id=@admin_id,@encounter_public_id=@encounter_public_id,@invoice_public_id=@invoice OUTPUT;
  EXEC dbo.sp_clinic_issue_invoice @actor_user_id=@admin_id,@invoice_public_id=@invoice,@idempotency_key=@issue_key;`;
const labCancelled = check(`EXISTS(SELECT 1 FROM dbo.encounter_services WHERE public_id=@lab AND status='CANCELLED'
  AND cancelled_by_user_id=@doctor_user_id AND cancellation_reason=N'Bệnh nhân từ chối xét nghiệm')`, 'Order was not cancelled.');
const cancelEncounter = as('admin_id') + `DELETE dbo.encounter_service_prepayments WHERE payment_id=@qa_initial_payment;
  EXEC dbo.sp_clinic_cancel_encounter @actor_user_id=@admin_id,@encounter_public_id=@encounter_public_id,@reason=N'Bệnh nhân xin dừng lượt khám';`;
const refundCount = (count: number) => check(`(SELECT COUNT(*) FROM dbo.payment_refunds pr JOIN dbo.payments p ON p.payment_id=pr.payment_id
  WHERE p.public_id=@payment AND pr.amount=321000)=${count}`, 'Unexpected refund count.');

const cases = [
  { name: 'open order still blocks completion', expected: 53239, body: order + complete },
  { name: 'cancelling an unpaid order lets the encounter complete and changes its version', expected: 0,
    body: order + version + cancel() + labCancelled
    + check('(SELECT row_ver FROM dbo.encounters WHERE encounter_id=@encounter_id)<>@version', 'Version unchanged.')
    + check(`EXISTS(SELECT 1 FROM dbo.encounter_services WHERE encounter_id=@encounter_id AND service_type_snapshot='CONSULTATION' AND status='ORDERED')`, 'Other service changed.')
    + complete + check(`EXISTS(SELECT 1 FROM dbo.encounters WHERE encounter_id=@encounter_id AND status='COMPLETED')`, 'Not completed.') },
  { name: 'retry after a lost response succeeds without a second audit', expected: 0,
    body: order + version + cancel() + cancel() + check(`(SELECT COUNT(*) FROM dbo.audit_logs WHERE action_code='SERVICE_ORDER_CANCELLED'
      AND entity_id=CONVERT(varchar(36),@lab))=1`, 'Audit duplicated.') },
  { name: 'stale record version is rejected', expected: 53930,
    body: order + version + 'UPDATE dbo.encounters SET updated_at_utc=SYSUTCDATETIME() WHERE encounter_id=@encounter_id;' + cancel() },
  { name: 'only the attending doctor can cancel', expected: 53226, body: order + version + cancel('@lab', 'admin_id') },
  { name: 'short reason is rejected', expected: 53229, body: order + version + cancel('@lab', 'doctor_user_id', 'ngắn') },
  { name: 'consultation cannot be cancelled on its own', expected: 53283, body: order + version
    + 'DECLARE @consult uniqueidentifier=(SELECT public_id FROM dbo.encounter_services WHERE encounter_service_id=@qa_initial_service);' + cancel('@consult') },
  { name: 'order from another encounter is rejected', expected: 53803, body: order + version + 'DECLARE @foreign uniqueidentifier=NEWID();' + cancel('@foreign') },
  { name: 'finalized result cannot be cancelled', expected: 53283, body: order + pay + finalize + version + cancel() },
  { name: 'cancelled order can no longer be paid', expected: 53823, body: order + version + cancel() + pay },
  { name: 'refund requires the doctor to cancel first', expected: 53433, body: order + pay + refund() },
  { name: 'refund requires the refund permission', expected: 51002, body: order + pay + version + cancel() + refund(321000, 'doctor_user_id') },
  { name: 'refund must match the remaining amount', expected: 53436, body: order + pay + version + cancel() + refund(320000) },
  { name: 'refund replay returns the same refund', expected: 0, body: order + pay + version + cancel() + refund()
    + 'DECLARE @first uniqueidentifier=@refund;' + refund() + check('@first=@refund', 'Replay differs.') + refundCount(1) },
  { name: 'refund replay with other data is rejected', expected: 53416, body: order + pay + version + cancel() + refund() + refund(1000) },
  { name: 'a second refund with a new key is rejected', expected: 53435, body: order + pay + version + cancel() + refund() + 'SET @refund_key=NEWID();' + refund() },
  { name: 'unrefunded cancelled order blocks invoice issuance', expected: 53430, body: order + pay + version + cancel() + complete + invoice },
  { name: 'refunded order leaves only the consultation on the invoice', expected: 0,
    body: order + pay + version + cancel() + refund() + complete + invoice
    + check(`EXISTS(SELECT 1 FROM dbo.invoices WHERE public_id=@invoice AND status='PAID' AND total_amount=200000)`, 'Wrong invoice.')
    + check(`NOT EXISTS(SELECT 1 FROM dbo.payment_allocations pa JOIN dbo.payments p ON p.payment_id=pa.payment_id WHERE p.public_id=@payment)`, 'Refunded money allocated.') },
  { name: 'completed paid order is still allocated in full', expected: 0, body: order + pay + finalize + complete + invoice
    + check(`EXISTS(SELECT 1 FROM dbo.invoices WHERE public_id=@invoice AND status='PAID' AND total_amount=521000)`, 'Wrong invoice.') },
  { name: 'unrefunded order blocks cancelling the encounter', expected: 53255, body: order + pay + version + cancel() + cancelEncounter },
  { name: 'refunded order allows cancelling the encounter', expected: 0, body: order + pay + version + cancel() + refund() + cancelEncounter
    + check(`EXISTS(SELECT 1 FROM dbo.encounters WHERE encounter_id=@encounter_id AND status='CANCELLED')`, 'Not cancelled.') },
  { name: 'refund list shows the amount, then the refund number', expected: 0, body: order + pay + version + cancel() + as('admin_id') + `
    DECLARE @list TABLE(publicId varchar(36),encounterCode varchar(40),patientCode varchar(40),patientName nvarchar(200),serviceCode varchar(30),
      serviceName nvarchar(200),cancellationReason nvarchar(500),cancelledAtUtc datetime2(3),paymentNumber varchar(40),paymentMethod varchar(20),
      paidAtUtc datetime2(3),paidAmount varchar(30),refundableAmount varchar(30),refundNumber varchar(40),refundedAtUtc datetime2(3));
    INSERT @list EXEC dbo.sp_clinic_list_service_refunds @actor_user_id=@admin_id,@branch_public_id=@branch_public_id;`
    + check(`EXISTS(SELECT 1 FROM @list WHERE publicId=CONVERT(varchar(36),@lab) AND refundableAmount='321000.00' AND refundNumber IS NULL)`, 'Pending refund missing.')
    + refund() + `DELETE @list; INSERT @list EXEC dbo.sp_clinic_list_service_refunds @actor_user_id=@admin_id,@branch_public_id=@branch_public_id;`
    + check(`EXISTS(SELECT 1 FROM @list WHERE publicId=CONVERT(varchar(36),@lab) AND refundableAmount='0.00' AND refundNumber IS NOT NULL)`, 'Refund missing.') },
];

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
    const recordsets = result.recordsets as unknown as Array<Array<{ actual: number; reason?: string }>>;
    const actual = recordsets.at(-1)?.[0];
    assert.equal(actual?.actual, test.expected, `${test.name}: ${actual?.reason ?? ''}`);
    console.log(`PASS ${test.name}`);
  }
} finally { await closeSqlPool(); }
