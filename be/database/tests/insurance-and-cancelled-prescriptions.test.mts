import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { closeSqlPool, getSqlPool } from '../../services/clinic-service/src/infrastructure/database/sql-database.js';

// Dùng lại fixture FEFO; mọi ca đều rollback, không để lại dữ liệu.
const source = readFileSync(new URL('./pharmacy-fefo.test.sql', import.meta.url), 'utf8').replaceAll('\r\n', '\n');
const start = source.indexOf('    BEGIN TRANSACTION;');
const end = source.indexOf('    EXEC dbo.sp_clinic_issue_prescription', start);
assert.ok(start >= 0 && end > start, 'FEFO fixture setup boundaries exist');
const fixture = source.slice(start, end);

const check = (condition: string, message: string) => `IF NOT (${condition}) THROW 55995,N'${message}',1;`;
const issuePrescription = `
  EXEC dbo.sp_clinic_issue_prescription @actor_user_id=@doctor_user_id,@prescription_public_id=@prescription_public_id;
  EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;`;
const openDispensation = `
  EXEC dbo.sp_clinic_open_dispensation @actor_user_id=@admin_id,@prescription_public_id=@prescription_public_id,
    @location_public_id=@location_public_id,@dispensation_public_id=@dispensation_public_id OUTPUT;`;
const dispense = `
  DECLARE @dispense_key uniqueidentifier=NEWID();
  EXEC dbo.sp_clinic_dispense_item @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id,
    @prescription_item_public_id=@item_public_id,@batch_public_id=@old_public_id,@quantity=1,
    @idempotency_key=@dispense_key,@dispensation_item_public_id=@dispensed_public_id OUTPUT;`;
const completeDispensation = `
  EXEC dbo.sp_clinic_complete_dispensation @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id;`;
const reverse = `
  DECLARE @reversal uniqueidentifier;
  EXEC dbo.sp_clinic_reverse_dispensation_item @actor_user_id=@admin_id,@dispensation_item_public_id=@dispensed_public_id,
    @return_location_public_id=@location_public_id,@disposition='SELLABLE',@reason=N'Trả thuốc trong ca kiểm thử',
    @sellable_inspection_confirmed=1,@movement_public_id=@reversal OUTPUT;`;
const payMedicine = `
  DECLARE @medicine_key uniqueidentifier=NEWID(),@medicine_payment uniqueidentifier;
  EXEC dbo.sp_clinic_pay_medicine_at_reception @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id,
    @expected_amount=2000,@payment_method='CASH',@idempotency_key=@medicine_key;
  SELECT @medicine_payment=public_id FROM dbo.payments WHERE idempotency_key=@medicine_key;`;
const refundMedicine = `
  DECLARE @refund_key uniqueidentifier=NEWID();
  EXEC dbo.sp_clinic_refund_medicine_prepayment @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id,
    @payment_public_id=@medicine_payment,@amount=2000,@refund_method='CASH',
    @reason=N'Hoàn tiền thuốc trong ca kiểm thử',@idempotency_key=@refund_key;`;
// Tổng 202.000: khám 200.000 đã thu trước, thuốc 2.000.
const finishEncounter = `
  UPDATE dbo.encounter_services SET status='COMPLETED',performed_at_utc=SYSUTCDATETIME(),performed_by_user_id=@doctor_user_id WHERE encounter_id=@encounter_id;
  UPDATE dbo.encounters SET status='COMPLETED',is_in_progress=0,completed_at_utc=SYSUTCDATETIME() WHERE encounter_id=@encounter_id;`;
const draftInvoice = (insurance: number) => `
  DECLARE @invoice uniqueidentifier,@issue_key uniqueidentifier=NEWID();
  EXEC dbo.sp_clinic_create_invoice @actor_user_id=@admin_id,@encounter_public_id=@encounter_public_id,@invoice_public_id=@invoice OUTPUT;
  EXEC dbo.sp_clinic_sync_invoice @actor_user_id=@admin_id,@invoice_public_id=@invoice;
  EXEC dbo.sp_clinic_set_invoice_insurance @actor_user_id=@admin_id,@invoice_public_id=@invoice,@insurance_amount=${insurance};`;
