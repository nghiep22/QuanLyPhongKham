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
  ? read('../migrations/20261222_work_list_limits.sql').split('\nGO\n')
    .filter((batch) => !/^SET /.test(batch.trim()) && batch.trim())
    .map((batch) => `EXEC(N'${batch.replaceAll("'", "''")}');`).join('\n') : '';
const fixture = source.slice(start, end).replace('BEGIN TRANSACTION;', () => `BEGIN TRANSACTION;\n${preview}`);

type Row = Record<string, unknown>;
// Mã lượt khám của mỗi ca có tiền tố riêng, nên từ khóa tách được dữ liệu kiểm thử khỏi dữ liệu có sẵn.
const setup = `DECLARE @prefix varchar(12)=CONCAT('QL',LEFT(@suffix,8),'-');
  EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin_id;
  -- Lượt khám mẫu lùi ngày, nên phân công của bác sĩ mẫu cũng phải có hiệu lực từ trước.
  UPDATE dbo.doctor_branch_assignments SET effective_from=DATEADD(DAY,-60,effective_from) WHERE doctor_id=@doctor_id;
  -- Chỉ thử thủ tục đọc: tạo thẳng hồ sơ ở trạng thái cuối; việc tắt trigger được rollback cùng dữ liệu.
  ${['encounters', 'encounter_services', 'payments', 'encounter_service_prepayments', 'prescriptions', 'invoices']
    .map((table) => `ALTER TABLE dbo.${table} DISABLE TRIGGER ALL;`).join(' ')}`;
/** Thêm lượt khám cách hiện tại `daysAgo` ngày; số thứ tự nhỏ là lượt cũ nhất. */
const encounters = (tag: string, count: number, status: 'WAITING' | 'SIGNED', daysAgo: number) => `
  INSERT dbo.encounters(encounter_code,branch_id,patient_id,attending_doctor_id,room_id,encounter_source,status,
    arrived_at_utc,started_at_utc,completed_at_utc,signed_at_utc,signed_by_user_id,created_by_user_id)
  SELECT CONCAT(@prefix,'${tag}',RIGHT(CONCAT('000',n.n),3)),@branch_id,@patient_id,@doctor_id,@room_id,'WALK_IN','${status}',t.at,
    ${status === 'SIGNED' ? 't.at,t.at,t.at,@doctor_user_id' : 'NULL,NULL,NULL,NULL'},@admin_id
  FROM (SELECT TOP(${count}) ROW_NUMBER() OVER(ORDER BY (SELECT NULL)) AS n FROM sys.all_objects) n
  CROSS APPLY (SELECT DATEADD(SECOND,n.n,DATEADD(DAY,-${daysAgo},SYSUTCDATETIME())) AS at) t;`;
const tagged = (tag: string) => `e.encounter_code LIKE @prefix+'${tag}%'`;
const orders = (tag: string) => `
  INSERT dbo.encounter_services(encounter_id,service_id,service_code_snapshot,service_name_snapshot,service_type_snapshot,
    requires_prepayment,quantity,unit_price_snapshot,status,ordered_by_user_id,ordered_at_utc)
  SELECT e.encounter_id,@lab_id,@lab_code,N'Xét nghiệm','LAB',1,1,321000,'ORDERED',@admin_id,e.arrived_at_utc
  FROM dbo.encounters e WHERE ${tagged(tag)};`;
const pay = (tag: string) => `
  INSERT dbo.payments(payment_number,branch_id,patient_id,amount,payment_method,status,idempotency_key,received_by_user_id)
  SELECT e.encounter_code,e.branch_id,e.patient_id,321000,'CASH','SUCCEEDED',NEWID(),@admin_id FROM dbo.encounters e WHERE ${tagged(tag)};
  INSERT dbo.encounter_service_prepayments(encounter_service_id,payment_id)
  SELECT es.encounter_service_id,p.payment_id FROM dbo.encounters e JOIN dbo.encounter_services es ON es.encounter_id=e.encounter_id
  JOIN dbo.payments p ON p.payment_number=e.encounter_code WHERE ${tagged(tag)};`;
const prescriptions = (tag: string, status: 'DRAFT' | 'CANCELLED') => `
  INSERT dbo.prescriptions(prescription_code,encounter_id,patient_id,doctor_id,branch_id,status,cancelled_at_utc,
    cancelled_by_user_id,cancellation_reason,created_by_user_id,created_at_utc)
  SELECT CONCAT('RX',e.encounter_code),e.encounter_id,e.patient_id,@doctor_id,e.branch_id,'${status}',
    ${status === 'CANCELLED' ? "e.arrived_at_utc,@admin_id,N'Kiểm thử'" : 'NULL,NULL,NULL'},@admin_id,e.arrived_at_utc
  FROM dbo.encounters e WHERE ${tagged(tag)};`;
