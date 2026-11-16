import type { ClinicPrincipal } from '../identity/index.js';

export type AuditBranch = { publicId: string; name: string; timezoneName: string; isActive: boolean };
export type AuditEvent = {
  id: string;
  occurredAtUtc: string;
  actionCode: string;
  entityType: string;
  entityId: string;
  actorName: string | null;
  requestId: string | null;
};
export type AuditFilter = {
  branchPublicId: string;
  from: string;
  to: string;
  actionCode?: string;
  page: number;
  pageSize: number;
};
export type AuditEventList = { total: number; page: number; pageSize: number; items: AuditEvent[] };

export interface AuditRepository {
  branches(actor: ClinicPrincipal, requestId: string): Promise<AuditBranch[]>;
  events(actor: ClinicPrincipal, filter: AuditFilter, requestId: string): Promise<AuditEventList>;
}
