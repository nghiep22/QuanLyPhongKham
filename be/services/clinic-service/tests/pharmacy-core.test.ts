import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { describe, expect, it, vi } from 'vitest';
import { createApp } from '../src/app.js';
import { PharmacyService } from '../src/modules/pharmacy/pharmacy.service.js';
import type { PharmacyRepository, PrescriptionDetail } from '../src/modules/pharmacy/pharmacy.types.js';
import type { ClinicPrincipal, PrincipalAuthenticator } from '../src/modules/identity/index.js';

const branchId = '8DFFE243-78B2-F111-9787-387A0E5C4A9E'; const encounterId = randomUUID(); const prescriptionId = randomUUID();
const itemId = randomUUID(); const locationId = randomUUID(); const batchId = randomUUID();
const principal: ClinicPrincipal = { userId: 42, publicId: randomUUID(), tokenVersion: 1,
  roles: [{ code: 'PHARMACIST', branchId: 1 }] };
class Auth implements PrincipalAuthenticator {
  authenticate(token: string) {
    return token === 'valid' ? Promise.resolve(principal) : Promise.reject(new Error('invalid token'));
  }
}
const authorization = { authorization: 'Bearer valid' };
function detail(): PrescriptionDetail {
  return { publicId: prescriptionId, code: 'DT-1', status: 'DRAFT', encounterPublicId: encounterId,
    patientPublicId: randomUUID(), patientCode: 'BN-1', patientName: 'Nguyễn An', issuedAtUtc: null,
    validUntil: '2026-09-21', itemCount: 0, clinicalNotes: null, generalInstructions: null,
    branch: { publicId: branchId, code: 'MAIN', name: 'Chi nhánh chính', timezoneName: 'SE Asia Standard Time',
      medicalLicenseNo: 'PK-001', phone: '02812345678', email: 'main@example.test', addressLine: '1 Đường A',
      ward: 'Phường 1', district: 'Quận 1', province: 'TP. Hồ Chí Minh' },
    prescriber: { publicId: randomUUID(), fullName: 'Bác sĩ An', medicalLicenseNo: 'BS-001',
      academicTitle: null },
    patient: { dateOfBirth: '1990-01-01', gender: 'MALE', phone: null, addressLine: null,
      healthInsuranceNo: null },
    items: [], dispensations: [], dispensedItems: [], drugAllergies: [], allergyAlerts: [] };
}
function fixture() {
  const rx = detail();
  const repository = {
    branches: vi.fn().mockResolvedValue([{ publicId: branchId, code: 'MAIN', name: 'Chi nhánh chính',
      timezoneName: 'SE Asia Standard Time' }]),
    workspace: vi.fn().mockResolvedValue({ locations: [], medicines: [], batches: [], prescriptions: [],
      prescriptionsTruncated: false, lowStock: [] }),
    listDispensingBatches: vi.fn().mockResolvedValue([]),
    get: vi.fn().mockImplementation(async () => rx),
    createPrescription: vi.fn().mockResolvedValue(prescriptionId),
    addItem: vi.fn().mockImplementation(async () => { rx.itemCount += 1; return itemId; }),
    updateItem: vi.fn().mockResolvedValue(undefined),
    removeItem: vi.fn().mockResolvedValue(undefined),
    issue: vi.fn().mockImplementation(async () => { rx.status = 'ISSUED'; }),
    openDispensation: vi.fn().mockResolvedValue(randomUUID()),
    receive: vi.fn().mockResolvedValue(randomUUID()),
    dispense: vi.fn().mockResolvedValue(randomUUID()),
    reverse: vi.fn().mockResolvedValue(randomUUID()),
    reconcile: vi.fn().mockResolvedValue([]),
  } as unknown as PharmacyRepository;
  const app = createApp({ databaseProbe: async () => ({ database: 'test' }),
    principalAuthenticator: new Auth(), pharmacyService: new PharmacyService(repository) });
  return { app, repository };
}

