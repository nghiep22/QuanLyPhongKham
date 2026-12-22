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
  ? read('../migrations/20261222_medicine_returns.sql').split('\nGO\n')
    .filter((batch) => batch.trim() && !/^SET ANSI_NULLS/.test(batch.trim()))
    .map((batch) => `EXEC(N'${batch.replaceAll("'", "''")}');`).join('\n') : '';
const fixture = source.slice(start, end).replace('BEGIN TRANSACTION;', () => `BEGIN TRANSACTION;\n${preview}`)
  .replace('@prescribed_quantity=1,', '@prescribed_quantity=2,');
assert.ok(fixture.includes('@prescribed_quantity=2,'), 'Fixture quantity replaced');

const check = (condition: string, message: string) => `IF NOT (${condition}) THROW 55995,N'${message}',1;`;
// Hai viên × 2.000 = 4.000; khám 200.000 đã thu trước.
const prepared = `
  EXEC dbo.sp_clinic_issue_prescription @actor_user_id=@doctor_user_id,@prescription_public_id=@prescription_public_id;
  EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;
  EXEC dbo.sp_clinic_open_dispensation @actor_user_id=@admin_id,@prescription_public_id=@prescription_public_id,
    @location_public_id=@location_public_id,@dispensation_public_id=@dispensation_public_id OUTPUT;
  DECLARE @dispense_key uniqueidentifier=NEWID(),@return uniqueidentifier,@return_key uniqueidentifier=NEWID(),
    @refund uniqueidentifier,@refund_key uniqueidentifier=NEWID(),@invoice uniqueidentifier,
    @quarantine uniqueidentifier=(SELECT public_id FROM dbo.inventory_locations WHERE branch_id=@branch_id AND location_code='MAIN-QA');
  EXEC dbo.sp_clinic_dispense_item @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id,
    @prescription_item_public_id=@item_public_id,@batch_public_id=@old_public_id,@quantity=2,
    @idempotency_key=@dispense_key,@dispensation_item_public_id=@dispensed_public_id OUTPUT;
  EXEC dbo.sp_clinic_complete_dispensation @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id;`;
const pay = `
  DECLARE @medicine_key uniqueidentifier=NEWID(),@receipt varchar(40);
  EXEC dbo.sp_clinic_pay_medicine_at_reception @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id,
    @expected_amount=4000,@payment_method='CASH',@idempotency_key=@medicine_key;
  SELECT @receipt=payment_number FROM dbo.payments WHERE idempotency_key=@medicine_key;`;
const handed = prepared + pay + `
  EXEC dbo.sp_clinic_handover_medicine @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id,
    @payment_receipt_checked=1,@receipt_number=@receipt;`;
const giveBack = (quantity = 1, { location = '@quarantine', actor = '@admin_id', reason = 'Bệnh nhân trả lại thuốc còn thừa' } = {}) => `
  EXEC dbo.sp_clinic_return_medicine @actor_user_id=${actor},@dispensation_item_public_id=@dispensed_public_id,
    @quantity=${quantity},@return_location_public_id=${location},@reason=N'${reason}',
    @idempotency_key=@return_key,@return_public_id=@return OUTPUT;`;
const nextReturn = 'SET @return_key=NEWID();';
const refund = (amount: number, actor = '@admin_id') => `
  EXEC dbo.sp_clinic_refund_medicine_return @actor_user_id=${actor},@dispensation_public_id=@dispensation_public_id,
    @amount=${amount},@refund_method='CASH',@reason=N'Hoàn tiền thuốc đã trả lại',@idempotency_key=@refund_key,@refund_public_id=@refund OUTPUT;`;
const finish = `
  UPDATE dbo.encounter_services SET status='COMPLETED',performed_at_utc=SYSUTCDATETIME(),performed_by_user_id=@doctor_user_id WHERE encounter_id=@encounter_id;
  UPDATE dbo.encounters SET status='COMPLETED',is_in_progress=0,completed_at_utc=SYSUTCDATETIME() WHERE encounter_id=@encounter_id;`;
const draft = (insurance = 0) => finish + `
  EXEC dbo.sp_clinic_create_invoice @actor_user_id=@admin_id,@encounter_public_id=@encounter_public_id,@invoice_public_id=@invoice OUTPUT;
  EXEC dbo.sp_clinic_sync_invoice @actor_user_id=@admin_id,@invoice_public_id=@invoice;
  EXEC dbo.sp_clinic_set_invoice_insurance @actor_user_id=@admin_id,@invoice_public_id=@invoice,@insurance_amount=${insurance};`;
