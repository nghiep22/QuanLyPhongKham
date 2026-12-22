import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { describe, expect, it, vi } from 'vitest';
import { createApp } from '../src/app.js';
import { BillingService } from '../src/modules/billing/billing.service.js';
import type { BillingBranch, BillingRepository, InvoiceDetail } from '../src/modules/billing/billing.types.js';
import type { ClinicPrincipal, PrincipalAuthenticator } from '../src/modules/identity/index.js';

const branchId = '8DFFE243-78B2-F111-9787-387A0E5C4A9E'; const encounterId = randomUUID(); const invoiceId = randomUUID();
const allocationId = randomUUID(); const paymentId = randomUUID(); const refundId = randomUUID();
const billingBranch: BillingBranch = { publicId: branchId, code: 'MAIN', name: 'Chi nhánh chính',
  timezoneName: 'SE Asia Standard Time', medicalLicenseNo: 'PK-001', phone: '02812345678',
  email: 'main@example.test', addressLine: '1 Đường A', ward: 'Phường 1', district: 'Quận 1',
  province: 'TP. Hồ Chí Minh' };
const principal: ClinicPrincipal = { userId: 42, publicId: randomUUID(), tokenVersion: 1,
  roles: [{ code: 'CASHIER', branchId: 1 }] };
class Auth implements PrincipalAuthenticator {
  authenticate(token: string) { return token === 'valid' ? Promise.resolve(principal) : Promise.reject(new Error('invalid')); }
}
const authorization = { authorization: 'Bearer valid' };
function detail(): InvoiceDetail {
  return { publicId: invoiceId, number: 'HD-1', status: 'DRAFT', encounterPublicId: encounterId,
    encounterCode: 'LK-1', patientPublicId: randomUUID(), patientCode: 'BN-1', patientName: 'Nguyễn An', currency: 'VND',
    supersedesInvoicePublicId: null, subtotalAmount: '100000.00', discountAmount: '0.00', taxAmount: '0.00',
    totalAmount: '100000.00', insuranceAmount: '0.00', patientPayableAmount: '100000.00', paidAmount: '0.00',
    refundedAmount: '0.00', balanceDue: '100000.00', issuedAtUtc: null, dueAtUtc: null, voidedAtUtc: null,
    voidReason: null, createdAtUtc: new Date().toISOString(), items: [], payments: [], refunds: [] };
}
function fixture() {
  const invoice = detail();
  const repository = {
    branches: vi.fn().mockResolvedValue([billingBranch]),
    workspace: vi.fn().mockResolvedValue({ encounters: [], invoices: [],
      encountersTruncated: false, invoicesTruncated: false }),
    get: vi.fn().mockImplementation(async () => invoice), create: vi.fn().mockResolvedValue(invoiceId),
    synchronize: vi.fn().mockResolvedValue(undefined), addManualItem: vi.fn().mockResolvedValue(randomUUID()),
    setInsurance: vi.fn().mockResolvedValue(undefined), issue: vi.fn().mockImplementation(async () => { invoice.status = 'ISSUED'; }),
    recordPayment: vi.fn().mockImplementation(async () => { invoice.status = 'PAID'; invoice.paidAmount = '100000.00';
      invoice.balanceDue = '0.00'; return paymentId; }), refund: vi.fn().mockResolvedValue(refundId),
    voidInvoice: vi.fn().mockImplementation(async () => { invoice.status = 'VOID'; }),
  } as unknown as BillingRepository;
  const app = createApp({ databaseProbe: async () => ({ database: 'test' }), principalAuthenticator: new Auth(),
    billingService: new BillingService(repository) });
  return { app, repository };
}

