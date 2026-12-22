import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { closeSqlPool, getSqlPool, sql } from '../../services/clinic-service/src/infrastructure/database/sql-database.js';

// Reuse the FEFO fixture setup (all changes roll back), before its prescription is issued.
const source = readFileSync(new URL('./pharmacy-fefo.test.sql', import.meta.url), 'utf8').replaceAll('\r\n', '\n');
const start = source.indexOf('    BEGIN TRANSACTION;');
const end = source.indexOf('    EXEC dbo.sp_clinic_issue_prescription', start);
assert.ok(start >= 0 && end > start, 'FEFO fixture setup boundaries exist');
const fixture = source.slice(start, end);
const pool = await getSqlPool();
const scenarios = [
  { name: 'later FEFO lot', expected: 53333, change: '', batch: '@new_public_id' },
  { name: 'expiry today', expected: 53331, change: 'UPDATE dbo.medicine_batches SET expiry_date=@business_date WHERE public_id=@old_public_id;', batch: '@old_public_id' },
  { name: 'expired lot', expected: 53331, change: 'UPDATE dbo.medicine_batches SET expiry_date=DATEADD(DAY,-1,@business_date) WHERE public_id=@old_public_id;', batch: '@old_public_id' },
  { name: 'batch withdrawn', expected: 53329, change: "UPDATE dbo.medicine_batches SET status='QUARANTINED' WHERE public_id=@old_public_id;", batch: '@old_public_id' },
  { name: 'stock changed', expected: 53332, change: 'UPDATE b SET quantity_on_hand=0 FROM dbo.inventory_balances b JOIN dbo.medicine_batches m ON m.medicine_batch_id=b.medicine_batch_id WHERE m.public_id=@old_public_id;', batch: '@old_public_id' },
  { name: 'encounter still in progress', expected: 53424, billing: true, completed: false },
  { name: 'service still open', expected: 53425, billing: true, completed: true, services: false },
  { name: 'draft prescription', expected: 53426, billing: true, completed: true, services: true, draft: true },
  { name: 'open dispensation', expected: 53427, billing: true, completed: true, services: true },
  { name: 'fractional dispensing and completed session before issue', expected: 0, billing: true, completed: true, services: true, success: true },
];
try {
  for (const scenario of scenarios) {
    const issuePrescription = scenario.draft ? '' : `
      EXEC dbo.sp_clinic_issue_prescription @actor_user_id=@doctor_user_id,@prescription_public_id=@prescription_public_id;
      EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;
      EXEC dbo.sp_clinic_open_dispensation @actor_user_id=@admin_id,@prescription_public_id=@prescription_public_id,
        @location_public_id=@location_public_id,@dispensation_public_id=@dispensation_public_id OUTPUT;
    `;
    const dispense = `
      DECLARE @dispense_key uniqueidentifier=NEWID();
      EXEC dbo.sp_clinic_dispense_item @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id,
        @prescription_item_public_id=@item_public_id,@batch_public_id=${scenario.batch ?? '@old_public_id'},@quantity=@qa_quantity,
        @idempotency_key=@dispense_key,@dispensation_item_public_id=@dispensed_public_id OUTPUT;
    `;
    const billing = `
      ${scenario.services ? "UPDATE dbo.encounter_services SET status='COMPLETED',performed_at_utc=SYSUTCDATETIME(),performed_by_user_id=@doctor_user_id WHERE encounter_id=@encounter_id;" : ''}
      ${scenario.completed ? "UPDATE dbo.encounters SET status='COMPLETED',is_in_progress=0,completed_at_utc=SYSUTCDATETIME() WHERE encounter_id=@encounter_id;" : ''}
      ${scenario.success ? `${dispense} EXEC dbo.sp_clinic_complete_dispensation @actor_user_id=@admin_id,@dispensation_public_id=@dispensation_public_id;` : ''}
      DECLARE @invoice_public_id uniqueidentifier,@issue_key uniqueidentifier=NEWID();
      EXEC dbo.sp_clinic_create_invoice @actor_user_id=@admin_id,@encounter_public_id=@encounter_public_id,@invoice_public_id=@invoice_public_id OUTPUT;
      EXEC dbo.sp_clinic_issue_invoice @actor_user_id=@admin_id,@invoice_public_id=@invoice_public_id,@idempotency_key=@issue_key;
      ${scenario.success ? `
        IF NOT EXISTS(SELECT 1 FROM dbo.invoices WHERE public_id=@invoice_public_id AND status='PARTIALLY_PAID') THROW 55995,N'Invoice did not offset the paid consultation.',1;
        IF (SELECT COUNT(*) FROM dbo.invoice_items ii JOIN dbo.invoices i ON i.invoice_id=ii.invoice_id WHERE i.public_id=@invoice_public_id AND ii.item_type='MEDICINE')<>1 THROW 55995,N'Medicine charge missing or duplicated.',1;
        IF NOT EXISTS(SELECT 1 FROM dbo.invoice_items ii JOIN dbo.invoices i ON i.invoice_id=ii.invoice_id
          WHERE i.public_id=@invoice_public_id AND ii.item_type='MEDICINE' AND ii.quantity=1.001)
          THROW 55995,N'Fractional quantity changed before billing.',1;
      ` : ''}
    `;
    const result = await pool.request().input('qa_quantity', sql.Decimal(18, 3), scenario.success ? 1.001 : 1).query(`
      SET NOCOUNT ON; SET XACT_ABORT ON; SET ANSI_NULLS ON; SET QUOTED_IDENTIFIER ON;
      SET ANSI_PADDING ON; SET ANSI_WARNINGS ON; SET CONCAT_NULL_YIELDS_NULL ON; SET ARITHABORT ON; SET NUMERIC_ROUNDABORT OFF;
      BEGIN TRY
        ${fixture}
        ${scenario.success ? 'UPDATE dbo.prescription_items SET prescribed_quantity=@qa_quantity WHERE public_id=@item_public_id;' : ''}
        ${issuePrescription}
        EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;
        ${scenario.change ?? ''}
        ${scenario.billing ? billing : dispense}
        ROLLBACK TRANSACTION;
        SELECT 0 AS actual;
      END TRY BEGIN CATCH
        DECLARE @qa_error int=ERROR_NUMBER();
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        SELECT @qa_error AS actual,ERROR_MESSAGE() AS reason;
      END CATCH;
      EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=NULL;
      EXEC sys.sp_set_session_context @key=N'branch_id',@value=NULL;
      EXEC sys.sp_set_session_context @key=N'request_id',@value=NULL;
    `);
    const sets = result.recordsets as unknown as Array<Array<{ actual: number; reason?: string }>>;
    const actual = sets.at(-1)?.[0]?.actual;
    assert.equal(actual, scenario.expected, `${scenario.name}: ${sets.at(-1)?.[0]?.reason ?? ''}`);
    console.log(`PASS ${scenario.name}`);
  }
} finally {
  await closeSqlPool();
}
