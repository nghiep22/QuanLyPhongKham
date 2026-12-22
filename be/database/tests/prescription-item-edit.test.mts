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
  ? read('../migrations/20261222_prescription_item_edit.sql').split('\nGO\n')
    .filter((batch) => /CREATE OR ALTER|GRANT/.test(batch))
    .map((batch) => `EXEC(N'${batch.replaceAll("'", "''")}');`).join('\n') : '';
const fixture = source.slice(start, end).replace('BEGIN TRANSACTION;', () => `BEGIN TRANSACTION;\n${preview}`);

const check = (condition: string, message: string) => `IF NOT (${condition}) THROW 55995,N'${message}',1;`;
const as = (user: string) => `EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@${user};`;
const setup = `
  DECLARE @version binary(8),@other uniqueidentifier,@other_code varchar(30)=CONCAT('PX',LEFT(@suffix,20)),@item_entity varchar(36)=CONVERT(varchar(36),@item_public_id);
  ${as('admin_id')}
  EXEC dbo.sp_clinic_create_medicine @actor_user_id=@admin_id,@code=@other_code,@generic_name=N'Thuốc thay thế',
    @active_ingredient=N'amoxicillin',@strength=N'500 mg',@dosage_form=N'Gói',@route=N'Uống',@base_unit=N'gói',@sale_price=5000,
    @medicine_public_id=@other OUTPUT,@allergen_names_json=N'["Amoxicillin"]';
  ${as('doctor_user_id')}
  SELECT @version=row_ver FROM dbo.prescription_items WHERE public_id=@item_public_id;`;
const update = ({ medicine = '@medicine_public_id', quantity = 5, reason = 'NULL', actor = '@doctor_user_id', version = '@version' } = {}) => `
  EXEC dbo.sp_clinic_update_prescription_item @actor_user_id=${actor},@prescription_public_id=@prescription_public_id,
    @item_public_id=@item_public_id,@expected_version=${version},@medicine_public_id=${medicine},@prescribed_quantity=${quantity},
    @dose=N'2 viên',@frequency=N'Ngày hai lần',@duration_days=3,@timing_instruction=N'Buổi sáng',@usage_instruction=N'Uống với nước',
    @allergy_override_reason=${reason};`;
const remove = (actor = '@doctor_user_id') => `
  EXEC dbo.sp_clinic_remove_prescription_item @actor_user_id=${actor},@prescription_public_id=@prescription_public_id,
    @item_public_id=@item_public_id,@expected_version=@version;`;
const issue = 'EXEC dbo.sp_clinic_issue_prescription @actor_user_id=@doctor_user_id,@prescription_public_id=@prescription_public_id;';
const allergy = `INSERT dbo.patient_allergies(patient_id,allergen_name,allergy_type,severity,recorded_by_user_id)
  VALUES(@patient_id,N'amoxicillin','DRUG','SEVERE',@admin_id);`;
const refresh = 'SELECT @version=row_ver FROM dbo.prescription_items WHERE public_id=@item_public_id;';
const audits = (action: string, count: number) => check(`${count}=(SELECT COUNT(*) FROM dbo.audit_logs
  WHERE action_code='${action}' AND entity_id=@item_entity)`, `Wrong ${action} audit count`);
const accepted = "N'Đã cân nhắc lợi ích và nguy cơ'";

