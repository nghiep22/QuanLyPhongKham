import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { createApp } from '../src/app.js';
import { ClinicalService } from '../src/modules/clinical/clinical.service.js';
import type {
  AmendmentInput, ClinicalEncounterDetail, ClinicalNotesInput, ClinicalRepository,
  DiagnosisInput, EncounterStatus, FinalizeResultInput, OrderServiceInput, PatientClinicalRecord,
  VitalSignsInput,
} from '../src/modules/clinical/clinical.types.js';
import type { ClinicPrincipal, PrincipalAuthenticator } from '../src/modules/identity/index.js';

const branchId = randomUUID(); const encounterId = randomUUID(); const serviceId = randomUUID();
const principal: ClinicPrincipal = { userId: 42, publicId: randomUUID(), tokenVersion: 1,
  roles: [{ code: 'DOCTOR', branchId: 1 }] };
const patientPrincipal: ClinicPrincipal = { userId: 84, publicId: randomUUID(), tokenVersion: 1,
  roles: [{ code: 'PATIENT', branchId: null }] };
class Auth implements PrincipalAuthenticator {
  authenticate(token: string) {
    if (token === 'doctor') return Promise.resolve(principal);
    if (token === 'patient') return Promise.resolve(patientPrincipal);
    return Promise.reject(new Error('bad token'));
  }
}

function encounter(): ClinicalEncounterDetail {
  return { publicId: encounterId, code: 'LK-1', source: 'WALK_IN', status: 'WAITING',
    rowVersion: 'AAAAAAAAAAE=',
    arrivedAtUtc: '2026-09-13T02:00:00.000Z', startedAtUtc: null, completedAtUtc: null, signedAtUtc: null,
    patientRelease: null, signature: null, chiefComplaint: 'Đau đầu',
    patient: { publicId: randomUUID(), code: 'BN-1', fullName: 'Nguyễn An', dateOfBirth: '1990-01-01', gender: 'OTHER' },
    doctor: { publicId: randomUUID(), fullName: 'Bác sĩ Bình' },
    room: { publicId: randomUUID(), name: 'Phòng 1' }, queue: { displayNumber: 'A0001', status: 'CALLED' },
    historyOfPresentIllness: null, physicalExamination: null, clinicalAssessment: null,
    treatmentPlan: null, followUpInstructions: null, followUpDate: null,
    vitalSigns: [], diagnoses: [], services: [{ publicId: serviceId, catalogPublicId: randomUUID(),
      code: 'CONSULT', name: 'Khám', type: 'CONSULTATION', quantity: '1.000', unitPrice: '200000.00',
      status: 'ORDERED', notes: null, resultSchema: null, result: null }], amendments: [], availableServices: [],
  };
}