const invoices = (tag: string, status: 'DRAFT' | 'VOID') => `
  INSERT dbo.invoices(invoice_number,encounter_id,patient_id,branch_id,status,voided_at_utc,voided_by_user_id,void_reason,
    is_active_invoice,created_by_user_id,created_at_utc)
  SELECT CONCAT('HD',e.encounter_code),e.encounter_id,e.patient_id,e.branch_id,'${status}',
    ${status === 'VOID' ? "e.arrived_at_utc,@admin_id,N'Kiểm thử',0" : 'NULL,NULL,NULL,1'},@admin_id,e.arrived_at_utc
  FROM dbo.encounters e WHERE ${tagged(tag)};`;

const list = (query = 'NULL', statuses = 'WAITING,IN_PROGRESS,COMPLETED,SIGNED') => `DECLARE @q nvarchar(100)=${query};
  EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@doctor_user_id;
  EXEC dbo.sp_clinic_list_encounters @actor_user_id=@doctor_user_id,@branch_public_id=@branch_public_id,@statuses='${statuses}',@query=@q;`;
const read_ = (procedure: string) => (query = 'NULL', focus?: string) => `DECLARE @q nvarchar(100)=${query}${focus
  ? `,@focus uniqueidentifier=(SELECT public_id FROM dbo.encounters WHERE encounter_code=@prefix+'${focus}')` : ''};
  EXEC dbo.${procedure} @actor_user_id=@admin_id,@branch_public_id=@branch_public_id,@query=@q${focus ? ',@encounter_public_id=@focus' : ''};`;
const prepayments = read_('sp_clinic_list_service_prepayments');
const pharmacy = read_('sp_clinic_pharmacy_workspace');
const billing = read_('sp_clinic_billing_workspace');
const code = (row: Row | undefined, key = 'code') => String(row?.[key]).split('-').at(-1);