const cases: Array<{ name: string; body: string; error?: number }> = [
  { name: 'edit changes the line in place and is audited with old and new values', body: update()
    + check(`EXISTS(SELECT 1 FROM dbo.prescription_items WHERE public_id=@item_public_id AND prescribed_quantity=5 AND dose=N'2 viên'
      AND frequency=N'Ngày hai lần' AND duration_days=3 AND timing_instruction=N'Buổi sáng' AND usage_instruction=N'Uống với nước'
      AND row_ver<>@version)`, 'Line not updated')
    + check(`EXISTS(SELECT 1 FROM dbo.audit_logs WHERE action_code='PRESCRIPTION_ITEM_UPDATED' AND entity_id=@item_entity
      AND JSON_VALUE(old_values_json,'$.dose')=N'1 viên' AND JSON_VALUE(new_values_json,'$.dose')=N'2 viên')`, 'Audit lacks old or new values') },
  { name: 'changing the medicine refreshes its name and strength', body: update({ medicine: '@other' })
    + check(`EXISTS(SELECT 1 FROM dbo.prescription_items WHERE public_id=@item_public_id AND medicine_name_snapshot=N'Thuốc thay thế'
      AND strength_snapshot=N'500 mg' AND dosage_form_snapshot=N'Gói')`, 'Old medicine snapshot kept') },
  { name: 'changing to an allergenic medicine needs a reason', body: allergy + update({ medicine: '@other' }), error: 53910 },
  { name: 'allergy recorded after prescribing is caught even without changing the medicine',
    body: update({ medicine: '@other' }) + refresh + allergy + update({ medicine: '@other', quantity: 6 }), error: 53910 },
  { name: 'override reason is stored, then cleared with the conflict', body: allergy + `
      INSERT dbo.role_permissions(role_id,permission_id) SELECT r.role_id,p.permission_id FROM dbo.roles r CROSS JOIN dbo.permissions p
        WHERE r.role_code='DOCTOR' AND p.permission_code='PRESCRIPTIONS_ALLERGY_OVERRIDE'
          AND NOT EXISTS(SELECT 1 FROM dbo.role_permissions x WHERE x.role_id=r.role_id AND x.permission_id=p.permission_id);`
    + update({ medicine: '@other', reason: accepted }) + check(`EXISTS(SELECT 1 FROM dbo.prescription_items WHERE public_id=@item_public_id
      AND allergy_override_reason=${accepted} AND allergy_override_by_user_id=@doctor_user_id)`, 'Override not stored')
    + audits('PRESCRIPTION_ALLERGY_OVERRIDE', 1) + refresh + update({ reason: accepted })
    + check(`EXISTS(SELECT 1 FROM dbo.prescription_items WHERE public_id=@item_public_id AND allergy_override_reason IS NULL
      AND allergy_override_by_user_id IS NULL)`, 'Stale override kept') },
  { name: 'stale version cannot overwrite a newer edit', body: update() + update({ quantity: 9 }), error: 54141 },
  { name: 'stale version cannot remove a newer edit', body: update() + remove(), error: 54141 },
  { name: 'missing version is rejected', body: update({ version: 'NULL' }), error: 54141 },
  { name: 'another user cannot edit', body: as('admin_id') + update({ actor: '@admin_id' }), error: 53303 },
  { name: 'another user cannot remove', body: as('admin_id') + remove('@admin_id'), error: 53303 },
  { name: 'retired medicine cannot be saved', body: `UPDATE dbo.medicines SET is_active=0 WHERE public_id=@other;` + update({ medicine: '@other' }), error: 53305 },
  { name: 'issued prescription cannot be edited', body: issue + refresh + update(), error: 53304 },
  { name: 'issued prescription cannot lose a line', body: issue + refresh + remove(), error: 53304 },
  { name: 'removal deletes the line, keeps the draft and is audited', body: remove()
    + check('NOT EXISTS(SELECT 1 FROM dbo.prescription_items WHERE public_id=@item_public_id)', 'Line still there')
    + check("EXISTS(SELECT 1 FROM dbo.prescriptions WHERE public_id=@prescription_public_id AND status='DRAFT')", 'Draft lost')
    + check(`EXISTS(SELECT 1 FROM dbo.audit_logs WHERE action_code='PRESCRIPTION_ITEM_REMOVED' AND entity_id=@item_entity
      AND JSON_VALUE(old_values_json,'$.medicineName') IS NOT NULL)`, 'Removal not audited') },
  { name: 'removing twice reports a missing line', body: remove() + remove(), error: 54140 },
  { name: 'emptied draft cannot be issued', body: remove() + issue, error: 53308 },
];

const pool = await getSqlPool();
try {
  for (const test of cases) {
    const result = await pool.request().query(`
      SET NOCOUNT ON; SET XACT_ABORT ON; SET ANSI_NULLS ON; SET QUOTED_IDENTIFIER ON;
      SET ANSI_PADDING ON; SET ANSI_WARNINGS ON; SET CONCAT_NULL_YIELDS_NULL ON; SET ARITHABORT ON; SET NUMERIC_ROUNDABORT OFF;
      BEGIN TRY
        ${fixture}
        ${setup}
        ${test.body}
        EXEC dbo.sp_clinic_get_prescription @actor_user_id=@doctor_user_id,@prescription_public_id=@prescription_public_id;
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
    assert.equal(outcome?.actual, test.error ?? 0, `${test.name}: ${String(outcome?.reason ?? '')}`);
    if (!test.error) for (const line of sets.at(-6)!) assert.equal((line.rowVersion as Buffer).length, 8, `${test.name}: version returned`);
    console.log(`PASS ${test.name}`);
  }
} finally { await closeSqlPool(); }