class MemoryClinical implements ClinicalRepository {
  careWorkspace() {
    if (this.denied) return Promise.reject({ number: 53224 });
    return Promise.resolve({ role: 'NURSE' as const, branchPublicId: branchId, branchName: 'Chi nhánh chính', patients: [], services: [] });
  }
  item = encounter();
  denied = false; linked = true;
  startError: number | null = null;
  finalizeError: number | null = null;
  completeError: number | null = null;
  lastQueueBypassReason: string | null = null;
  branches() { return Promise.resolve([{ publicId: branchId, code: 'MAIN', name: 'Chi nhánh chính',
    timezoneName: 'SE Asia Standard Time', medicalLicenseNo: 'GPHĐ-001', phone: '02812345678',
    email: 'main@clinic.test', addressLine: '1 Nguyễn Huệ', ward: 'Bến Nghé', district: 'Quận 1',
    province: 'TP.HCM' }]); }
  listTruncated = false;
  lastListQuery: string | undefined;
  list(_actor: ClinicPrincipal, _branchId: string, statuses: EncounterStatus[], query: string | undefined) {
    this.lastListQuery = query;
    if (this.denied) return Promise.reject({ number: 51002 });
    return Promise.resolve({ items: statuses.includes(this.item.status) ? [this.item] : [], limit: 100,
      truncated: this.listTruncated });
  }
  nextQueueTicket() {
    if (this.denied) return Promise.reject({ number: 51002 });
    return Promise.resolve(this.item.status === 'WAITING' && this.item.queue?.status === 'WAITING'
      ? { encounterPublicId: this.item.publicId, displayNumber: this.item.queue.displayNumber,
        patientName: this.item.patient.fullName, patientCode: this.item.patient.code,
        roomName: this.item.room?.name ?? null } : null);
  }
  get() { return Promise.resolve(this.item); }
  queueAction(_actor: ClinicPrincipal, _id: string, action: 'SKIP' | 'RECALL') {
    if (this.denied) return Promise.reject({ number: 53261 });
    if (this.item.status !== 'WAITING' || this.item.queue?.status !== (action === 'SKIP' ? 'CALLED' : 'SKIPPED')) {
      return Promise.reject({ number: 53762 });
    }
    const status = action === 'SKIP' ? 'SKIPPED' as const : 'CALLED' as const;
    this.item.queue.status = status;
    return Promise.resolve({ queueTicketPublicId: randomUUID(), encounterPublicId: this.item.publicId,
      displayNumber: this.item.queue.displayNumber, status });
  }
  start(_actor: ClinicPrincipal, _id: string, _roomPublicId: string | null, queueBypassReason: string | null) {
    if (this.startError != null) return Promise.reject({ number: this.startError });
    if (this.item.status !== 'WAITING') return Promise.reject({ number: 53220 });
    this.lastQueueBypassReason = queueBypassReason;
    this.item.status = 'IN_PROGRESS'; this.item.queue = { displayNumber: 'A0001', status: 'SERVING' };
    return Promise.resolve();
  }
  updateNotes(_actor: ClinicPrincipal, _id: string, input: ClinicalNotesInput, expectedRowVersion: string) {
    if (this.item.status !== 'IN_PROGRESS') return Promise.reject({ number: 53223 });
    if (this.item.rowVersion !== expectedRowVersion) return Promise.reject({ number: 53930 });
    Object.assign(this.item, input); this.item.rowVersion = 'AAAAAAAAAAI='; return Promise.resolve();
  }
  addVitalSigns(_actor: ClinicPrincipal, _id: string, input: VitalSignsInput) {
    if (this.item.status === 'SIGNED') return Promise.reject({ number: 53225 });
    const publicId = randomUUID(); this.item.vitalSigns.push({ ...input, publicId,
      measuredAtUtc: '2026-09-13T02:10:00.000Z', bmi: null, measuredBy: 'Bác sĩ Bình' });
    return Promise.resolve({ publicId });
  }
  addDiagnosis(_actor: ClinicPrincipal, _id: string, input: DiagnosisInput) {
    const publicId = randomUUID(); this.item.diagnoses.push({ ...input, publicId,
      createdAtUtc: '2026-09-13T02:20:00.000Z', recordedBy: 'Bác sĩ Bình' });
    return Promise.resolve({ publicId });
  }
  updateDiagnosis(_actor: ClinicPrincipal, _encounterId: string, diagnosisId: string,
    input: DiagnosisInput & { reason: string }, version: string) {
    if (this.denied) return Promise.reject({ number: 53226 });
    if (this.item.status !== 'IN_PROGRESS') return Promise.reject({ number: 53227 });
    if (this.item.rowVersion !== version) return Promise.reject({ number: 53930 });
    const diagnosis = this.item.diagnoses.find((entry) => entry.publicId === diagnosisId);
    if (!diagnosis) return Promise.reject({ number: 53803 });
    if (input.isPrimary) this.item.diagnoses.forEach((entry) => { entry.isPrimary = false; });
    Object.assign(diagnosis, input); this.item.rowVersion = 'AAAAAAAAAAM=';
    return Promise.resolve();
  }
  cancelServiceOrder(_actor: ClinicPrincipal, _encounterId: string, _serviceId: string, _reason: string, version: string) {
    if (this.item.rowVersion !== version) return Promise.reject({ number: 53930 });
    this.item.rowVersion = 'AAAAAAAAAAM='; return Promise.resolve();
  }
  orderService(_actor: ClinicPrincipal, _id: string, _input: OrderServiceInput) {
    return Promise.resolve({ publicId: randomUUID() });
  }
  correctResult() { return Promise.resolve({ publicId: randomUUID() }); }
  finalizeResult(_actor: ClinicPrincipal, _id: string, _input: FinalizeResultInput) {
    if (this.finalizeError != null) return Promise.reject({ number: this.finalizeError });
    return Promise.resolve({ publicId: randomUUID() });
  }
  complete() {
    if (this.completeError != null) return Promise.reject({ number: this.completeError });
    if (!this.item.diagnoses.some((diagnosis) => diagnosis.isPrimary)) return Promise.reject({ number: 53238 });
    this.item.status = 'COMPLETED'; return Promise.resolve();
  }
  sign() {
    if (this.item.status !== 'COMPLETED') return Promise.reject({ number: 53244 });
    this.item.status = 'SIGNED'; this.item.signature = { schemaVersion: 'CLINIC_RECORD_V3',
      sha256: 'A'.repeat(64), signedAtUtc: '2026-09-13T03:00:00.000Z', isVerified: true };
    return Promise.resolve({ publicId: encounterId, sha256: 'A'.repeat(64) });
  }
  releaseToPatient() {
    if (this.item.status !== 'SIGNED') return Promise.reject({ number: 53263 });
    this.item.patientRelease = { releasedAtUtc: '2026-09-13T03:05:00.000Z', releasedBy: 'Bác sĩ Bình' };
    return Promise.resolve();
  }
  amend(_actor: ClinicPrincipal, _id: string, input: AmendmentInput) {
    if (this.item.status !== 'SIGNED') return Promise.reject({ number: 53250 });
    const publicId = randomUUID(); this.item.amendments.push({ ...input, publicId, number: 1,
      hash: 'B'.repeat(64), amendedAtUtc: '2026-09-13T04:00:00.000Z', amendedBy: 'Bác sĩ Bình' });
    return Promise.resolve({ publicId, sha256: 'B'.repeat(64) });
  }
  patientHistory() {
    if (!this.linked) return Promise.reject({ number: 51002 });
    if (!this.item.patientRelease) return Promise.resolve([]);
    return Promise.resolve([{ publicId: this.item.publicId, code: this.item.code, arrivedAtUtc: this.item.arrivedAtUtc,
      completedAtUtc: this.item.completedAtUtc!, signedAtUtc: this.item.signature!.signedAtUtc,
      releasedAtUtc: this.item.patientRelease.releasedAtUtc, chiefComplaint: this.item.chiefComplaint,
      patient: this.item.patient, branch: { publicId: branchId, name: 'Chi nhánh chính', timezoneName: 'SE Asia Standard Time' },
      doctor: this.item.doctor, primaryDiagnosis: this.item.diagnoses[0]
        ? { code: this.item.diagnoses[0].code, name: this.item.diagnoses[0].name } : null }]);
  }
  patientRecord() {
    if (!this.linked || !this.item.patientRelease) return Promise.reject({ number: 53806 });
    const record: PatientClinicalRecord = { publicId: this.item.publicId, code: this.item.code,
      arrivedAtUtc: this.item.arrivedAtUtc,
      completedAtUtc: this.item.completedAtUtc!, signedAtUtc: this.item.signature!.signedAtUtc,
      releasedAtUtc: this.item.patientRelease.releasedAtUtc,
      chiefComplaint: this.item.chiefComplaint, patient: this.item.patient,
      branch: { publicId: branchId, name: 'Chi nhánh chính', timezoneName: 'SE Asia Standard Time' },
      doctor: this.item.doctor,
      signature: this.item.signature!, primaryDiagnosis: this.item.diagnoses[0]
        ? { code: this.item.diagnoses[0].code, name: this.item.diagnoses[0].name } : null,
      historyOfPresentIllness: this.item.historyOfPresentIllness,
      physicalExamination: this.item.physicalExamination, clinicalAssessment: this.item.clinicalAssessment,
      treatmentPlan: this.item.treatmentPlan, followUpInstructions: this.item.followUpInstructions,
      followUpDate: this.item.followUpDate,
      services: [], amendments: [], vitalSigns: [], diagnoses: [], prescriptions: [],
    };
    return Promise.resolve(record);
  }
}

