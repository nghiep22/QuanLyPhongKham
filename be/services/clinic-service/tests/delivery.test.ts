import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { createApp } from '../src/app.js';
import { DeliveryService } from '../src/modules/delivery/delivery.service.js';
import type { DeliveryFilter, DeliveryRepository } from '../src/modules/delivery/delivery.types.js';
import type { ClinicPrincipal, PrincipalAuthenticator } from '../src/modules/identity/index.js';

const principal: ClinicPrincipal = { userId: 8, publicId: randomUUID(), tokenVersion: 1,
  roles: [{ code: 'ADMIN', branchId: null }] };
class Auth implements PrincipalAuthenticator {
  authenticate(token: string) { return token === 'admin' ? Promise.resolve(principal) : Promise.reject(new Error('bad token')); }
}
class MemoryDelivery implements DeliveryRepository {
  error?: number;
  lastFilter?: DeliveryFilter;
  lastRetry?: { eventId: string; reason: string };
  lastNotificationRetry?: { notificationId: string; reason: string };
  lastNotificationResolve?: { notificationId: string; reason: string };
  workspace(_actor: ClinicPrincipal, filter: DeliveryFilter) {
    if (this.error) return Promise.reject({ number: this.error });
    this.lastFilter = filter;
    return Promise.resolve({ ...filter, total: 1, counts: {
      outboxPending: 2, outboxRetrying: 1, outboxDead: 1,
      notificationPending: 4, notificationRetrying: 2, notificationDead: 3,
    }, recentActions: [{ id: '1', actionCode: 'NOTIFICATION_RESOLVED' as const,
      targetId: randomUUID(), occurredAtUtc: '2026-10-05T01:15:00.000Z', actorName: 'Admin' }],
    items: [{ id: randomUUID(), category: 'APPOINTMENT_CREATED',
      createdAtUtc: '2026-10-05T01:00:00.000Z', nextAttemptAtUtc: '2026-10-05T01:10:00.000Z',
      attemptCount: 5, deadLetteredAtUtc: '2026-10-05T01:10:00.000Z' }] });
  }
  retryOutbox(_actor: ClinicPrincipal, eventId: string, reason: string) {
    if (this.error) return Promise.reject({ number: this.error });
    this.lastRetry = { eventId, reason };
    return Promise.resolve({ id: eventId, status: 'QUEUED' as const });
  }
  retryNotification(_actor: ClinicPrincipal, notificationId: string, reason: string) {
    if (this.error) return Promise.reject({ number: this.error });
    this.lastNotificationRetry = { notificationId, reason };
    return Promise.resolve({ id: notificationId, status: 'QUEUED' as const });
  }
  resolveNotification(_actor: ClinicPrincipal, notificationId: string, reason: string) {
    if (this.error) return Promise.reject({ number: this.error });
    this.lastNotificationResolve = { notificationId, reason };
    return Promise.resolve({ id: notificationId, status: 'RESOLVED' as const });
  }
}
function app(repository: MemoryDelivery) {
  return createApp({ databaseProbe: async () => ({ database: 'test' }), principalAuthenticator: new Auth(),
    deliveryService: new DeliveryService(repository) });
}
const auth = { authorization: 'Bearer admin' };