const issueInvoice = `EXEC dbo.sp_clinic_issue_invoice @actor_user_id=@admin_id,@invoice_public_id=@invoice,@idempotency_key=@issue_key;`;
const prepared = issuePrescription + openDispensation + dispense + completeDispensation;
// Tiền chỉ định chưa có đường hoàn (NV-01), nên bỏ khoản thu mẫu để thử riêng việc hủy.
const withoutConsultPayment = `DELETE dbo.encounter_service_prepayments WHERE payment_id=@qa_initial_payment;`;
const cancel = `EXEC dbo.sp_clinic_cancel_encounter @actor_user_id=@admin_id,@encounter_public_id=@encounter_public_id,
  @reason=N'Bệnh nhân xin dừng lượt khám';`;
const prescriptionCancelled = check(`EXISTS(SELECT 1 FROM dbo.prescriptions WHERE public_id=@prescription_public_id AND status='CANCELLED'
  AND cancelled_by_user_id=@admin_id AND cancellation_reason IS NOT NULL)`, 'Prescription was not cancelled.');

const cases = [
  { name: 'draft synchronization keeps the insurance amount', expected: 0, body: prepared + finishEncounter + draftInvoice(1500) + `
    EXEC dbo.sp_clinic_sync_invoice @actor_user_id=@admin_id,@invoice_public_id=@invoice;`
    + check('EXISTS(SELECT 1 FROM dbo.invoices WHERE public_id=@invoice AND total_amount=202000 AND insurance_amount=1500)', 'Insurance changed.') },
  { name: 'insured invoice is issued and offsets the prepayment', expected: 0, body: prepared + finishEncounter + draftInvoice(1500) + issueInvoice
    + check(`EXISTS(SELECT 1 FROM dbo.invoices i JOIN dbo.v_invoice_balances b ON b.invoice_id=i.invoice_id WHERE i.public_id=@invoice
      AND i.status='PARTIALLY_PAID' AND i.insurance_amount=1500 AND i.patient_payable_amount=200500 AND b.balance_due=500)`, 'Wrong insured balance.') },
  { name: 'insurance equal to the unpaid part closes the invoice', expected: 0, body: prepared + finishEncounter + draftInvoice(2000) + issueInvoice
    + check(`EXISTS(SELECT 1 FROM dbo.invoices WHERE public_id=@invoice AND status='PAID')`, 'Invoice should be paid.') },
  { name: 'invoice without insurance is unchanged', expected: 0, body: prepared + finishEncounter + draftInvoice(0) + issueInvoice
    + check(`EXISTS(SELECT 1 FROM dbo.invoices WHERE public_id=@invoice AND status='PARTIALLY_PAID' AND patient_payable_amount=202000)`, 'Uninsured invoice changed.') },
  { name: 'prepayment above the patient share is still rejected', expected: 53430, body: prepared + finishEncounter + draftInvoice(5000) + issueInvoice },
  { name: 'returning medicine cannot leave insurance above the total', expected: 53432, body: prepared + finishEncounter + draftInvoice(201000) + reverse },
  { name: 'cancelling an encounter cancels its issued prescription', expected: 0,
    body: issuePrescription + withoutConsultPayment + cancel + prescriptionCancelled },
  { name: 'cancelling closes an empty dispensation', expected: 0,
    body: issuePrescription + openDispensation + withoutConsultPayment + cancel + prescriptionCancelled
    + check(`EXISTS(SELECT 1 FROM dbo.dispensations WHERE public_id=@dispensation_public_id AND status='CANCELLED')`, 'Dispensation left open.') },
  { name: 'prepared medicine still blocks cancellation until reversed', expected: 53254,
    body: issuePrescription + openDispensation + dispense + withoutConsultPayment + cancel },
  { name: 'reversed medicine allows cancellation', expected: 0,
    body: prepared + reverse + withoutConsultPayment + cancel + prescriptionCancelled },
  { name: 'unrefunded medicine money blocks cancellation', expected: 53255,
    body: prepared + payMedicine + reverse + withoutConsultPayment + cancel },
  { name: 'refunded medicine money allows cancellation', expected: 0,
    body: prepared + payMedicine + refundMedicine + reverse + withoutConsultPayment + cancel + prescriptionCancelled },
  { name: 'legacy issued prescription of a cancelled encounter cannot be dispensed', expected: 53356,
    body: issuePrescription + withoutConsultPayment + cancel + `
    UPDATE dbo.prescriptions SET status='ISSUED' WHERE public_id=@prescription_public_id;` + openDispensation },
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