describe('pharmacy API', () => {
  it('reports a rejected over-dispense as correctable without an uncertain transaction', async () => {
    const service = new PharmacyService({} as PharmacyRepository);
    await expect(service.run(async () => { throw { number: 53328 }; }))
      .rejects.toMatchObject({ status: 422, code: 'PHARMACY_QUANTITY_EXCEEDED' });
  });
  it('takes back handed-over medicine with a valid quantity, reason and idempotency key', async () => {
    const { app, repository } = fixture(); const key = randomUUID(); const returnId = randomUUID();
    repository.returnMedicine = vi.fn().mockResolvedValue(returnId);
    const url = `/api/v1/pharmacy/dispensation-items/${itemId}/returns`;
    const body = { quantity: 1.5, returnLocationPublicId: locationId, reason: 'Bệnh nhân trả thuốc thừa' };
    for (const invalid of [{ ...body, quantity: 0 }, { ...body, quantity: 1.0001 }, { ...body, reason: 'ngắn' }, { ...body, disposition: 'SELLABLE' }])
      expect((await request(app).post(url).set(authorization).set('Idempotency-Key', key).send(invalid)).status).toBe(400);
    expect((await request(app).post(url).set(authorization).send(body)).status).toBe(400);
    expect(repository.returnMedicine).not.toHaveBeenCalled();
    const result = await request(app).post(url).set(authorization).set('Idempotency-Key', key).send(body);
    expect(result.status).toBe(201); expect(result.body.data.publicId).toBe(returnId);
    expect(vi.mocked(repository.returnMedicine).mock.calls[0]?.slice(1, 4)).toEqual([itemId, body, key]);
  });
  it.each([[54121, 400, 'PHARMACY_VALIDATION_ERROR'], [54122, 404, 'PHARMACY_NOT_FOUND'], [54123, 409, 'MEDICINE_RETURN_NOT_HANDED_OVER'],
    [54124, 422, 'MEDICINE_RETURN_QUANTITY_EXCEEDED'], [54125, 409, 'MEDICINE_RETURN_INSURED'], [54126, 422, 'MEDICINE_RETURN_LOCATION'],
    [54127, 409, 'PHARMACY_CONFLICT'], [54130, 409, 'PHARMACY_ALREADY_HANDED_OVER'], [51002, 403, 'PHARMACY_FORBIDDEN']])(
    'maps medicine return SQL rejection %i', async (number, status, code) => {
      const service = new PharmacyService({} as PharmacyRepository);
      await expect(service.run(async () => { throw { number }; })).rejects.toMatchObject({ status, code });
    });
  it('requires authentication and returns public identifiers only', async () => {
    const { app } = fixture();
    expect((await request(app).get('/api/v1/pharmacy/branches')).status).toBe(401);
    const result = await request(app).get('/api/v1/pharmacy/branches').set(authorization);
    expect(result.status).toBe(200);
    expect(result.body.data[0].publicId).toBe(branchId);
    expect(result.body.data[0]).not.toHaveProperty('branchId');
    expect((await request(app).get('/api/v1/pharmacy/workspace')
      .query({ branchPublicId: result.body.data[0].publicId }).set(authorization)).status).toBe(200);
  });
  it('forwards the workspace search', async () => {
    const { app, repository } = fixture();
    expect((await request(app).get('/api/v1/pharmacy/workspace')
      .query({ branchPublicId: branchId, query: ' DT-01 ' }).set(authorization)).status).toBe(200);
    expect(vi.mocked(repository.workspace).mock.calls[0]?.slice(1, 3)).toEqual([branchId, { query: 'DT-01' }]);
  });
  it('loads batches for the requested session and prescription item', async () => {
    const { app, repository } = fixture();
    const sessionId = randomUUID();
    const batch = { publicId: batchId, medicinePublicId: randomUUID(), locationPublicId: locationId,
      batchNumber: 'FEFO-QA', expiryDate: '2026-12-30', status: 'AVAILABLE', salePrice: '1000.00',
      quantityOnHand: '2.001', availableQuantity: '1.001' };
    vi.mocked(repository.listDispensingBatches).mockResolvedValue([batch]);
    const endpoint = `/api/v1/dispensations/${sessionId}/items/${itemId}/batches`;
    expect((await request(app).get(endpoint)).status).toBe(401);
    expect((await request(app).get(`/api/v1/dispensations/${sessionId}/items/invalid/batches`).set(authorization)).status).toBe(400);
    const result = await request(app).get(endpoint).set(authorization);
    expect(result.status).toBe(200);
    expect(result.body.data).toEqual([batch]);
    expect(vi.mocked(repository.listDispensingBatches).mock.calls).toEqual([[principal, sessionId, itemId, expect.any(String)]]);
  });
  it.each([[51002, 403], [53914, 404], [53325, 409]])('maps a rejected batch lookup from SQL %i to HTTP %i', async (number, status) => {
    const { app, repository } = fixture();
    vi.mocked(repository.listDispensingBatches).mockRejectedValue({ number });
    const result = await request(app).get(`/api/v1/dispensations/${randomUUID()}/items/${itemId}/batches`).set(authorization);
    expect(result.status).toBe(status);
  });
  it('creates, adds an item and issues a draft with validated UUIDs', async () => {
    const { app } = fixture();
    const created = await request(app).post(`/api/v1/encounters/${encounterId}/prescriptions`)
      .set(authorization).send({ validDays: 7 });
    const invalid = await request(app).post('/api/v1/prescriptions/not-a-uuid/items')
      .set(authorization).send({});
    const item = await request(app).post(`/api/v1/prescriptions/${prescriptionId}/items`).set(authorization)
      .send({ medicinePublicId: randomUUID(), prescribedQuantity: 5, dose: '1 viên',
        frequency: 'Ngày hai lần', usageInstruction: 'Uống sau ăn' });
    const issued = await request(app).post(`/api/v1/prescriptions/${prescriptionId}/issue`).set(authorization);
    expect(created.status).toBe(201);
    expect(invalid.status).toBe(400);
    expect(item.body.data.itemCount).toBe(1);
    expect(issued.body.data.status).toBe('ISSUED');
  });
  it('edits and removes a draft item only with the version the doctor saw', async () => {
    const { app, repository } = fixture(); const rowVersion = 'AAAAAAAAB9E=';
    const url = `/api/v1/prescriptions/${prescriptionId}/items/${itemId}`;
    const body = { medicinePublicId: randomUUID(), prescribedQuantity: 3, dose: '1 viên', frequency: 'Ngày một lần', usageInstruction: 'Sau ăn' };
    expect((await request(app).patch(url).set(authorization).send(body)).status).toBe(428);
    expect((await request(app).delete(url).set(authorization)).status).toBe(428);
    expect((await request(app).delete(url).set(authorization).set('if-match', 'W/"1"')).status).toBe(400);
    expect((await request(app).patch(url).set(authorization).set('if-match', `"${rowVersion}"`)
      .send({ ...body, prescribedQuantity: 0 })).status).toBe(400);
    expect(repository.updateItem).not.toHaveBeenCalled(); expect(repository.removeItem).not.toHaveBeenCalled();

    const updated = await request(app).patch(url).set(authorization).set('if-match', `"${rowVersion}"`).send(body);
    const removed = await request(app).delete(url).set(authorization).set('if-match', `"${rowVersion}"`);
    expect([updated.status, removed.status]).toEqual([200, 200]);
    expect(repository.updateItem).toHaveBeenCalledWith(principal, prescriptionId, itemId, body, rowVersion, expect.any(String));
    expect(repository.removeItem).toHaveBeenCalledWith(principal, prescriptionId, itemId, rowVersion, expect.any(String));
  });
  it.each([[54140, 404, 'PRESCRIPTION_ITEM_NOT_FOUND'], [54141, 409, 'PRESCRIPTION_ITEM_CHANGED'],
    [53304, 409, 'PHARMACY_CONFLICT'], [53910, 409, 'PHARMACY_ALLERGY_CONFLICT'], [53303, 403, 'PHARMACY_FORBIDDEN'],
  ])('maps item edit rejection %i', async (number, status, code) => {
    await expect(new PharmacyService({} as PharmacyRepository).run(async () => { throw { number }; }))
      .rejects.toMatchObject({ status, code });
  });
  it('requires and forwards an idempotency key for stock-affecting commands', async () => {
    const { app, repository } = fixture(); const key = randomUUID();
    const body = { locationPublicId: locationId, batchPublicId: batchId, quantity: 2 };
    const missing = await request(app).post('/api/v1/pharmacy/receipts').set(authorization).send(body);
    const received = await request(app).post('/api/v1/pharmacy/receipts')
      .set(authorization).set('Idempotency-Key', key).send(body);
    const dispensed = await request(app).post(`/api/v1/dispensations/${randomUUID()}/items`)
      .set(authorization).set('Idempotency-Key', key)
      .send({ prescriptionItemPublicId: itemId, batchPublicId: batchId, quantity: 1 });
    expect(missing.status).toBe(400);
    expect(received.status).toBe(201);
    expect(dispensed.status).toBe(201);
    expect(vi.mocked(repository.receive).mock.calls[0]?.[5]).toBe(key);
    expect(vi.mocked(repository.dispense).mock.calls[0]?.[6]).toBe(key);
  });
  it('forwards stock quantities with three decimal places without changing their value', async () => {
    const { app, repository } = fixture();
    const quantity = 1.001;
    const received = await request(app).post('/api/v1/pharmacy/receipts')
      .set(authorization).set('Idempotency-Key', randomUUID())
      .send({ locationPublicId: locationId, batchPublicId: batchId, quantity });
    const dispensed = await request(app).post(`/api/v1/dispensations/${randomUUID()}/items`)
      .set(authorization).set('Idempotency-Key', randomUUID())
      .send({ prescriptionItemPublicId: itemId, batchPublicId: batchId, quantity });
    expect([received.status, dispensed.status]).toEqual([201, 201]);
    expect(vi.mocked(repository.receive).mock.calls[0]?.[3]).toBe(quantity);
    expect(vi.mocked(repository.dispense).mock.calls[0]?.[4]).toBe(quantity);
  });
  it('rejects a quantity that would need rounding before recording stock', async () => {
    const { app, repository } = fixture();
    const result = await request(app).post(`/api/v1/dispensations/${randomUUID()}/items`)
      .set(authorization).set('Idempotency-Key', randomUUID())
      .send({ prescriptionItemPublicId: itemId, batchPublicId: batchId, quantity: 1.0011 });
    expect(result.status).toBe(400);
    expect(result.body.error.details.fields).toContainEqual(expect.objectContaining({ path: 'quantity' }));
    expect(repository.dispense).not.toHaveBeenCalled();
  });
  it.each([
    [53329, 'PHARMACY_BATCH_UNAVAILABLE'], [53331, 'PHARMACY_BATCH_EXPIRED'],
    [53332, 'PHARMACY_STOCK_CHANGED'], [53333, 'PHARMACY_FEFO_REQUIRED'], [53334, 'PHARMACY_STOCK_CHANGED'],
  ])('returns a correctable stock rejection for SQL %i', async (number, code) => {
    const { app, repository } = fixture();
    vi.mocked(repository.dispense).mockRejectedValueOnce({ number, message: 'internal batch details' });
    const result = await request(app).post(`/api/v1/dispensations/${randomUUID()}/items`)
      .set(authorization).set('Idempotency-Key', randomUUID())
      .send({ prescriptionItemPublicId: itemId, batchPublicId: batchId, quantity: 1 });
    expect(result.status).toBe(422);
    expect(result.body.error.code).toBe(code);
    expect(JSON.stringify(result.body)).not.toContain('internal batch details');
  });
  it.each([53321, 53330])('reports prescription expiry separately for SQL %i', async (number) => {
    const service = new PharmacyService(fixture().repository);
    await expect(service.run(async () => { throw { number }; })).rejects.toMatchObject({ status: 409, code: 'PHARMACY_PRESCRIPTION_EXPIRED' });
  });
  it.each([[53356, 'PHARMACY_ENCOUNTER_CANCELLED'], [53432, 'PHARMACY_INSURANCE_EXCEEDS_TOTAL']])(
    'explains the business conflict for SQL %i', async (number, code) => {
      const service = new PharmacyService(fixture().repository);
      await expect(service.run(async () => { throw { number }; })).rejects.toMatchObject({ status: 409, code });
    });
  it('maps post-invoice dispensing to a safe conflict', async () => {
    const { app, repository } = fixture();
    vi.mocked(repository.openDispensation).mockRejectedValueOnce({ number: 53354, message: 'invoice details' });
    const result = await request(app).post(`/api/v1/prescriptions/${prescriptionId}/dispensations`)
      .set(authorization).send({ locationPublicId: locationId });
    expect(result.status).toBe(409);
    expect(result.body.error.code).toBe('PHARMACY_CONFLICT');
    expect(JSON.stringify(result.body)).not.toContain('invoice details');
  });
  it('returns a specific safe conflict when dispensing needs an allergy acknowledgement', async () => {
    const { app, repository } = fixture();
    vi.mocked(repository.dispense).mockRejectedValueOnce({ number: 53923, message: 'amoxicillin' });
    const result = await request(app).post(`/api/v1/dispensations/${randomUUID()}/items`)
      .set(authorization).set('Idempotency-Key', randomUUID())
      .send({ prescriptionItemPublicId: itemId, batchPublicId: batchId, quantity: 1 });
    expect(result.status).toBe(409);
    expect(result.body.error.code).toBe('PHARMACY_ALLERGY_CONFLICT');
    expect(result.body.error.message).toContain('Dược sĩ');
    expect(JSON.stringify(result.body)).not.toContain('amoxicillin');
  });
  it('returns a specific safe conflict when prescribing needs an allergy override', async () => {
    const { app, repository } = fixture();
    vi.mocked(repository.addItem).mockRejectedValueOnce({ number: 53910, message: 'amoxicillin' });
    const result = await request(app).post(`/api/v1/prescriptions/${prescriptionId}/items`).set(authorization)
      .send({ medicinePublicId: randomUUID(), prescribedQuantity: 1, dose: '1 viên',
        frequency: 'Ngày một lần', usageInstruction: 'Uống sau ăn' });
    expect(result.status).toBe(409);
    expect(result.body.error.code).toBe('PHARMACY_ALLERGY_CONFLICT');
    expect(result.body.error.message).toContain('Bác sĩ');
    expect(JSON.stringify(result.body)).not.toContain('amoxicillin');
  });
  it('requires a quality inspection acknowledgement before returning medicine to sellable stock', async () => {
    const { app, repository } = fixture();
    const endpoint = `/api/v1/pharmacy/dispensation-items/${randomUUID()}/reverse`;
    const rejected = await request(app).post(endpoint).set(authorization)
      .send({ returnLocationPublicId: locationId, disposition: 'SELLABLE', reason: 'Bao bì còn nguyên vẹn' });
    const accepted = await request(app).post(endpoint).set(authorization)
      .send({ returnLocationPublicId: locationId, disposition: 'SELLABLE', reason: 'Bao bì còn nguyên vẹn',
        sellableInspectionConfirmed: true });
    const quarantined = await request(app).post(endpoint).set(authorization)
      .send({ returnLocationPublicId: locationId, disposition: 'QUARANTINE', reason: 'Cần kiểm tra thêm' });
    expect(rejected.status).toBe(400);
    expect(accepted.status).toBe(200);
    expect(quarantined.status).toBe(200);
    expect(vi.mocked(repository.reverse).mock.calls[0]?.[5]).toBe(true);
    expect(vi.mocked(repository.reverse).mock.calls[1]?.[5]).toBe(false);
  });
});