const auth = { authorization: 'Bearer doctor' };
function app(repository: MemoryClinical) {
  return createApp({ databaseProbe: async () => ({ database: 'test' }), principalAuthenticator: new Auth(),
    clinicalService: new ClinicalService(repository) });
}

describe('clinical core API', () => {
  let repository: MemoryClinical;
  beforeEach(() => { repository = new MemoryClinical(); });
  it('authenticates the care workspace and preserves denial from staff assignment checks', async () => {
    expect((await request(app(repository)).get('/api/v1/clinical/care-workspace')).status).toBe(401);
    const result = await request(app(repository)).get('/api/v1/clinical/care-workspace').set('authorization', 'Bearer doctor');
    expect(result.status).toBe(200);
    expect(result.body.data.role).toBe('NURSE');
    expect(result.body.data).not.toHaveProperty('clinicalAssessment');
    repository.denied = true;
    expect((await request(app(repository)).get('/api/v1/clinical/care-workspace').set('authorization', 'Bearer doctor')).status).toBe(403);
  });

  it('requires a token and lists only the actor-scoped branch and encounters', async () => {
    const server = app(repository);
    expect((await request(server).get('/api/v1/clinical/branches')).status).toBe(401);
    const branches = await request(server).get('/api/v1/clinical/branches').set(auth);
    const list = await request(server).get('/api/v1/encounters').set(auth).query({ branchPublicId: branchId });
    expect(branches.body.data[0].publicId).toBe(branchId);
    expect(branches.body.data[0]).toMatchObject({ medicalLicenseNo: 'GPHĐ-001', addressLine: '1 Nguyễn Huệ' });
    expect(list.body.data[0].publicId).toBe(encounterId);
    expect(list.body.data[0]).not.toHaveProperty('encounterId');
    expect(list.body.meta).toEqual({ limit: 100, truncated: false });
  });

  it('passes the search text through and reports a truncated list', async () => {
    repository.listTruncated = true;
    const list = await request(app(repository)).get('/api/v1/encounters').set(auth)
      .query({ branchPublicId: branchId, query: '  LK-0001 ' });
    expect(repository.lastListQuery).toBe('LK-0001');
    expect(list.body.meta).toEqual({ limit: 100, truncated: true });
    expect((await request(app(repository)).get('/api/v1/encounters').set(auth)
      .query({ branchPublicId: branchId, query: 'x'.repeat(101) })).status).toBe(400);
  });

  it('rejects invalid status filters and branch-scoped permission denial', async () => {
    const invalid = await request(app(repository)).get('/api/v1/encounters').set(auth)
      .query({ branchPublicId: branchId, status: 'NOT_REAL' });
    repository.denied = true;
    const denied = await request(app(repository)).get('/api/v1/encounters').set(auth)
      .query({ branchPublicId: branchId });
    expect(invalid.status).toBe(400); expect(denied.status).toBe(403);
  });

  it('previews the next callable patient and hides tickets already called', async () => {
    const endpoint = '/api/v1/clinical/queues/next'; const server = app(repository);
    repository.item.queue = { displayNumber: 'A0001', status: 'WAITING' };
    const next = await request(server).get(endpoint).set(auth).query({ branchPublicId: branchId });
    repository.item.queue.status = 'CALLED';
    const none = await request(server).get(endpoint).set(auth).query({ branchPublicId: branchId });
    repository.denied = true;
    const denied = await request(server).get(endpoint).set(auth).query({ branchPublicId: branchId });
    expect(next.body.data).toMatchObject({ encounterPublicId: encounterId, displayNumber: 'A0001' });
    expect(none.body.data).toBeNull();
    expect(denied.status).toBe(403);
  });

  it('starts, records notes and signs only after a primary diagnosis and completion', async () => {
    const server = app(repository); const base = `/api/v1/encounters/${encounterId}`;
    const started = await request(server).post(`${base}/start`).set(auth).send({ paymentReceiptChecked: true });
    expect(started.body.data.status).toBe('IN_PROGRESS');
    const notes = await request(server).patch(`${base}/clinical-notes`).set(auth).set('If-Match', '"AAAAAAAAAAE="')
      .send({ historyOfPresentIllness: 'Đau đầu hai ngày', treatmentPlan: 'Theo dõi' });
    expect(notes.body.data.historyOfPresentIllness).toBe('Đau đầu hai ngày');
    const blocked = await request(server).post(`${base}/complete`).set(auth);
    expect(blocked.status).toBe(409);
    await request(server).post(`${base}/diagnoses`).set(auth)
      .send({ code: 'R51', name: 'Đau đầu', isPrimary: true });
    const completed = await request(server).post(`${base}/complete`).set(auth);
    const signed = await request(server).post(`${base}/sign`).set(auth);
    expect(completed.body.data.status).toBe('COMPLETED');
    expect(signed.body.data.sha256).toHaveLength(64);
  });

  it('requires a reason and If-Match before correcting a diagnosis', async () => {
    const update = vi.spyOn(repository, 'updateDiagnosis');
    const endpoint = `/api/v1/encounters/${encounterId}/diagnoses/${randomUUID()}`;
    const body = { code: 'R51', name: 'Headache', reason: 'Updated after examination' };
    const server = app(repository);
    expect((await request(server).patch(endpoint).set(auth).send(body)).status).toBe(428);
    expect((await request(server).patch(endpoint).set(auth).set('If-Match', '"AAAAAAAAAAE="')
      .send({ ...body, reason: 'short' })).status).toBe(400);
    expect(update).not.toHaveBeenCalled();
  });

  it('forwards correction context, promotes a new primary and rejects stale retry', async () => {
    repository.item.status = 'IN_PROGRESS';
    await repository.addDiagnosis(principal, encounterId, { code: 'R51', name: 'Headache', type: 'PROVISIONAL', isPrimary: true });
    const added = await repository.addDiagnosis(principal, encounterId, { code: 'J06', name: 'Infection', type: 'FINAL', isPrimary: false });
    const update = vi.spyOn(repository, 'updateDiagnosis');
    const endpoint = `/api/v1/encounters/${encounterId}/diagnoses/${added.publicId}`;
    const body = { code: 'J06.9', name: 'Acute infection', isPrimary: true, reason: '  Updated after lab result  ' };
    const server = app(repository);
    const first = await request(server).patch(endpoint).set(auth).set('If-Match', '"AAAAAAAAAAE="').send(body);
    expect(first.status).toBe(200);
    expect(first.body.data.diagnoses.filter((entry: DiagnosisInput) => entry.isPrimary)).toHaveLength(1);
    expect(update).toHaveBeenCalledWith(principal, encounterId, added.publicId,
      expect.objectContaining({ reason: 'Updated after lab result', type: 'FINAL' }), 'AAAAAAAAAAE=', expect.any(String));
    const stale = await request(server).patch(endpoint).set(auth).set('If-Match', '"AAAAAAAAAAE="').send(body);
    expect(stale.status).toBe(409); expect(stale.body.error.code).toBe('CLINICAL_VERSION_CONFLICT');
  });

  it.each([[53226, 403], [53227, 409], [53803, 404]])('maps diagnosis correction SQL rejection %i', async (number, status) => {
    vi.spyOn(repository, 'updateDiagnosis').mockRejectedValueOnce({ number });
    const response = await request(app(repository)).patch(`/api/v1/encounters/${encounterId}/diagnoses/${randomUUID()}`)
      .set(auth).set('If-Match', '"AAAAAAAAAAE="').send({ code: 'R51', name: 'Headache', reason: 'Correction with explanation' });
    expect(response.status).toBe(status);
  });

  it('validates and forwards a result correction', async () => {
    const correct = vi.spyOn(repository, 'correctResult'); const serviceId = randomUUID();
    const url = `/api/v1/clinical/services/${serviceId}/results/correct`; const server = app(repository);
    const body = { expectedResultId: randomUUID(), reason: 'Nhập nhầm mẫu bệnh phẩm', summary: 'Kết quả đúng' };
    for (const invalid of [{ ...body, reason: 'ngắn' }, { ...body, summary: ' ' }, { reason: body.reason, summary: body.summary }])
      expect((await request(server).post(url).set(auth).send(invalid)).status).toBe(400);
    expect(correct).not.toHaveBeenCalled();
    expect((await request(server).post(url).set(auth).send(body)).status).toBe(201);
    expect(correct).toHaveBeenCalledWith(principal, serviceId, expect.objectContaining(body), expect.any(String));
  });

  it.each([[53285, 409, 'SERVICE_RESULT_LOCKED'], [53286, 409, 'SERVICE_RESULT_CHANGED'], [53287, 403, 'SERVICE_RESULT_NOT_OWNED'],
    [53259, 403, 'CLINICAL_FORBIDDEN'], [53267, 400, 'CLINICAL_RESULT_SCHEMA_MISMATCH']])(
    'maps result correction SQL rejection %i', async (number, status, code) => {
      vi.spyOn(repository, 'correctResult').mockRejectedValueOnce({ number });
      const response = await request(app(repository)).post(`/api/v1/clinical/services/${randomUUID()}/results/correct`).set(auth)
        .send({ expectedResultId: randomUUID(), reason: 'Nhập nhầm mẫu bệnh phẩm', conclusion: 'Bình thường' });
      expect(response.status).toBe(status); expect(response.body.error.code).toBe(code);
    });

  it('requires a reason and If-Match before cancelling one service order', async () => {
    const cancel = vi.spyOn(repository, 'cancelServiceOrder'); const serviceId = randomUUID();
    const endpoint = `/api/v1/encounters/${encounterId}/services/${serviceId}/cancel`; const server = app(repository);
    const reason = 'Bệnh nhân từ chối xét nghiệm';
    expect((await request(server).post(endpoint).set(auth).send({ reason })).status).toBe(428);
    expect((await request(server).post(endpoint).set(auth).set('If-Match', '"AAAAAAAAAAE="').send({ reason: '  ngắn     ' })).status).toBe(400);
    expect(cancel).not.toHaveBeenCalled();
    const cancelled = await request(server).post(endpoint).set(auth).set('If-Match', '"AAAAAAAAAAE="').send({ reason: ` ${reason} ` });
    expect(cancelled.status).toBe(200); expect(cancelled.body.data.rowVersion).toBe('AAAAAAAAAAM=');
    expect(cancel).toHaveBeenCalledWith(principal, encounterId, serviceId, reason, 'AAAAAAAAAAE=', expect.any(String));
  });

  it.each([[53226, 403, 'CLINICAL_FORBIDDEN'], [53803, 404, null], [53227, 409, null], [53930, 409, 'CLINICAL_VERSION_CONFLICT'],
    [53282, 409, 'ENCOUNTER_BILLING_BUSY'], [53283, 409, 'SERVICE_ORDER_NOT_CANCELLABLE'], [53284, 409, 'SERVICE_PAID_AT_REGISTRATION']])(
    'maps service cancellation SQL rejection %i', async (number, status, code) => {
      vi.spyOn(repository, 'cancelServiceOrder').mockRejectedValueOnce({ number });
      const response = await request(app(repository)).post(`/api/v1/encounters/${encounterId}/services/${randomUUID()}/cancel`)
        .set(auth).set('If-Match', '"AAAAAAAAAAE="').send({ reason: 'Chỉ định nhầm dịch vụ' });
      expect(response.status).toBe(status); if (code) expect(response.body.error.code).toBe(code);
    });

  it('requires If-Match and rejects a stale clinical note edit from a second session', async () => {
    const server = app(repository); const endpoint = `/api/v1/encounters/${encounterId}/clinical-notes`;
    await request(server).post(`/api/v1/encounters/${encounterId}/start`).set(auth).send({ paymentReceiptChecked: true });
    const missing = await request(server).patch(endpoint).set(auth).send({ treatmentPlan: 'Kế hoạch A' });
    const first = await request(server).patch(endpoint).set(auth).set('If-Match', '"AAAAAAAAAAE="')
      .send({ treatmentPlan: 'Kế hoạch A' });
    const stale = await request(server).patch(endpoint).set(auth).set('If-Match', '"AAAAAAAAAAE="')
      .send({ treatmentPlan: 'Kế hoạch B' });
    expect(missing.status).toBe(428);
    expect(first.status).toBe(200);
    expect(stale.status).toBe(409);
    expect(stale.body.error.code).toBe('CLINICAL_VERSION_CONFLICT');
    expect(repository.item.treatmentPlan).toBe('Kế hoạch A');
  });

  it('validates and forwards the explicit queue-call bypass reason', async () => {
    const server = app(repository); const endpoint = `/api/v1/encounters/${encounterId}/start`;
    const invalid = await request(server).post(endpoint).set(auth).send({ queueBypassReason: 'ngắn', paymentReceiptChecked: true });
    const valid = await request(server).post(endpoint).set(auth)
      .send({ queueBypassReason: '  Cần xử lý ngay tại phòng khám  ', paymentReceiptChecked: true });
    expect(invalid.status).toBe(400);
    expect(valid.status).toBe(200);
    expect(repository.lastQueueBypassReason).toBe('Cần xử lý ngay tại phòng khám');
  });

  it('lets a doctor skip and recall only a valid called ticket with a reason', async () => {
    const server = app(repository); const endpoint = `/api/v1/encounters/${encounterId}/queue-action`;
    const invalid = await request(server).post(endpoint).set(auth).send({ action: 'SKIP', reason: 'ngắn' });
    const skipped = await request(server).post(endpoint).set(auth)
      .send({ action: 'SKIP', reason: 'Bệnh nhân chưa vào phòng khám' });
    const duplicate = await request(server).post(endpoint).set(auth)
      .send({ action: 'SKIP', reason: 'Bệnh nhân chưa vào phòng khám' });
    const recalled = await request(server).post(endpoint).set(auth)
      .send({ action: 'RECALL', reason: 'Bệnh nhân đã quay lại phòng khám' });
    repository.denied = true;
    const denied = await request(server).post(endpoint).set(auth)
      .send({ action: 'SKIP', reason: 'Bệnh nhân chưa vào phòng khám' });
    expect(invalid.status).toBe(400);
    expect(skipped.body.data.status).toBe('SKIPPED');
    expect(duplicate.status).toBe(409);
    expect(duplicate.body.error.code).toBe('CLINICAL_QUEUE_STATE_CONFLICT');
    expect(recalled.body.data.status).toBe('CALLED');
    expect(denied.status).toBe(403);
  });

  it('returns a safe conflict when a higher-priority or earlier ticket is still waiting', async () => {
    repository.startError = 53266;
    const response = await request(app(repository)).post(`/api/v1/encounters/${encounterId}/start`).set(auth)
      .send({ queueBypassReason: 'Bắt đầu theo ngoại lệ có kiểm soát', paymentReceiptChecked: true });
    expect(response.status).toBe(409);
    expect(response.body.error.code).toBe('CLINICAL_QUEUE_ORDER_CONFLICT');
  });

  it('validates vital signs and FINAL result content before writing', async () => {
    const server = app(repository); const base = `/api/v1/encounters/${encounterId}`;
    const invalidVitals = await request(server).post(`${base}/vital-signs`).set(auth)
      .send({ systolicBpMmhg: 80, diastolicBpMmhg: 100 });
    const emptyResult = await request(server).post(`/api/v1/clinical/services/${serviceId}/results/finalize`).set(auth)
      .send({ summary: ' ', result: { values: [null, ' '] } });
    const valid = await request(server).post(`${base}/vital-signs`).set(auth).send({ pulseBpm: 82 });
    expect(invalidVitals.status).toBe(400); expect(emptyResult.status).toBe(400);
    expect(valid.status).toBe(201); expect(repository.item.vitalSigns[0]?.pulseBpm).toBe(82);
  });

  it('maps authoritative SQL result-schema rejection to a stable validation error', async () => {
    repository.finalizeError = 53267;
    const response = await request(app(repository)).post(`/api/v1/clinical/services/${serviceId}/results/finalize`)
      .set(auth).send({ result: { value: 'not-a-number' } });
    expect(response.status).toBe(400);
    expect(response.body.error.code).toBe('CLINICAL_RESULT_SCHEMA_MISMATCH');
  });

  it.each([
    [53238, 'CLINICAL_PRIMARY_DIAGNOSIS_REQUIRED'],
    [53239, 'CLINICAL_SERVICES_INCOMPLETE'],
    [53240, 'CLINICAL_DRAFT_PRESCRIPTION'],
  ])('explains why completion is blocked for SQL error %s', async (number, code) => {
    repository.completeError = number;
    const response = await request(app(repository)).post(`/api/v1/encounters/${encounterId}/complete`).set(auth);
    expect(response.status).toBe(409);
    expect(response.body.error.code).toBe(code);
  });

  it('rejects updates after signing and allows an append-only amendment', async () => {
    const server = app(repository); const base = `/api/v1/encounters/${encounterId}`;
    repository.item.status = 'SIGNED';
    const changed = await request(server).patch(`${base}/clinical-notes`).set(auth)
      .set('If-Match', `"${repository.item.rowVersion}"`).send({ treatmentPlan: 'overwrite' });
    const amendment = await request(server).post(`${base}/amendments`).set(auth)
      .send({ reason: 'Bổ sung sau ký', content: 'Đã tư vấn thêm.' });
    expect(changed.status).toBe(409); expect(amendment.status).toBe(201);
    expect(repository.item.amendments).toHaveLength(1);
  });

  it('keeps signed records private until the attending doctor releases them', async () => {
    const server = app(repository); repository.item.status = 'SIGNED';
    repository.item.completedAtUtc = '2026-09-13T02:50:00.000Z';
    repository.item.signature = { schemaVersion: 'CLINIC_RECORD_V3', sha256: 'A'.repeat(64),
      signedAtUtc: '2026-09-13T03:00:00.000Z', isVerified: true };
    const before = await request(server).get('/api/v1/patient/clinical-records').set({ authorization: 'Bearer patient' })
      .query({ patientPublicId: repository.item.patient.publicId });
    const released = await request(server).post(`/api/v1/encounters/${encounterId}/release-to-patient`).set(auth);
    const after = await request(server).get('/api/v1/patient/clinical-records').set({ authorization: 'Bearer patient' })
      .query({ patientPublicId: repository.item.patient.publicId });
    const detail = await request(server).get(`/api/v1/patient/clinical-records/${encounterId}`)
      .set({ authorization: 'Bearer patient' }).query({ patientPublicId: repository.item.patient.publicId });
    expect(before.body.data).toEqual([]); expect(released.body.data.patientRelease.releasedBy).toBe('Bác sĩ Bình');
    expect(released.body.data.signature.isVerified).toBe(true);
    expect(after.body.data[0].publicId).toBe(encounterId);
    expect(detail.body.data.signature.sha256).toBe('A'.repeat(64));
    expect(detail.body.data.signature.isVerified).toBe(true);
  });

  it('denies history after the patient link is revoked', async () => {
    repository.linked = false;
    const response = await request(app(repository)).get('/api/v1/patient/clinical-records')
      .set({ authorization: 'Bearer patient' }).query({ patientPublicId: repository.item.patient.publicId });
    expect(response.status).toBe(403); expect(response.body.error.code).toBe('CLINICAL_FORBIDDEN');
  });
});
