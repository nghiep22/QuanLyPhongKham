import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { closeSqlPool, getSqlPool } from '../../services/clinic-service/src/infrastructure/database/sql-database.js';

// Isolated synthetic fixture; every scenario rolls back, including payments and stock.
const source = readFileSync(new URL('./pharmacy-fefo.test.sql', import.meta.url), 'utf8').replaceAll('\r\n', '\n')
  .replace(/    -- PAID_INITIAL_FIXTURE_BEGIN[\s\S]*?    -- PAID_INITIAL_FIXTURE_END\n/, '');
const beginning = source.indexOf('    BEGIN TRANSACTION;');
const startCommand = source.indexOf('    EXEC dbo.sp_clinic_start_encounter', beginning);
const end = source.indexOf('    EXEC dbo.sp_clinic_issue_prescription', startCommand);
assert.ok(beginning > 0 && startCommand > beginning && end > startCommand);
const beforeStart = source.slice(beginning, startCommand);
const payConsult = `
  EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;
  DECLARE @initial_service bigint=(SELECT TOP(1) encounter_service_id FROM dbo.encounter_services WHERE encounter_id=@encounter_id ORDER BY encounter_service_id),
    @initial_key uniqueidentifier=NEWID(),@initial_payment bigint;
  INSERT dbo.payments(payment_number,branch_id,patient_id,amount,payment_method,status,idempotency_key,received_by_user_id)
    SELECT CONCAT('QA-',CONVERT(varchar(36),NEWID())),branch_id,patient_id,200000,'CASH','SUCCEEDED',@initial_key,@admin_id FROM dbo.encounters WHERE encounter_id=@encounter_id;
  SET @initial_payment=SCOPE_IDENTITY();
  INSERT dbo.encounter_service_prepayments(encounter_service_id,payment_id) VALUES(@initial_service,@initial_payment);
  EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@doctor_user_id;
`;
const fixture = source.slice(beginning, end).replace('    EXEC dbo.sp_clinic_start_encounter', payConsult + '    EXEC dbo.sp_clinic_start_encounter')
  .replace('@encounter_public_id=@encounter_public_id,@room_public_id=@room_public_id;', '@encounter_public_id=@encounter_public_id,@room_public_id=@room_public_id,@payment_receipt_checked=1;');
const prepare = `
  UPDATE dbo.prescription_items SET prescribed_quantity=1.001 WHERE public_id=@item_public_id;
  EXEC dbo.sp_clinic_issue_prescription @actor_user_id=@doctor_user_id,@prescription_public_id=@prescription_public_id;
  EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;
  EXEC dbo.sp_clinic_open_dispensation @actor_user_id=@admin_id,@prescription_public_id=@prescription_public_id,
    @location_public_id=@location_public_id,@dispensation_public_id=@dispensation_public_id OUTPUT;
  DECLARE @dispense_key uniqueidentifier=NEWID(),@payment_key uniqueidentifier=NEWID(),@receipt varchar(40),@medicine_payment uniqueidentifier;
  EXEC dbo.sp_clinic_dispense_item @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id,
    @prescription_item_public_id=@item_public_id,@batch_public_id=@old_public_id,@quantity=1.001,
    @idempotency_key=@dispense_key,@dispensation_item_public_id=@dispensed_public_id OUTPUT;
`;
const finish = `EXEC dbo.sp_clinic_complete_dispensation @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id;`;
const pay = `
  EXEC dbo.sp_clinic_pay_medicine_at_reception @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id,
    @expected_amount=2002,@payment_method='CASH',@idempotency_key=@payment_key;
  SELECT @receipt=dp.receipt_number,@medicine_payment=p.public_id FROM dbo.dispensation_prepayments dp
    JOIN dbo.dispensations d ON d.dispensation_id=dp.dispensation_id JOIN dbo.payments p ON p.payment_id=dp.payment_id
    WHERE d.public_id=@dispensation_public_id;
`;
const handover = `EXEC dbo.sp_clinic_handover_medicine @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id,
  @payment_receipt_checked=1,@receipt_number=@receipt;`;
const refund = (amount = 2002) => `DECLARE @refund_key uniqueidentifier=NEWID();
  EXEC dbo.sp_clinic_refund_medicine_prepayment @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id,
    @payment_public_id=@medicine_payment,@amount=${amount},@refund_method='CASH',@reason=N'Hoàn tiền thuốc mô phỏng trước khi giao',@idempotency_key=@refund_key;`;
const legacyService = `DECLARE @legacy_service uniqueidentifier=NEWID(),@legacy_result uniqueidentifier;
  INSERT dbo.encounter_services(public_id,encounter_id,service_id,service_code_snapshot,service_name_snapshot,service_type_snapshot,
    quantity,unit_price_snapshot,status,ordered_by_user_id,requires_prepayment)
    SELECT @legacy_service,@encounter_id,service_id,service_code,service_name,service_type,1,123,'ORDERED',@doctor_user_id,0 FROM dbo.services WHERE service_id=@lab_id;`;
const finalizeLegacy = `EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@doctor_user_id;
  EXEC dbo.sp_clinic_finalize_service_result @actor_user_id=@doctor_user_id,@encounter_service_public_id=@legacy_service,
    @summary=N'Kết quả QA mô phỏng',@service_result_public_id=@legacy_result OUTPUT;`;