const cases: Array<{ name: string; body: string; verify: (sets: Row[][]) => void }> = [
  // Lượt IN_PROGRESS của fixture cũng thuộc bác sĩ này, nên 99 lượt chờ cho đúng 100 dòng.
  { name: 'encounters: 100 rows are complete', body: encounters('A', 99, 'WAITING', 1) + list(),
    verify: ([rows]) => { assert.equal(rows!.length, 100); assert.equal(code(rows!.at(-1)), 'A001'); } },
  { name: 'encounters: the 101st row signals more', body: encounters('A', 105, 'WAITING', 1) + list(),
    verify: ([rows]) => assert.equal(rows!.length, 101) },
  { name: 'encounters: old open work stays above newer signed records',
    body: encounters('A', 3, 'WAITING', 30) + encounters('S', 120, 'SIGNED', 1) + list(),
    verify: ([rows]) => { assert.equal(rows!.length, 101);
      assert.deepEqual(rows!.slice(0, 5).map((row) => row.status), ['IN_PROGRESS', 'WAITING', 'WAITING', 'WAITING', 'SIGNED']);
      assert.equal(code(rows![4]), 'S120'); } },
  { name: 'encounters: search reaches a row beyond the limit', body: encounters('A', 150, 'WAITING', 1) + list(`@prefix+'A001'`),
    verify: ([rows]) => assert.deepEqual(rows!.map((row) => code(row)), ['A001']) },
  { name: 'encounters: search by name ignores wildcards and surrounding spaces', body: encounters('A', 2, 'WAITING', 1)
      + list(`N'  clinical test '`) + list(`N'%'`).replace('DECLARE @q nvarchar(100)=', 'SET @q='),
    verify: ([byName, wildcard]) => { assert.equal(byName!.length, 3); assert.equal(wildcard!.length, 0); } },
  { name: 'encounters: status filter still applies while searching', body: encounters('A', 2, 'WAITING', 1) + encounters('S', 2, 'SIGNED', 1)
      + list('@prefix', 'SIGNED'),
    verify: ([rows]) => assert.deepEqual(rows!.map((row) => code(row)), ['S002', 'S001']) },
  { name: 'prepayments: 200 rows are complete', body: encounters('A', 200, 'SIGNED', 1) + orders('A') + prepayments('@prefix'),
    verify: ([rows]) => { assert.equal(rows!.length, 200); assert.equal(code(rows!.at(-1), 'encounterCode'), 'A001'); } },
  { name: 'prepayments: the 201st row signals more', body: encounters('A', 201, 'SIGNED', 1) + orders('A') + prepayments('@prefix'),
    verify: ([rows]) => assert.equal(rows!.length, 201) },
  { name: 'prepayments: old unpaid slips stay above newer paid ones', body: encounters('A', 2, 'SIGNED', 30) + orders('A')
      + encounters('P', 205, 'SIGNED', 1) + orders('P') + pay('P') + prepayments('@prefix'),
    verify: ([rows]) => { assert.equal(rows!.length, 201);
      assert.deepEqual(rows!.slice(0, 3).map((row) => [code(row, 'encounterCode'), row.paymentNumber != null]),
        [['A002', false], ['A001', false], ['P205', true]]); } },
  { name: 'prepayments: search reaches a slip beyond the limit', body: encounters('A', 230, 'SIGNED', 1) + orders('A') + prepayments(`@prefix+'A001'`),
    verify: ([rows]) => assert.deepEqual(rows!.map((row) => code(row, 'encounterCode')), ['A001']) },
  { name: 'pharmacy: old draft stays above newer closed prescriptions', body: encounters('A', 1, 'SIGNED', 30) + prescriptions('A', 'DRAFT')
      + encounters('C', 155, 'SIGNED', 1) + prescriptions('C', 'CANCELLED') + pharmacy('@prefix'),
    verify: (sets) => { assert.equal(sets[3]!.length, 151); assert.equal(code(sets[3]![0]), 'A001'); assert.equal(code(sets[3]![1]), 'C155'); } },
  { name: 'pharmacy: the opened encounter is listed first', body: encounters('A', 160, 'SIGNED', 1) + prescriptions('A', 'DRAFT')
      + encounters('C', 1, 'SIGNED', 30) + prescriptions('C', 'CANCELLED') + pharmacy('NULL', 'C001'),
    verify: (sets) => { assert.equal(sets[3]!.length, 151); assert.equal(code(sets[3]![0]), 'C001'); } },
  { name: 'pharmacy: the medicine catalog is never cut', body: `
      INSERT dbo.medicines(medicine_code,generic_name,active_ingredient,strength,dosage_form,route,base_unit,current_sale_price)
      SELECT CONCAT('Q',LEFT(@suffix,8),n.n),N'Thuốc kiểm thử',N'Hoạt chất',N'1 mg',N'Viên',N'Uống',N'viên',1000
      FROM (SELECT TOP(320) ROW_NUMBER() OVER(ORDER BY (SELECT NULL)) AS n FROM sys.all_objects) n;` + pharmacy(),
    verify: (sets) => assert.ok(sets[1]!.filter((row) => row.genericName === 'Thuốc kiểm thử').length === 320) },
  { name: 'billing: 300 rows are complete and the 301st signals more', body: encounters('A', 300, 'SIGNED', 1) + invoices('A', 'DRAFT') + billing('@prefix')
      + encounters('B', 1, 'SIGNED', 30) + invoices('B', 'DRAFT') + billing('@prefix').replace('DECLARE @q nvarchar(100)=', 'SET @q='),
    verify: (sets) => assert.deepEqual([sets[0], sets[1], sets[2], sets[3]].map((rows) => rows!.length), [300, 300, 301, 301]) },
  { name: 'billing: old unsettled invoice stays above newer closed ones', body: encounters('A', 1, 'SIGNED', 30) + invoices('A', 'DRAFT')
      + encounters('V', 305, 'SIGNED', 1) + invoices('V', 'VOID') + billing('@prefix'),
    verify: (sets) => { assert.equal(sets[1]!.length, 301); assert.equal(code(sets[1]![0], 'number'), 'A001'); } },
  { name: 'billing: the opened encounter is listed first', body: encounters('A', 305, 'SIGNED', 1) + invoices('A', 'DRAFT')
      + encounters('V', 1, 'SIGNED', 30) + invoices('V', 'VOID') + billing('NULL', 'V001'),
    verify: (sets) => { assert.equal(code(sets[0]![0]), 'V001'); assert.equal(code(sets[1]![0], 'number'), 'V001'); } },
];

const pool = await getSqlPool();
try {
  for (const test of cases) {
    const result = await pool.request().query(`
      SET NOCOUNT ON; SET XACT_ABORT ON; SET ANSI_NULLS ON; SET QUOTED_IDENTIFIER ON;
      SET ANSI_PADDING ON; SET ANSI_WARNINGS ON; SET CONCAT_NULL_YIELDS_NULL ON; SET ARITHABORT ON; SET NUMERIC_ROUNDABORT OFF;
      BEGIN TRY
        ${fixture}
        SELECT 1 AS fixtureReady;
        ${setup}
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
    const sets = result.recordsets as unknown as Row[][];
    const outcome = sets.at(-1)?.[0];
    assert.equal(outcome?.actual, 0, `${test.name}: ${String(outcome?.reason ?? '')}`);
    const ready = sets.findIndex((rows) => rows[0]?.fixtureReady === 1);
    test.verify(sets.slice(ready + 1, -1));
    console.log(`PASS ${test.name}`);
  }
} finally { await closeSqlPool(); }
