import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { describe, expect, it, vi } from 'vitest';
import { createApp } from '../src/app.js';
import type { ClinicPrincipal, PrincipalAuthenticator } from '../src/modules/identity/index.js';
import { RegistrationService } from '../src/modules/registration/index.js';
import type { SqlRegistrationRepository } from '../src/modules/registration/registration.repository.js';

const principal: ClinicPrincipal = { userId: 42, publicId: randomUUID(), tokenVersion: 1,
  roles: [{ code: 'RECEPTIONIST', branchId: 1 }] };
const auth: PrincipalAuthenticator = {
  authenticate: async () => principal,
};

function appWith(service: Partial<RegistrationService>) {
  return createApp({ databaseProbe: async () => ({ database: 'test' }), principalAuthenticator: auth,
    registrationService: service as RegistrationService });
}

describe('registration routes', () => {
  it('returns the service prepayment rows with the limit state', async () => {
    const servicePrepayments = vi.fn().mockResolvedValue({ items: [], limit: 200, truncated: true });
    const branchPublicId = randomUUID();
    const result = await request(appWith({ servicePrepayments })).get('/api/v1/reception/service-prepayments')
      .set('Authorization', 'Bearer demo').query({ branchPublicId, query: ' D0001 ' });
    expect(result.status).toBe(200);
    expect(result.body).toMatchObject({ data: [], meta: { limit: 200, truncated: true } });
    expect(servicePrepayments.mock.calls[0]?.slice(1, 3)).toEqual([branchPublicId, 'D0001']);
  });

  it.each([-1, '180000', 1e15])('rejects an invalid staff-confirmed amount: %j', async (expectedAmount) => {
    const register = vi.fn(); const recordServicePrepayment = vi.fn();
    const server = appWith({ register, recordServicePrepayment });
    const headers = { Authorization: 'Bearer demo', 'Idempotency-Key': randomUUID() };
    const result = await request(server).post(`/api/v1/reception/arrivals/${randomUUID()}/register`)
      .set(headers).send({ patientPublicId: randomUUID(), paymentMethod: 'CASH', expectedAmount });
    const order = await request(server).post(`/api/v1/reception/service-prepayments/${randomUUID()}/pay`)
      .set(headers).send({ method: 'CASH', expectedAmount });
    expect(result.status).toBe(400); expect(order.status).toBe(400);
    expect(register).not.toHaveBeenCalled(); expect(recordServicePrepayment).not.toHaveBeenCalled();
  });

  it('returns a recoverable price-change error for registration', async () => {
    const repository = { register: vi.fn().mockRejectedValue({ number: 53824 }) } as unknown as SqlRegistrationRepository;
    const result = await request(appWith(new RegistrationService(repository)))
      .post(`/api/v1/reception/arrivals/${randomUUID()}/register`)
      .set('Authorization', 'Bearer demo').set('Idempotency-Key', randomUUID())
      .send({ patientPublicId: randomUUID(), paymentMethod: 'CASH', expectedAmount: 180000 });
    expect(result.status).toBe(422);
    expect(result.body.error.code).toBe('REGISTRATION_PRICE_CHANGED');
  });
  it.each([53810, 53813, 53822, 53268])('does not expose malformed ODBC text for SQL error %i', async (number) => {
    const databaseError = Object.assign(new Error('[Microsoft][ODBC Driver 18][SQL Server]Gi�y t� kh�ng kh�p'), { number });
    const repository = { register: vi.fn().mockRejectedValue(databaseError) } as unknown as SqlRegistrationRepository;
    const result = await request(appWith(new RegistrationService(repository)))
      .post(`/api/v1/reception/arrivals/${randomUUID()}/register`)
      .set('Authorization', 'Bearer demo').set('Idempotency-Key', randomUUID())
      .send({ patientPublicId: randomUUID(), paymentMethod: 'CASH' });
    expect(result.status).toBe(number === 53810 || number === 53813 ? 400 : 409);
    expect(result.body.error.message).not.toMatch(/ODBC|Microsoft|�/);
    if (number === 53813) expect(result.body.error.code).toBe('PATIENT_IDENTITY_MISMATCH');
  });
  it('accepts a service for automatic room routing without a slot, doctor or room from the caller', async () => {
    const register = vi.fn().mockResolvedValue({ encounterPublicId: randomUUID(), queueTicketPublicId: randomUUID(),
      paymentPublicId: randomUUID(), displayNumber: 'D0001', paymentAmount: '180000.00' });
    const body = { patientPublicId: randomUUID(), servicePublicId: randomUUID(), paymentMethod: 'CASH', expectedAmount: 180000 };
    const arrivalId = randomUUID(); const key = randomUUID();
    const result = await request(appWith({ register })).post(`/api/v1/reception/arrivals/${arrivalId}/register`)
      .set('Authorization', 'Bearer demo').set('Idempotency-Key', key).send(body);
    expect(result.status).toBe(200);
    expect(register).toHaveBeenCalledWith(principal, arrivalId, { ...body, priorityLevel: 0 }, key, expect.any(String));
  });
  it('validates service payments and forwards the operator, order, bank reference and retry key', async () => {
    const recordServicePrepayment = vi.fn().mockResolvedValue({ publicId: randomUUID() });
    const app = appWith({ recordServicePrepayment });
    const serviceId = randomUUID(); const key = randomUUID();
    const path = `/api/v1/reception/service-prepayments/${serviceId}/pay`;
    expect((await request(app).post(path).send({ method: 'CASH' })).status).toBe(401);
    expect((await request(app).post(path).set('Authorization', 'Bearer demo')
      .send({ method: 'CASH' })).status).toBe(400);
    expect((await request(app).post(path).set('Authorization', 'Bearer demo').set('Idempotency-Key', key)
      .send({ method: 'CARD', externalTransactionId: '   ' })).status).toBe(400);
    expect(recordServicePrepayment).not.toHaveBeenCalled();
    const result = await request(app).post(path).set('Authorization', 'Bearer demo').set('Idempotency-Key', key)
      .send({ method: 'BANK_TRANSFER', externalTransactionId: ' bank-123 ', expectedAmount: 180000 });
    expect(result.status).toBe(200);
    expect(result.headers['cache-control']).toBe('no-store');
    expect(recordServicePrepayment).toHaveBeenCalledWith(principal, serviceId,
      { method: 'BANK_TRANSFER', externalTransactionId: 'bank-123', expectedAmount: 180000 }, key, expect.any(String));
  });

  it.each([
    [53803, 404, 'SERVICE_ORDER_NOT_FOUND'],
    [53814, 409, 'IDEMPOTENCY_KEY_REUSED'],
    [53822, 409, 'REGISTRATION_STATE_CONFLICT'],
    [53823, 409, 'REGISTRATION_STATE_CONFLICT'],
    [53824, 422, 'REGISTRATION_PRICE_CHANGED'],
    [51002, 403, 'FORBIDDEN'],
  ])('returns a domain response for SQL error %i during service payment', async (number, status, code) => {
    const repository = { recordServicePrepayment: vi.fn().mockRejectedValue({ originalError: { number } }) } as unknown as SqlRegistrationRepository;
    const app = appWith(new RegistrationService(repository));
    const result = await request(app).post(`/api/v1/reception/service-prepayments/${randomUUID()}/pay`)
      .set('Authorization', 'Bearer demo').set('Idempotency-Key', randomUUID()).send({ method: 'CASH' });
    expect(result.status).toBe(status);
    expect(result.body.error.code).toBe(code);
  });

  it('requires authentication and an idempotency key to issue a ticket', async () => {
    const issue = vi.fn().mockResolvedValue({ publicId: randomUUID(), displayNumber: 'D0001' });
    const app = appWith({ issue });
    const body = { branchPublicId: randomUUID(), displayName: 'Nguyễn Văn A', identityLast4: '1234' };
    expect((await request(app).post('/api/v1/reception/arrivals').send(body)).status).toBe(401);
    expect((await request(app).post('/api/v1/reception/arrivals')
      .set('Authorization', 'Bearer demo').send(body)).status).toBe(400);
    const key = randomUUID();
    const response = await request(app).post('/api/v1/reception/arrivals')
      .set('Authorization', 'Bearer demo').set('Idempotency-Key', key).send(body);
    expect(response.status).toBe(201);
    expect(response.body.data.displayNumber).toBe('D0001');
    expect(issue).toHaveBeenCalledWith(principal, body, key, expect.any(String));
  });

  it('registers the called ticket with payment details and returns the same number', async () => {
    const register = vi.fn().mockResolvedValue({ encounterPublicId: randomUUID(),
      queueTicketPublicId: randomUUID(), paymentPublicId: randomUUID(),
      displayNumber: 'D0001', paymentAmount: '200000.00' });
    const app = appWith({ register });
    const arrivalId = randomUUID(); const key = randomUUID();
    const body = { patientPublicId: randomUUID(), priorityLevel: 0, paymentMethod: 'CASH' };
    const response = await request(app).post(`/api/v1/reception/arrivals/${arrivalId}/register`)
      .set('Authorization', 'Bearer demo').set('Idempotency-Key', key).send(body);
    expect(response.status).toBe(200);
    expect(response.body.data).toMatchObject({ displayNumber: 'D0001', paymentAmount: '200000.00' });
    expect(register).toHaveBeenCalledWith(principal, arrivalId, body, key, expect.any(String));
  });

  it('calls only the selected lane and lets an absent person return to its end', async () => {
    const branchPublicId = randomUUID(); const arrivalId = randomUUID();
    const callNext = vi.fn().mockResolvedValue({ publicId: arrivalId, displayNumber: 'D0001' });
    const recall = vi.fn().mockResolvedValue({ status: 'CALLED' });
    const defer = vi.fn().mockResolvedValue({ status: 'WAITING' });
    const app = appWith({ callNext, recall, defer });
    const invalid = await request(app).post('/api/v1/reception/arrivals/call-next')
      .set('Authorization', 'Bearer demo').send({ branchPublicId });
    expect(invalid.status).toBe(400);
    const called = await request(app).post('/api/v1/reception/arrivals/call-next')
      .set('Authorization', 'Bearer demo').send({ branchPublicId, arrivalChannel: 'DIRECT' });
    expect(called.status).toBe(200);
    expect(callNext).toHaveBeenCalledWith(principal, branchPublicId, 'DIRECT', expect.any(String));
    const recalled = await request(app).post(`/api/v1/reception/arrivals/${arrivalId}/recall`)
      .set('Authorization', 'Bearer demo');
    const deferred = await request(app).post(`/api/v1/reception/arrivals/${arrivalId}/defer`)
      .set('Authorization', 'Bearer demo');
    expect(recalled.body.data.status).toBe('CALLED');
    expect(deferred.body.data.status).toBe('WAITING');
    expect(recall).toHaveBeenCalledWith(principal, arrivalId, expect.any(String));
    expect(defer).toHaveBeenCalledWith(principal, arrivalId, expect.any(String));
  });
});