const cases = [
  { name: 'consultation needs stamped receipt confirmation', expected: 54108, start: true, body: `EXEC dbo.sp_clinic_start_encounter @actor_user_id=@doctor_user_id,@encounter_public_id=@encounter_public_id;` },
  { name: 'consultation rejects unpaid service even with checked paper', expected: 54109, start: true, body: `EXEC dbo.sp_clinic_start_encounter @actor_user_id=@doctor_user_id,@encounter_public_id=@encounter_public_id,@payment_receipt_checked=1;` },
  { name: 'cannot pay while preparation is still open', expected: 54105, body: pay },
  { name: 'unpaid prepared medicines cannot be handed over', expected: 54109, body: finish + `SET @receipt='UNPAID';` + handover },
  { name: 'changed medicine amount rejects collection', expected: 54107, body: finish + pay.replace('@expected_amount=2002', '@expected_amount=2001') },
  { name: 'payment replay records exactly one receipt', expected: 0, body: finish + pay + pay + `IF (SELECT COUNT(*) FROM dbo.dispensation_prepayments WHERE idempotency_key=@payment_key)<>1 THROW 55995,N'Duplicate payment.',1;` },
  { name: 'payment replay rejects changed amount', expected: 54104, body: finish + pay + pay.replace('@expected_amount=2002', '@expected_amount=2001') },
  { name: 'receipt from another order cannot unlock handover', expected: 54109, body: finish + pay + `SET @receipt='ANOTHER-RECEIPT';` + handover },
  { name: 'paid medicine still requires checked red stamp', expected: 54108, body: finish + pay + handover.replace('@payment_receipt_checked=1', '@payment_receipt_checked=0') },
  { name: 'paid medicine handover is repeatable without duplicate audit', expected: 0, body: finish + pay + handover + handover + `IF NOT EXISTS(SELECT 1 FROM dbo.dispensations WHERE public_id=@dispensation_public_id AND handed_over_at_utc IS NOT NULL) THROW 55995,N'Handover missing.',1;` },
  { name: 'refunded receipt no longer allows handover', expected: 54109, body: finish + pay + refund() + handover },
  { name: 'refund cannot exceed the payment', expected: 54110, body: finish + pay + refund(2003) },
  { name: 'cannot refund reception prepayment after handover', expected: 54105, body: finish + pay + handover + refund() },
  { name: 'lot expiring after preparation cannot be handed over', expected: 54111, body: finish + pay + `UPDATE dbo.medicine_batches SET expiry_date=@business_date WHERE public_id=@old_public_id;` + handover },
  { name: 'partial refund and recollection restore exact clearance', expected: 0, body: finish + pay + refund(1000) + `
    SET @payment_key=NEWID();
    EXEC dbo.sp_clinic_pay_medicine_at_reception @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id,
      @expected_amount=1000,@payment_method='CASH',@idempotency_key=@payment_key;
    SELECT @receipt=receipt_number FROM dbo.dispensation_prepayments WHERE idempotency_key=@payment_key;
  ` + handover },
  { name: 'doctor cannot collect reception medicine payments', expected: 51002, body: finish + `EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@doctor_user_id;` + pay.replaceAll('@actor_user_id=@admin_id', '@actor_user_id=@doctor_user_id') },
  { name: 'legacy unflagged positive service cannot bypass payment', expected: 53271, body: legacyService + finalizeLegacy },
  { name: 'reception can collect a legacy unflagged service before results', expected: 0, body: legacyService + `
    DECLARE @legacy_payment uniqueidentifier,@legacy_key uniqueidentifier=NEWID();
    EXEC dbo.sp_clinic_record_service_prepayment @actor_user_id=@admin_id,@encounter_service_public_id=@legacy_service,
      @payment_method='CASH',@expected_amount=123,@idempotency_key=@legacy_key,@payment_public_id=@legacy_payment OUTPUT;
    IF dbo.fn_clinic_service_payment_number((SELECT encounter_service_id FROM dbo.encounter_services WHERE public_id=@legacy_service)) IS NULL
      THROW 55995,N'Payment number not resolved.',1;
  ` + finalizeLegacy },
  { name: 'medicine receipt offsets final invoice exactly once', expected: 0, body: finish + pay + `
    UPDATE dbo.encounter_services SET status='COMPLETED',performed_at_utc=SYSUTCDATETIME(),performed_by_user_id=@doctor_user_id WHERE encounter_id=@encounter_id;
    UPDATE dbo.encounters SET status='COMPLETED',is_in_progress=0,completed_at_utc=SYSUTCDATETIME() WHERE encounter_id=@encounter_id;
    DECLARE @invoice uniqueidentifier,@issue_key uniqueidentifier=NEWID();
    EXEC dbo.sp_clinic_create_invoice @actor_user_id=@admin_id,@encounter_public_id=@encounter_public_id,@invoice_public_id=@invoice OUTPUT;
    EXEC dbo.sp_clinic_issue_invoice @actor_user_id=@admin_id,@invoice_public_id=@invoice,@idempotency_key=@issue_key;
    IF NOT EXISTS(SELECT 1 FROM dbo.invoices i JOIN dbo.v_invoice_balances bal ON bal.invoice_id=i.invoice_id WHERE i.public_id=@invoice AND i.status='PAID' AND bal.balance_due=0 AND bal.paid_amount=202002)
      THROW 55995,N'Prepayments did not offset the invoice exactly.',1;
    ` },
];
const pool = await getSqlPool();
try {
  for (const test of cases) {
    const result = await pool.request().query(`
      SET NOCOUNT ON; SET XACT_ABORT ON; SET ANSI_NULLS ON; SET QUOTED_IDENTIFIER ON;
      SET ANSI_PADDING ON; SET ANSI_WARNINGS ON; SET CONCAT_NULL_YIELDS_NULL ON; SET ARITHABORT ON; SET NUMERIC_ROUNDABORT OFF;
      BEGIN TRY
        ${test.start ? beforeStart : fixture + prepare}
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