const issue = `
  DECLARE @issue_key uniqueidentifier=NEWID();
  EXEC dbo.sp_clinic_issue_invoice @actor_user_id=@admin_id,@invoice_public_id=@invoice,@idempotency_key=@issue_key;`;
const invoiceIs = (status: string, total: number, due: number) => check(`EXISTS(SELECT 1 FROM dbo.invoices i
  JOIN dbo.v_invoice_balances b ON b.invoice_id=i.invoice_id WHERE i.public_id=@invoice AND i.status='${status}'
  AND i.total_amount=${total} AND b.balance_due=${due})`, 'Wrong invoice.');
// Cột mới của view chỉ có sau khi nạp migration nên phải đọc bằng SQL động.
const adjusted = (credit: number, owed: number) => `
  DECLARE @credit decimal(19,2),@owed decimal(19,2);
  EXEC sys.sp_executesql N'SELECT @credit=b.credit_amount,@owed=b.refund_due FROM dbo.v_invoice_balances b
    JOIN dbo.invoices i ON i.invoice_id=b.invoice_id WHERE i.public_id=@id',
    N'@id uniqueidentifier,@credit decimal(19,2) OUTPUT,@owed decimal(19,2) OUTPUT',@invoice,@credit OUTPUT,@owed OUTPUT;`
  + check(`@credit=${credit} AND @owed=${owed}`, 'Wrong credit or refund due.');
const quarantineStock = (quantity: number) => check(`${quantity}=(SELECT ib.quantity_on_hand FROM dbo.inventory_balances ib
  JOIN dbo.inventory_locations l ON l.inventory_location_id=ib.inventory_location_id
  JOIN dbo.medicine_batches mb ON mb.medicine_batch_id=ib.medicine_batch_id
  WHERE l.public_id=@quarantine AND mb.public_id=@old_public_id)`, 'Wrong quarantine stock.')
  + check(`${quantity}=(SELECT SUM(im.quantity_delta) FROM dbo.inventory_movements im
  JOIN dbo.inventory_locations l ON l.inventory_location_id=im.inventory_location_id
  JOIN dbo.medicine_batches mb ON mb.medicine_batch_id=im.medicine_batch_id
  WHERE l.public_id=@quarantine AND mb.public_id=@old_public_id)`, 'Ledger does not match the balance.');
const refunds = (count: number, total: number) => check(`EXISTS(SELECT 1 FROM dbo.payment_refunds pr JOIN dbo.payments p ON p.payment_id=pr.payment_id
  WHERE p.idempotency_key=@medicine_key HAVING COUNT(*)=${count} AND COALESCE(SUM(pr.amount),0)=${total})`, 'Wrong refunds.');
const listTable = `DECLARE @list TABLE(publicId varchar(36),encounterCode varchar(40),patientCode varchar(40),patientName nvarchar(200),
  returnedItems nvarchar(max),returnedAtUtc datetime2(3),invoiceNumber varchar(40),paymentNumber varchar(40),paymentMethod varchar(20),refundableAmount varchar(30));`;
const fillList = `DELETE @list; INSERT @list EXEC dbo.sp_clinic_list_medicine_return_refunds @actor_user_id=@admin_id,@branch_public_id=@branch_public_id;`;

