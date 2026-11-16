import { executeCommand, sql } from '../../infrastructure/database/sql-database.js';
import type { ClinicPrincipal } from '../identity/index.js';
import type { AuditBranch, AuditEvent, AuditFilter, AuditRepository } from './audit.types.js';

type Row = Record<string, unknown>;
const utc = (value: unknown) => value instanceof Date ? value.toISOString() : String(value);

export class SqlAuditRepository implements AuditRepository {
  async branches(actor: ClinicPrincipal, requestId: string): Promise<AuditBranch[]> {
    const result = await executeCommand<Row>('dbo.sp_clinic_audit_branches', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
    ], { requestId, actorUserId: actor.userId });
    return result.recordset.map((row) => ({ publicId: String(row.publicId), name: String(row.name),
      timezoneName: String(row.timezoneName), isActive: Boolean(row.isActive) }));
  }

  async events(actor: ClinicPrincipal, filter: AuditFilter, requestId: string) {
    const result = await executeCommand<Row>('dbo.sp_clinic_list_audit_events', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'branch_public_id', type: sql.UniqueIdentifier, value: filter.branchPublicId },
      { name: 'from_date', type: sql.Date, value: filter.from },
      { name: 'to_date', type: sql.Date, value: filter.to },
      { name: 'action_code', type: sql.VarChar(100), value: filter.actionCode ?? null },
      { name: 'page', type: sql.Int, value: filter.page },
      { name: 'page_size', type: sql.Int, value: filter.pageSize },
    ], { requestId, actorUserId: actor.userId });
    const sets = result.recordsets as unknown as Row[][];
    const items: AuditEvent[] = (sets[1] ?? []).map((row) => ({
      id: String(row.id), occurredAtUtc: utc(row.occurredAtUtc), actionCode: String(row.actionCode),
      entityType: String(row.entityType), entityId: String(row.entityId),
      actorName: row.actorName == null ? null : String(row.actorName),
      requestId: row.requestId == null ? null : String(row.requestId),
    }));
    return { total: Number(sets[0]?.[0]?.total ?? 0), page: filter.page, pageSize: filter.pageSize, items };
  }
}