describe('billing API', () => {
  it('requires authentication and exposes public identifiers only', async () => {
    const { app } = fixture();
    expect((await request(app).get('/api/v1/billing/branches')).status).toBe(401);
    const result = await request(app).get('/api/v1/billing/branches').set(authorization);
    expect(result.status).toBe(200); expect(result.body.data[0]).toEqual(billingBranch);
    expect(result.body.data[0]).not.toHaveProperty('branchId');
    expect((await request(app).get('/api/v1/billing/workspace')
      .query({ branchPublicId: result.body.data[0].publicId }).set(authorization)).status).toBe(200);
  });
  it('forwards the workspace search and the encounter to keep in view', async () => {
    const { app, repository } = fixture();
    const query = { branchPublicId: billingBranch.publicId, query: ' HD-01 ', encounterPublicId: encounterId };
    expect((await request(app).get('/api/v1/billing/workspace').query(query).set(authorization)).status).toBe(200);
    expect(vi.mocked(repository.workspace).mock.calls[0]?.slice(1, 3)).toEqual([billingBranch.publicId,
      { query: 'HD-01', encounterPublicId: encounterId }]);
    expect((await request(app).get('/api/v1/billing/workspace')
      .query({ ...query, encounterPublicId: 'sai' }).set(authorization)).status).toBe(400);
  });
  it('creates, synchronizes and issues an invoice with an idempotency key', async () => {
    const { app, repository } = fixture(); const key = randomUUID();
    expect((await request(app).post(`/api/v1/encounters/${encounterId}/invoices`).set(authorization).send({})).status).toBe(201);
    expect((await request(app).post(`/api/v1/invoices/${invoiceId}/synchronize`).set(authorization)).status).toBe(200);
    expect((await request(app).post(`/api/v1/invoices/${invoiceId}/issue`).set(authorization).send({})).status).toBe(400);
    const issued = await request(app).post(`/api/v1/invoices/${invoiceId}/issue`).set(authorization)
      .set('Idempotency-Key', key).send({});
    expect(issued.status).toBe(200); expect(issued.body.data.status).toBe('ISSUED');
    expect(vi.mocked(repository.issue).mock.calls[0]?.[3]).toBe(key);
  });
  it('validates non-cash transactions and forwards payment/refund idempotency keys', async () => {
    const { app, repository } = fixture(); const key = randomUUID();
    const invalid = await request(app).post(`/api/v1/invoices/${invoiceId}/payments`).set(authorization)
      .set('Idempotency-Key', key).send({ amount: 100000, method: 'CARD' });
    const paid = await request(app).post(`/api/v1/invoices/${invoiceId}/payments`).set(authorization)
      .set('Idempotency-Key', key).send({ amount: 100000, method: 'CASH' });
    const refunded = await request(app).post(`/api/v1/payment-allocations/${allocationId}/refunds`).set(authorization)
      .set('Idempotency-Key', key).send({ amount: 50000, method: 'CASH', reason: 'Khách yêu cầu hoàn' });
    expect(invalid.status).toBe(400); expect(paid.status).toBe(201); expect(refunded.status).toBe(201);
    expect(vi.mocked(repository.recordPayment).mock.calls[0]?.[3]).toBe(key);
    expect(vi.mocked(repository.refund).mock.calls[0]?.[3]).toBe(key);
  });
  it('validates and forwards a refund for a cancelled service order', async () => {
    const { app, repository } = fixture(); const key = randomUUID(); const serviceId = randomUUID();
    repository.refundService = vi.fn().mockResolvedValue(refundId);
    const url = `/api/v1/billing/service-refunds/${serviceId}`;
    const body = { amount: 321000, method: 'CASH', reason: 'Hoàn tiền chỉ định đã hủy' };
    for (const invalid of [{ ...body, method: 'CARD' }, { ...body, reason: 'ngắn' }, { ...body, amount: 0 }])
      expect((await request(app).post(url).set(authorization).set('Idempotency-Key', key).send(invalid)).status).toBe(400);
    expect((await request(app).post(url).set(authorization).send(body)).status).toBe(400);
    expect(repository.refundService).not.toHaveBeenCalled();
    const refunded = await request(app).post(url).set(authorization).set('Idempotency-Key', key).send(body);
    expect(refunded.status).toBe(201); expect(refunded.body.data.publicId).toBe(refundId);
    expect(vi.mocked(repository.refundService).mock.calls[0]?.slice(1, 4)).toEqual([serviceId, body, key]);
  });
  it('refunds returned medicine with an idempotency key and a written reason', async () => {
    const { app, repository } = fixture(); const key = randomUUID(); const dispensationId = randomUUID();
    repository.refundMedicineReturn = vi.fn().mockResolvedValue(refundId);
    const url = `/api/v1/billing/medicine-return-refunds/${dispensationId}`;
    const body = { amount: 2000, method: 'CASH', reason: 'Hoàn tiền thuốc đã trả lại' };
    for (const invalid of [{ ...body, method: 'CARD' }, { ...body, reason: 'ngắn' }, { ...body, amount: 0 }])
      expect((await request(app).post(url).set(authorization).set('Idempotency-Key', key).send(invalid)).status).toBe(400);
    expect((await request(app).post(url).set(authorization).send(body)).status).toBe(400);
    expect(repository.refundMedicineReturn).not.toHaveBeenCalled();
    const refunded = await request(app).post(url).set(authorization).set('Idempotency-Key', key).send(body);
    expect(refunded.status).toBe(201); expect(refunded.body.data.publicId).toBe(refundId);
    expect(vi.mocked(repository.refundMedicineReturn).mock.calls[0]?.slice(1, 4)).toEqual([dispensationId, body, key]);
  });
  it('lists medicine refunds for one branch only', async () => {
    const { app, repository } = fixture(); const id = randomUUID();
    repository.medicineRefunds = vi.fn().mockResolvedValue([]);
    expect((await request(app).get('/api/v1/billing/medicine-return-refunds').set(authorization)).status).toBe(400);
    expect((await request(app).get('/api/v1/billing/medicine-return-refunds').query({ branchPublicId: id }).set(authorization)).status).toBe(200);
    expect(vi.mocked(repository.medicineRefunds).mock.calls[0]?.[1]).toBe(id);
  });
  it.each([[54128, 409, 'MEDICINE_REFUND_DONE'], [54129, 422, 'MEDICINE_REFUND_AMOUNT_CHANGED'], [54127, 409, 'BILLING_CONFLICT'],
    [54122, 404, 'BILLING_NOT_FOUND'], [54121, 400, 'BILLING_VALIDATION_ERROR'], [51002, 403, 'BILLING_FORBIDDEN']])(
    'maps medicine refund SQL rejection %i', async (number, status, code) => {
      const { app, repository } = fixture(); repository.refundMedicineReturn = vi.fn().mockRejectedValue({ number });
      const response = await request(app).post(`/api/v1/billing/medicine-return-refunds/${randomUUID()}`).set(authorization)
        .set('Idempotency-Key', randomUUID()).send({ amount: 1000, method: 'CASH', reason: 'Hoàn tiền thuốc đã trả lại' });
      expect(response.status).toBe(status); expect(response.body.error.code).toBe(code);
    });
  it.each([[53433, 409, 'SERVICE_REFUND_ORDER_ACTIVE'], [53434, 409, 'SERVICE_REFUND_INVOICED'], [53435, 409, 'SERVICE_REFUND_DONE'],
    [53436, 422, 'SERVICE_REFUND_AMOUNT_CHANGED'], [51002, 403, 'BILLING_FORBIDDEN'], [54003, 404, 'BILLING_NOT_FOUND']])(
    'maps service refund SQL rejection %i', async (number, status, code) => {
      const { app, repository } = fixture(); repository.refundService = vi.fn().mockRejectedValue({ number });
      const response = await request(app).post(`/api/v1/billing/service-refunds/${randomUUID()}`).set(authorization)
        .set('Idempotency-Key', randomUUID()).send({ amount: 1000, method: 'CASH', reason: 'Hoàn tiền chỉ định đã hủy' });
      expect(response.status).toBe(status); expect(response.body.error.code).toBe(code);
    });
  it('forwards fractional invoice quantities and monetary amounts exactly as submitted', async () => {
    const { app, repository } = fixture();
    const item = { name: 'Khoản thu kiểm thử', quantity: 1.001, unitPrice: 0.29, discountAmount: 0.07 };
    const payment = { amount: 0.29, method: 'CASH' };
    const added = await request(app).post(`/api/v1/invoices/${invoiceId}/items`).set(authorization).send(item);
    const paid = await request(app).post(`/api/v1/invoices/${invoiceId}/payments`)
      .set(authorization).set('Idempotency-Key', randomUUID()).send(payment);
    expect([added.status, paid.status]).toEqual([201, 201]);
    expect(vi.mocked(repository.addManualItem).mock.calls[0]?.[2]).toEqual(item);
    expect(vi.mocked(repository.recordPayment).mock.calls[0]?.[2]).toEqual(payment);
  });
  it.each([['quantity', 1.0011], ['unitPrice', 0.291]] as const)('rejects excess decimal places in %s', async (field, value) => {
    const { app, repository } = fixture();
    const item = { name: 'Khoản thu kiểm thử', quantity: 1, unitPrice: 100, [field]: value };
    const result = await request(app).post(`/api/v1/invoices/${invoiceId}/items`).set(authorization).send(item);
    expect(result.status).toBe(400);
    expect(result.body.error.details.fields).toContainEqual(expect.objectContaining({ path: field }));
    expect(repository.addManualItem).not.toHaveBeenCalled();
  });
  it('maps completeness and overpayment races to a safe conflict', async () => {
    const { app, repository } = fixture();
    vi.mocked(repository.issue).mockRejectedValueOnce({ number: 53429, message: 'internal charge details' });
    const result = await request(app).post(`/api/v1/invoices/${invoiceId}/issue`).set(authorization)
      .set('Idempotency-Key', randomUUID()).send({});
    expect(result.status).toBe(409); expect(result.body.error.code).toBe('BILLING_CONFLICT');
    expect(JSON.stringify(result.body)).not.toContain('internal charge details');
  });
  it.each([
    [53424, 'BILLING_ENCOUNTER_NOT_COMPLETE'], [53425, 'BILLING_SERVICES_NOT_COMPLETE'],
    [53426, 'BILLING_DRAFT_PRESCRIPTION'], [53427, 'BILLING_OPEN_DISPENSATION'],
    [53430, 'BILLING_PREPAYMENT_EXCEEDS_PAYABLE'], [53431, 'BILLING_INSURANCE_EXCEEDS_TOTAL'],
  ])('identifies the workflow blocking invoice issuance for SQL %i', async (number, code) => {
    const { app, repository } = fixture();
    vi.mocked(repository.issue).mockRejectedValueOnce({ number, message: 'private clinical details' });
    const result = await request(app).post(`/api/v1/invoices/${invoiceId}/issue`).set(authorization)
      .set('Idempotency-Key', randomUUID()).send({});
    expect(result.status).toBe(409);
    expect(result.body.error.code).toBe(code);
    expect(JSON.stringify(result.body)).not.toContain('private clinical details');
  });

});
