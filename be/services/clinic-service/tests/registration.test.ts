import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { describe, expect, it, vi } from 'vitest';
import { createApp } from '../src/app.js';
import type { ClinicPrincipal, PrincipalAuthenticator } from '../src/modules/identity/index.js';
import type { RegistrationService } from '../src/modules/registration/index.js';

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
