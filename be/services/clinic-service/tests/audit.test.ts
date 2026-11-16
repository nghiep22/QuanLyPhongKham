import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { createApp } from '../src/app.js';
import { AuditService } from '../src/modules/audit/audit.service.js';
import type { AuditFilter, AuditRepository } from '../src/modules/audit/audit.types.js';
import type { ClinicPrincipal, PrincipalAuthenticator } from '../src/modules/identity/index.js';

const branchId = randomUUID();
const principal: ClinicPrincipal = { userId: 8, publicId: randomUUID(), tokenVersion: 1,
  roles: [{ code: 'ADMIN', branchId: null }] };
class Auth implements PrincipalAuthenticator {
  authenticate(token: string) { return token === 'admin' ? Promise.resolve(principal) : Promise.reject(new Error('bad token')); }
}
class MemoryAudit implements AuditRepository {
  error?: number;
  lastFilter?: AuditFilter;
  branches() { return Promise.resolve([{ publicId: branchId, name: 'Chi nhánh chính',
    timezoneName: 'SE Asia Standard Time', isActive: true }]); }
  events(_actor: ClinicPrincipal, filter: AuditFilter) {
    if (this.error) return Promise.reject({ number: this.error });
    this.lastFilter = filter;
    return Promise.resolve({ total: 1, page: filter.page, pageSize: filter.pageSize,
      items: [{ id: '123', occurredAtUtc: '2026-10-05T01:00:00.000Z', actionCode: 'QUEUE_TICKET_CALLED',
        entityType: 'QUEUE_TICKET', entityId: randomUUID(), actorName: 'Lễ tân A', requestId: randomUUID() }] });
  }
}
function app(repository: MemoryAudit) {
  return createApp({ databaseProbe: async () => ({ database: 'test' }), principalAuthenticator: new Auth(),
    auditService: new AuditService(repository) });
}
const filter = { branchPublicId: branchId, from: '2026-10-01', to: '2026-10-05' };
const auth = { authorization: 'Bearer admin' };

describe('branch audit history', () => {
  it('requires staff authentication and returns only authorized branches', async () => {
    const repository = new MemoryAudit();
    const unauthenticated = await request(app(repository)).get('/api/v1/audit/branches');
    const authenticated = await request(app(repository)).get('/api/v1/audit/branches').set(auth);
    expect(unauthenticated.status).toBe(401);
    expect(authenticated.status).toBe(200);
    expect(authenticated.body.data).toEqual([{ publicId: branchId, name: 'Chi nhánh chính',
      timezoneName: 'SE Asia Standard Time', isActive: true }]);
  });

  it('returns bounded events without raw audit JSON or network identifiers', async () => {
    const repository = new MemoryAudit();
    const response = await request(app(repository)).get('/api/v1/audit/events').set(auth)
      .query({ ...filter, actionCode: 'QUEUE_TICKET_CALLED', page: 2, pageSize: 10 });
    expect(response.status).toBe(200);
    expect(response.headers['cache-control']).toBe('private, no-store');
    expect(repository.lastFilter).toEqual({ ...filter, actionCode: 'QUEUE_TICKET_CALLED', page: 2, pageSize: 10 });
    expect(response.body.data).toMatchObject({ total: 1, page: 2, pageSize: 10,
      items: [{ actionCode: 'QUEUE_TICKET_CALLED', actorName: 'Lễ tân A' }] });
    expect(JSON.stringify(response.body)).not.toMatch(/oldValues|newValues|ipAddress|userAgent/);
  });

  it('rejects invalid ranges and pagination before querying the repository', async () => {
    const repository = new MemoryAudit();
    const longRange = await request(app(repository)).get('/api/v1/audit/events').set(auth)
      .query({ ...filter, to: '2026-11-10' });
    const invalidPage = await request(app(repository)).get('/api/v1/audit/events').set(auth)
      .query({ ...filter, page: 0 });
    expect(longRange.status).toBe(400);
    expect(invalidPage.status).toBe(400);
    expect(repository.lastFilter).toBeUndefined();
  });

  it('maps branch permission and missing branch errors', async () => {
    const repository = new MemoryAudit();
    repository.error = 51002;
    const denied = await request(app(repository)).get('/api/v1/audit/events').set(auth).query(filter);
    repository.error = 53750;
    const missing = await request(app(repository)).get('/api/v1/audit/events').set(auth).query(filter);
    expect(denied.status).toBe(403);
    expect(missing.status).toBe(404);
  });
});
