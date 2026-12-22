import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { describe, expect, it, vi } from 'vitest';
import { createApp } from '../src/app.js';
import { RegistrationService } from '../src/modules/registration/registration.service.js';
import type { SqlRegistrationRepository } from '../src/modules/registration/registration.repository.js';
import type { ClinicPrincipal } from '../src/modules/identity/index.js';

const principal: ClinicPrincipal = { userId: 1, publicId: randomUUID(), tokenVersion: 1, roles: [{ code: 'RECEPTIONIST', branchId: 1 }] };
const server = (service: Partial<RegistrationService>) => createApp({ databaseProbe: async () => ({ database: 'test' }),
  principalAuthenticator: { authenticate: async () => principal }, registrationService: service as RegistrationService });
const headers = { Authorization: 'Bearer qa', 'Idempotency-Key': randomUUID() };
describe('reception medicine payments and stamped receipts', () => {
  it.each([{}, { method: 'CASH' }, { method: 'CASH', expectedAmount: 0.001 }, { method: 'CARD', expectedAmount: 10 }])(
    'rejects missing amount, excessive precision and non-cash without reference: %j', async (body) => {
      const payMedicine = vi.fn();
      const result = await request(server({ payMedicine })).post(`/api/v1/reception/medicine-payments/${randomUUID()}/pay`).set(headers).send(body);
      expect(result.status).toBe(400); expect(payMedicine).not.toHaveBeenCalled();
    });
  it('passes the exact reviewed amount, authenticated operator and retry key', async () => {
    const payMedicine = vi.fn().mockResolvedValue({ status: 'PAID' }); const id = randomUUID();
    const result = await request(server({ payMedicine })).post(`/api/v1/reception/medicine-payments/${id}/pay`).set(headers)
      .send({ method: 'BANK_TRANSFER', externalTransactionId: ' ref-001 ', expectedAmount: 2002 });
    expect(result.status).toBe(200); expect(result.headers['cache-control']).toBe('no-store');
    expect(payMedicine).toHaveBeenCalledWith(principal, id, { method: 'BANK_TRANSFER', externalTransactionId: 'ref-001', expectedAmount: 2002 }, headers['Idempotency-Key'], expect.any(String));
  });
  it.each([{}, { paymentReceiptChecked: false, receiptNumber: 'TT-1' }, { paymentReceiptChecked: true, receiptNumber: '' }])(
    'requires explicit stamped receipt confirmation before handover: %j', async (body) => {
      const handoverMedicine = vi.fn(); const response = await request(server({ handoverMedicine }))
        .post(`/api/v1/dispensations/${randomUUID()}/handover`).set(headers).send(body);
      expect(response.status).toBe(400); expect(handoverMedicine).not.toHaveBeenCalled();
    });
  it('passes the checked receipt number for SQL to verify against the same session', async () => {
    const handoverMedicine = vi.fn().mockResolvedValue({ status: 'HANDED_OVER' }); const id = randomUUID();
    const result = await request(server({ handoverMedicine })).post(`/api/v1/dispensations/${id}/handover`).set(headers)
      .send({ paymentReceiptChecked: true, receiptNumber: ' TT-1 ' });
    expect(result.status).toBe(200); expect(handoverMedicine).toHaveBeenCalledWith(principal, id, 'TT-1', expect.any(String), undefined);
  });
  it.each([[54107, 422, 'MEDICINE_PRICE_CHANGED'], [54109, 409, 'MEDICINE_NOT_PAID'], [51002, 403, 'FORBIDDEN']])(
    'returns a clear error for SQL rejection %i', async (number, status, code) => {
      const repo = { payMedicine: vi.fn().mockRejectedValue({ number }) } as unknown as SqlRegistrationRepository;
      const result = await request(server(new RegistrationService(repo))).post(`/api/v1/reception/medicine-payments/${randomUUID()}/pay`)
        .set(headers).send({ method: 'CASH', expectedAmount: 10 });
      expect(result.status).toBe(status); expect(result.body.error.code).toBe(code);
    });
});
