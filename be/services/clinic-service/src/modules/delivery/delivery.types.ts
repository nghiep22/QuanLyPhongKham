import type { ClinicPrincipal } from '../identity/index.js';

export type DeliveryKind = 'OUTBOX' | 'NOTIFICATION';
export type DeliveryState = 'DEAD' | 'RETRYING';
export type DeliveryFilter = { kind: DeliveryKind; state: DeliveryState; page: number; pageSize: number };
export type DeliveryCounts = {
  outboxPending: number; outboxRetrying: number; outboxDead: number;
  notificationPending: number; notificationRetrying: number; notificationDead: number;
};
export type DeliveryItem = {
  id: string; category: string; createdAtUtc: string; nextAttemptAtUtc: string;
  attemptCount: number; deadLetteredAtUtc: string | null;
};
export type DeliveryActionHistoryItem = {
  id: string; actionCode: 'OUTBOX_EVENT_RETRIED' | 'NOTIFICATION_RETRIED' | 'NOTIFICATION_RESOLVED';
  targetId: string; occurredAtUtc: string; actorName: string | null;
};
export type DeliveryWorkspace = DeliveryFilter & {
  counts: DeliveryCounts; total: number; items: DeliveryItem[]; recentActions: DeliveryActionHistoryItem[];
};
export type DeliveryRetryResult = { id: string; status: 'QUEUED' };
export type DeliveryResolveResult = { id: string; status: 'RESOLVED' };

export interface DeliveryRepository {
  workspace(actor: ClinicPrincipal, filter: DeliveryFilter, requestId: string): Promise<DeliveryWorkspace>;
  retryOutbox(actor: ClinicPrincipal, eventId: string, reason: string, requestId: string): Promise<DeliveryRetryResult>;
  retryNotification(actor: ClinicPrincipal, notificationId: string, reason: string, requestId: string): Promise<DeliveryRetryResult>;
  resolveNotification(actor: ClinicPrincipal, notificationId: string, reason: string, requestId: string): Promise<DeliveryResolveResult>;
}
