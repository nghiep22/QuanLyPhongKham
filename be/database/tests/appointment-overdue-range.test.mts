import assert from 'node:assert/strict';
import { closeSqlPool, executeCommand, getSqlPool, sql } from '../../services/clinic-service/src/infrastructure/database/sql-database.js';

// Read-only integration checks against the local appointment demo week.
const pool = await getSqlPool();
type AppointmentRow = { publicId: string; branchPublicId: string; status: string; scheduledEndUtc: Date | string; serviceDateLocal: Date | string };
try {
  const ids = (await pool.request().query(`
    SELECT (SELECT user_id FROM dbo.users WHERE username='admin.demo') AS adminId,
      (SELECT user_id FROM dbo.users WHERE username='doctor.demo') AS doctorId,
      (SELECT user_id FROM dbo.users WHERE username='patient.demo') AS patientId,
      (SELECT public_id FROM dbo.branches WHERE branch_code='MAIN') AS branchId,
      (SELECT public_id FROM dbo.branches WHERE branch_code='S3-BR-1') AS otherId;
  `)).recordset[0];
  assert.ok(ids.adminId && ids.doctorId && ids.patientId && ids.branchId && ids.otherId, 'demo prerequisites exist');
  async function list(actor: number, branch = ids.branchId, from = '2026-10-01', to: string | null = '2026-10-31', overdue = true) {
    return (await executeCommand<AppointmentRow>('dbo.sp_clinic_list_admin_appointments', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor },
      { name: 'branch_public_id', type: sql.UniqueIdentifier, value: branch },
      { name: 'service_date_local', type: sql.Date, value: from },
      { name: 'service_date_to', type: sql.Date, value: to },
      { name: 'overdue_only', type: sql.Bit, value: overdue },
    ], { actorUserId: actor, requestId: 'qa-overdue-range' })).recordset;
  }
  const expected = (await pool.request().query(`
    SELECT CONVERT(varchar(36),a.public_id) AS publicId, emp.user_id AS doctorUserId
    FROM dbo.appointments a JOIN dbo.appointment_slots s ON s.slot_id=a.slot_id
    JOIN dbo.branches b ON b.branch_id=a.branch_id JOIN dbo.doctors d ON d.doctor_id=a.doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    WHERE b.branch_code='MAIN' AND s.service_date_local BETWEEN '20261001' AND '20261031'
      AND a.status='CONFIRMED' AND a.scheduled_end_utc<=SYSUTCDATETIME();
  `)).recordset;
  const sorted = (rows: Array<{ publicId: string }>) => rows.map((row) => row.publicId.toLowerCase()).sort();
  assert.ok(expected.length > 2 && expected.length <= 200, 'demo contains a multi-day backlog within the display limit');
  const admin = await list(ids.adminId);
  assert.deepEqual(sorted(admin), sorted(expected), 'the range returns the complete confirmed overdue backlog');
  assert.ok(admin.every((row) => row.status === 'CONFIRMED' && new Date(row.scheduledEndUtc).valueOf() <= Date.now()));
  const doctor = await list(ids.doctorId);
  assert.deepEqual(sorted(doctor), sorted(expected.filter((row) => row.doctorUserId === ids.doctorId)), 'doctor only sees their own appointments');
  const other = await list(ids.adminId, ids.otherId);
  assert.ok(other.every((row) => row.branchPublicId.toLowerCase() === ids.otherId.toLowerCase()), 'branch isolation');
  const day = await list(ids.adminId, ids.branchId, '2026-10-19', null, false);
  assert.ok(day.length > 0 && day.every((row) => new Date(row.serviceDateLocal).toISOString().slice(0, 10) === '2026-10-19'), 'legacy day filtering remains compatible');
  await assert.rejects(list(ids.patientId), (error: { number?: number }) => error.number === 51002);
  await assert.rejects(list(ids.adminId, ids.branchId, '2026-10-01', '2026-11-01'), (error: { number?: number }) => error.number === 53700);
  console.log(`PASS overdue range: ${admin.length} admin rows, ${doctor.length} doctor rows; branch scope, denied patient, date bound and day compatibility`);
} finally {
  await closeSqlPool();
}