describe('delivery operations', () => {
  it('requires authentication and returns bounded metadata without recipient or payload', async () => {
    const repository = new MemoryDelivery();
    const anonymous = await request(app(repository)).get('/api/v1/delivery/workspace');
    const response = await request(app(repository)).get('/api/v1/delivery/workspace').set(auth)
      .query({ kind: 'NOTIFICATION', state: 'DEAD', page: 2, pageSize: 10 });
    expect(anonymous.status).toBe(401);
    expect(response.status).toBe(200);
    expect(response.headers['cache-control']).toBe('private, no-store');
    expect(repository.lastFilter).toEqual({ kind: 'NOTIFICATION', state: 'DEAD', page: 2, pageSize: 10 });
    expect(response.body.data.counts.notificationDead).toBe(3);
    expect(response.body.data.recentActions).toEqual([expect.objectContaining({ actionCode: 'NOTIFICATION_RESOLVED' })]);
    expect(JSON.stringify(response.body)).not.toMatch(/recipient|payloadJson|lastError|body/);
  });

  it('validates filters and requires a reason before retry', async () => {
    const repository = new MemoryDelivery();
    const eventId = randomUUID();
    const filter = await request(app(repository)).get('/api/v1/delivery/workspace').set(auth)
      .query({ kind: 'UNKNOWN' });
    const reason = await request(app(repository)).post(`/api/v1/delivery/outbox/${eventId}/retry`).set(auth)
      .send({ reason: 'short' });
    expect(filter.status).toBe(400);
    expect(reason.status).toBe(400);
    expect(repository.lastFilter).toBeUndefined();
    expect(repository.lastRetry).toBeUndefined();
  });

  it('queues only an identified event and records the trimmed reason', async () => {
    const repository = new MemoryDelivery();
    const eventId = randomUUID();
    const response = await request(app(repository)).post(`/api/v1/delivery/outbox/${eventId}/retry`).set(auth)
      .send({ reason: '  Đã đối chiếu hệ thống nhận  ' });
    expect(response.status).toBe(200);
    expect(repository.lastRetry).toEqual({ eventId, reason: 'Đã đối chiếu hệ thống nhận' });
    expect(response.body.data).toEqual({ id: eventId, status: 'QUEUED' });
  });

  it('maps permission and state conflicts', async () => {
    const repository = new MemoryDelivery();
    repository.error = 51002;
    const denied = await request(app(repository)).get('/api/v1/delivery/workspace').set(auth);
    repository.error = 53982;
    const conflict = await request(app(repository)).post(`/api/v1/delivery/outbox/${randomUUID()}/retry`).set(auth)
      .send({ reason: 'Đã đối chiếu hệ thống nhận' });
    expect(denied.status).toBe(403);
    expect(conflict.status).toBe(409);
  });

  it('requeues a notification only with an identified record and audit reason', async () => {
    const repository = new MemoryDelivery();
    const notificationId = randomUUID();
    const response = await request(app(repository)).post(`/api/v1/delivery/notifications/${notificationId}/retry`)
      .set(auth).send({ reason: '  Đã đối chiếu với nhà cung cấp  ' });
    expect(response.status).toBe(200);
    expect(repository.lastNotificationRetry).toEqual({ notificationId, reason: 'Đã đối chiếu với nhà cung cấp' });
    expect(response.body.data).toEqual({ id: notificationId, status: 'QUEUED' });
  });

  it('rejects invalid notification retry and reports stale appointment state', async () => {
    const repository = new MemoryDelivery();
    const malformed = await request(app(repository)).post('/api/v1/delivery/notifications/bad/retry')
      .set(auth).send({ reason: 'Đã đối chiếu với nhà cung cấp' });
    repository.error = 53983;
    const stale = await request(app(repository)).post(`/api/v1/delivery/notifications/${randomUUID()}/retry`)
      .set(auth).send({ reason: 'Đã đối chiếu với nhà cung cấp' });
    expect(malformed.status).toBe(400);
    expect(stale.status).toBe(409);
    expect(stale.body.error.code).toBe('DELIVERY_NOTIFICATION_STALE');
  });

  it('closes a dead notification with a trimmed reason and reports state conflicts', async () => {
    const repository = new MemoryDelivery();
    const notificationId = randomUUID();
    const closed = await request(app(repository)).post(`/api/v1/delivery/notifications/${notificationId}/resolve`)
      .set(auth).send({ reason: '  Đã xác minh lịch hẹn cũ  ' });
    expect(closed.status).toBe(200);
    expect(closed.body.data).toEqual({ id: notificationId, status: 'RESOLVED' });
    expect(repository.lastNotificationResolve).toEqual({ notificationId, reason: 'Đã xác minh lịch hẹn cũ' });
    repository.error = 53982;
    const conflict = await request(app(repository)).post(`/api/v1/delivery/notifications/${notificationId}/resolve`)
      .set(auth).send({ reason: 'Đã xác minh lịch hẹn cũ' });
    expect(conflict.status).toBe(409);
    repository.error = 51002;
    const denied = await request(app(repository)).post(`/api/v1/delivery/notifications/${notificationId}/resolve`)
      .set(auth).send({ reason: 'Đã xác minh lịch hẹn cũ' });
    expect(denied.status).toBe(403);
  });
});
