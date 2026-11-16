import { executeCommand, sql } from '../../infrastructure/database/sql-database.js';
import type { ClinicPrincipal } from '../identity/index.js';
import type { DeliveryActionHistoryItem, DeliveryFilter, DeliveryItem, DeliveryRepository,
  DeliveryResolveResult, DeliveryRetryResult, DeliveryWorkspace } from './delivery.types.js';

type Row = Record<string, unknown>;
const utc = (value: unknown) => value instanceof Date ? value.toISOString() : String(value);

export class SqlDeliveryRepository implements DeliveryRepository {
  async workspace(actor: ClinicPrincipal, filter: DeliveryFilter, requestId: string): Promise<DeliveryWorkspace> {
    const result = await executeCommand<Row>('dbo.sp_clinic_delivery_workspace', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'kind', type: sql.VarChar(20), value: filter.kind },
      { name: 'state', type: sql.VarChar(20), value: filter.state },
      { name: 'page', type: sql.Int, value: filter.page },
      { name: 'page_size', type: sql.Int, value: filter.pageSize },
    ], { requestId, actorUserId: actor.userId });
    const sets = result.recordsets as unknown as Row[][];
    const counts = sets[0]?.[0] ?? {};
    const items: DeliveryItem[] = (sets[2] ?? []).map((row) => ({
      id: String(row.id), category: String(row.category), createdAtUtc: utc(row.createdAtUtc),
      nextAttemptAtUtc: utc(row.nextAttemptAtUtc), attemptCount: Number(row.attemptCount),
      deadLetteredAtUtc: row.deadLetteredAtUtc == null ? null : utc(row.deadLetteredAtUtc),
    }));
    const recentActions: DeliveryActionHistoryItem[] = (sets[3] ?? []).map((row) => ({
      id: String(row.id), actionCode: String(row.actionCode) as DeliveryActionHistoryItem['actionCode'],
      targetId: String(row.targetId), occurredAtUtc: utc(row.occurredAtUtc),
      actorName: row.actorName == null ? null : String(row.actorName),
    }));
    return { ...filter, counts: {
      outboxPending: Number(counts.outboxPending ?? 0), outboxRetrying: Number(counts.outboxRetrying ?? 0),
      outboxDead: Number(counts.outboxDead ?? 0), notificationPending: Number(counts.notificationPending ?? 0),
      notificationRetrying: Number(counts.notificationRetrying ?? 0), notificationDead: Number(counts.notificationDead ?? 0),
    }, total: Number(sets[1]?.[0]?.total ?? 0), items, recentActions };
  }

  async retryOutbox(actor: ClinicPrincipal, eventId: string, reason: string, requestId: string): Promise<DeliveryRetryResult> {
    const result = await executeCommand<Row>('dbo.sp_clinic_retry_outbox_event', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'event_id', type: sql.UniqueIdentifier, value: eventId },
      { name: 'reason', type: sql.NVarChar(500), value: reason },
    ], { requestId, actorUserId: actor.userId });
    const row = result.recordset[0];
    return { id: String(row?.id), status: 'QUEUED' };
  }

  async retryNotification(actor: ClinicPrincipal, notificationId: string, reason: string, requestId: string): Promise<DeliveryRetryResult> {
    const result = await executeCommand<Row>('dbo.sp_clinic_retry_notification', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'notification_id', type: sql.UniqueIdentifier, value: notificationId },
      { name: 'reason', type: sql.NVarChar(500), value: reason },
    ], { requestId, actorUserId: actor.userId });
    const row = result.recordset[0];
    return { id: String(row?.id), status: 'QUEUED' };
  }

  async resolveNotification(actor: ClinicPrincipal, notificationId: string, reason: string, requestId: string): Promise<DeliveryResolveResult> {
    const result = await executeCommand<Row>('dbo.sp_clinic_resolve_notification', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'notification_id', type: sql.UniqueIdentifier, value: notificationId },
      { name: 'reason', type: sql.NVarChar(500), value: reason },
    ], { requestId, actorUserId: actor.userId });
    const row = result.recordset[0];
    return { id: String(row?.id), status: 'RESOLVED' };
  }
}