const cases = [
  { name: 'medicine not handed over cannot use the return flow', expected: 54123, body: prepared + pay + giveBack() },
  { name: 'handed over medicine can no longer be reversed', expected: 54130, body: handed + `
    DECLARE @reversal uniqueidentifier;
    EXEC dbo.sp_clinic_reverse_dispensation_item @actor_user_id=@admin_id,@dispensation_item_public_id=@dispensed_public_id,
      @return_location_public_id=@location_public_id,@disposition='SELLABLE',@reason=N'Đảo sau khi đã giao',
      @sellable_inspection_confirmed=1,@movement_public_id=@reversal OUTPUT;` },
  { name: 'returned medicine cannot go to a selling location', expected: 54126, body: handed + giveBack(1, { location: '@location_public_id' }) },
  { name: 'return needs a real reason', expected: 54121, body: handed + giveBack(1, { reason: 'ngắn' }) },
  { name: 'return needs the pharmacy permission', expected: 51002, body: handed
    + `EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@doctor_user_id;` + giveBack(1, { actor: '@doctor_user_id' }) },
  { name: 'partial returns add up in quarantine and do not reopen the prescription', expected: 0,
    body: handed + giveBack() + quarantineStock(1) + nextReturn + giveBack() + quarantineStock(2)
    + check(`EXISTS(SELECT 1 FROM dbo.prescription_items WHERE public_id=@item_public_id AND dispensed_quantity=2)`, 'Prescription reopened.') },
  { name: 'cannot return more than the patient holds', expected: 54124, body: handed + giveBack() + nextReturn + giveBack(2) },
  { name: 'return replay does not restock twice', expected: 0, body: handed + giveBack() + 'DECLARE @first uniqueidentifier=@return; SET @return=NULL;' + giveBack()
    + check('@first=@return', 'Replay differs.') + quarantineStock(1) },
  { name: 'return replay with other data is rejected', expected: 54127, body: handed + giveBack() + giveBack(2) },
  { name: 'a return record cannot be changed', expected: 52067, body: handed + giveBack() + 'UPDATE dbo.medicine_returns SET quantity=2 WHERE public_id=@return;' },

  { name: 'uninvoiced return is refunded once and leaves the net amount', expected: 0, body: handed + giveBack() + refund(2000) + refund(2000) + refunds(1, 2000)
    + check(`EXISTS(SELECT 1 FROM dbo.v_dispensation_payment_status ps JOIN dbo.dispensations d ON d.dispensation_id=ps.dispensation_id
      WHERE d.public_id=@dispensation_public_id AND ps.amount=2000 AND ps.balance_due=0)`, 'Wrong medicine balance.') },
  { name: 'refund amount must match', expected: 54129, body: handed + giveBack() + refund(4000) },
  { name: 'nothing to refund without a return', expected: 54128, body: handed + refund(4000) },
  { name: 'second refund with a new key is rejected', expected: 54128, body: handed + giveBack() + refund(2000) + 'SET @refund_key=NEWID();' + refund(2000) },
  { name: 'refund replay with other data is rejected', expected: 54127, body: handed + giveBack() + refund(2000) + refund(1000) },
  { name: 'refund needs the refund permission', expected: 51002, body: handed + giveBack()
    + `EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@doctor_user_id;` + refund(2000, '@doctor_user_id') },

  { name: 'returned money must be refunded before issuing', expected: 53430, body: handed + giveBack() + draft() + issue },
  { name: 'invoice issued after a refunded partial return uses the net quantity', expected: 0,
    body: handed + giveBack() + refund(2000) + draft() + issue + invoiceIs('PAID', 202000, 0) + adjusted(0, 0) },
  { name: 'fully returned medicine is left off the invoice', expected: 0,
    body: handed + giveBack(2) + refund(4000) + draft() + issue + invoiceIs('PAID', 200000, 0) },
  { name: 'return updates a draft invoice line', expected: 0, body: handed + draft() + giveBack() + invoiceIs('DRAFT', 202000, 202000)
    + nextReturn + giveBack() + invoiceIs('DRAFT', 200000, 200000) },
  { name: 'return cannot leave draft insurance above the total', expected: 53432, body: handed + draft(203000) + giveBack() },

  { name: 'return after issue credits the invoice without changing it', expected: 0,
    body: handed + draft() + issue + invoiceIs('PAID', 204000, 0) + giveBack() + invoiceIs('PAID', 204000, 0) + adjusted(2000, 2000) },
  { name: 'invoiced return is refunded once from the medicine receipt', expected: 0,
    body: handed + draft() + issue + giveBack() + refund(2000) + refund(2000) + refunds(1, 2000) + invoiceIs('PAID', 204000, 0) + adjusted(2000, 0) },
  { name: 'two returns after issue are refunded together', expected: 0,
    body: handed + draft() + issue + giveBack() + nextReturn + giveBack() + refund(4000) + refunds(1, 4000) + adjusted(4000, 0) },
  { name: 'insured invoice blocks the return', expected: 54125, body: handed + draft()
    + `DECLARE @extra uniqueidentifier;
      EXEC dbo.sp_clinic_add_manual_invoice_item @actor_user_id=@admin_id,@invoice_public_id=@invoice,@item_name=N'Phụ thu kiểm thử',
      @quantity=1,@unit_price=1000,@invoice_item_public_id=@extra OUTPUT;
      EXEC dbo.sp_clinic_set_invoice_insurance @actor_user_id=@admin_id,@invoice_public_id=@invoice,@insurance_amount=1000;` + issue + giveBack() },
  { name: 'refund list shows the due amount, then becomes empty', expected: 0, body: handed + giveBack() + listTable + fillList
    + check(`EXISTS(SELECT 1 FROM @list WHERE publicId=CONVERT(varchar(36),@dispensation_public_id) AND refundableAmount='2000.00' AND returnedItems LIKE N'% × 1')`, 'Pending refund missing.')
    + refund(2000) + fillList + check(`NOT EXISTS(SELECT 1 FROM @list WHERE publicId=CONVERT(varchar(36),@dispensation_public_id))`, 'Refund still listed.') },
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
