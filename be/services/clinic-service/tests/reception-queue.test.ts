import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { beforeEach, describe, expect, it } from 'vitest';
import { createApp } from '../src/app.js';
import type { ClinicPrincipal, PrincipalAuthenticator } from '../src/modules/identity/index.js';
import { ReceptionService } from '../src/modules/reception-queue/reception.service.js';
import type {
  PublicQueueBoard, QueueCommandResult, QueueSessionResult, ReceptionRepository, ReceptionWorkspace, WalkInInput,
} from '../src/modules/reception-queue/reception.types.js';

const branchId = randomUUID(); const appointmentId = randomUUID(); const patientId = randomUUID();
const doctorId = randomUUID(); const roomId = randomUUID(); const serviceId = randomUUID();
const principal: ClinicPrincipal = { userId: 42, publicId: randomUUID(), tokenVersion: 1,
  roles: [{ code: 'RECEPTIONIST', branchId: 1 }] };
class Auth implements PrincipalAuthenticator {
  authenticate(token: string) { return token === 'reception' ? Promise.resolve(principal) : Promise.reject(new Error('bad token')); }
}

const result = (number: string): QueueCommandResult => ({ queueTicketPublicId: randomUUID(),
  encounterPublicId: randomUUID(), displayNumber: number });
const workspace: ReceptionWorkspace = {
  branch: { publicId: branchId, code: 'MAIN', name: 'Chi nhánh chính', timezoneName: 'SE Asia Standard Time',
    medicalLicenseNo: 'GPHĐ-001', phone: '02812345678', email: 'main@clinic.test', addressLine: '1 Nguyễn Huệ',
    ward: 'Bến Nghé', district: 'Quận 1', province: 'TP.HCM',
    businessDate: '2026-09-13', queueSessionStatus: 'OPEN', queueLastNumber: 3,
    openTicketCount: 1, activeAppointmentCount: 1,
    checkInEarlyMinutes: 120, checkInLateMinutes: 180,
    walkInMaxWaitMinutes: 45 },
  queue: [{ publicId: randomUUID(), encounterPublicId: randomUUID(), displayNumber: 'A0001',
    priorityLevel: 0, status: 'WAITING',
    issuedAtUtc: '2026-09-13T01:00:00.000Z', calledAtUtc: null, serviceStartedAtUtc: null,
    plannedStartUtc: '2026-09-13T02:00:00.000Z', plannedStartTimeLocal: '09:00',
    eligibleToCall: false, estimatedWaitMinutes: 60,
    encounterCode: 'LK-1', encounterSource: 'APPOINTMENT', bookingChannel: 'ONLINE',
    patient: { publicId: patientId, code: 'BN-1', fullName: 'Nguyễn An', dateOfBirth: '1990-01-02',
      gender: 'FEMALE', phone: '0900000000' },
    doctor: { publicId: doctorId, fullName: 'BS Bình' }, room: { publicId: roomId, name: 'Phòng 1' },
    initialService: { code: 'CONSULT', name: 'Khám', quantity: '1.000', unitPrice: '200000.00',
      lineTotal: '200000.00', currencyCode: 'VND' } }],
  appointments: [{ publicId: appointmentId, code: 'LH-1',
    patient: { publicId: patientId, code: 'BN-1', fullName: 'Nguyễn An' },
    doctor: { publicId: doctorId, fullName: 'BS Bình' }, service: { publicId: serviceId, name: 'Khám' },
    room: { publicId: roomId, name: 'Phòng 1' }, scheduledStartUtc: '2026-09-13T02:00:00.000Z',
    scheduledEndUtc: '2026-09-13T02:30:00.000Z', startTimeLocal: '09:00', chiefComplaint: null }],
  doctors: [{ publicId: doctorId, fullName: 'BS Bình' }], rooms: [{ publicId: roomId, code: 'P01', name: 'Phòng 1' }],
  services: [{ publicId: serviceId, code: 'CONSULT', name: 'Khám', priceAmount: '200000.00', currencyCode: 'VND' }],
  doctorServices: [{ doctorPublicId: doctorId, servicePublicId: serviceId }],
  walkInSlots: [{ doctorPublicId: doctorId, roomPublicId: roomId, servicePublicId: serviceId,
    startsAtUtc: '2026-09-13T02:00:00.000Z', startTimeLocal: '09:00' }],
};

class MemoryReception implements ReceptionRepository {
  denied = false; publicQueueError?: number; checkInError?: number; walkInError?: number; cancelError?: number;
  calls = [result('A0002'), result('A0003')];
  ticketStatus: 'CALLED' | 'SKIPPED' = 'CALLED'; queueActionError?: number;
  cancelled: { encounterId: string; reason: string } | null = null;
  idempotency = new Map<string, { payload: string; result: QueueCommandResult }>();
  publicQueueBoard(): Promise<PublicQueueBoard> {
    if (this.publicQueueError) return Promise.reject({ number: this.publicQueueError });
    return Promise.resolve({ branch: { publicId: branchId, name: 'Chi nhánh chính', businessDate: '2026-09-13' },
      tickets: [{ displayNumber: 'A0001', status: 'CALLED', roomName: 'Phòng 1',
        calledAtUtc: '2026-09-13T02:00:00.000Z', stage: 'EXAM' },
      { displayNumber: 'A0002', status: 'WAITING', roomName: 'Phòng 2', calledAtUtc: null, stage: 'EXAM' }] });
  }
  sessionError?: number;
  sessionStatus: QueueSessionResult['status'] = 'OPEN';
  sessionChanges = 0;
  changeQueueSessionStatus(_actor: ClinicPrincipal, _branchId: string, action: 'CLOSE' | 'REOPEN') {
    if (this.sessionError) return Promise.reject({ number: this.sessionError });
    const next = action === 'CLOSE' ? 'CLOSED' : 'OPEN';
    if (next !== this.sessionStatus) this.sessionChanges++;
    this.sessionStatus = next;
    return Promise.resolve({ publicId: randomUUID(), businessDate: '2026-09-13',
      status: this.sessionStatus, lastNumber: 3 });
  }
  branches() { return Promise.resolve([{ publicId: branchId, code: 'MAIN', name: 'Chi nhánh chính',
    timezoneName: 'SE Asia Standard Time', medicalLicenseNo: 'GPHĐ-001', phone: '02812345678',
    email: 'main@clinic.test', addressLine: '1 Nguyễn Huệ', ward: 'Bến Nghé', district: 'Quận 1',
    province: 'TP.HCM' }]); }
  workspace() { return this.denied ? Promise.reject({ number: 51002 }) : Promise.resolve(workspace); }
  searchPatients() { return Promise.resolve([{ publicId: patientId, code: 'BN-1', fullName: 'Nguyễn An',
    dateOfBirth: '1990-01-02', gender: 'FEMALE', phone: '0900000000' }]); }
  checkIn(_actor: ClinicPrincipal, publicId: string, priority: number, key: string) {
    if (this.checkInError) return Promise.reject({ number: this.checkInError });
    return this.once(key, JSON.stringify({ publicId, priority }), 'A0004');
  }
  createWalkIn(_actor: ClinicPrincipal, input: WalkInInput, key: string) {
    if (this.walkInError) return Promise.reject({ number: this.walkInError });
    return this.once(key, JSON.stringify(input), 'A0005');
  }
  callNext() { return Promise.resolve(this.calls.shift() ?? null); }
  changeTicketStatus(_actor: ClinicPrincipal, ticketId: string, action: 'SKIP' | 'RECALL', reason: string) {
    if (this.queueActionError) return Promise.reject({ number: this.queueActionError });
    if (ticketId !== workspace.queue[0]!.publicId ||
      (action === 'SKIP' && this.ticketStatus !== 'CALLED') ||
      (action === 'RECALL' && this.ticketStatus !== 'SKIPPED')) return Promise.reject({ number: 53762 });
    this.ticketStatus = action === 'SKIP' ? 'SKIPPED' : 'CALLED';
    void reason;
    return Promise.resolve({ queueTicketPublicId: ticketId, encounterPublicId: workspace.queue[0]!.encounterPublicId,
      displayNumber: 'A0001', status: this.ticketStatus });
  }
  cancelEncounter(_actor: ClinicPrincipal, encounterId: string, reason: string) {
    if (this.cancelError) return Promise.reject({ number: this.cancelError });
    this.cancelled = { encounterId, reason }; return Promise.resolve();
  }
  private once(key: string, payload: string, display: string) {
    const previous = this.idempotency.get(key);
    if (previous && previous.payload !== payload) return Promise.reject({ number: 53206 });
    if (previous) return Promise.resolve(previous.result);
    const created = result(display); this.idempotency.set(key, { payload, result: created }); return Promise.resolve(created);
  }
}

function app(repository: MemoryReception) {
  return createApp({ databaseProbe: async () => ({ database: 'test' }), principalAuthenticator: new Auth(),
    receptionService: new ReceptionService(repository) });
}
const auth = { authorization: 'Bearer reception' };

describe('reception and queue vertical slice', () => {
  let repository: MemoryReception;
  beforeEach(() => { repository = new MemoryReception(); });

  it('lists only the receptionist branch scope', async () => {
    const response = await request(app(repository)).get('/api/v1/reception/branches').set(auth);
    expect(response.status).toBe(200); expect(response.body.data[0].publicId).toBe(branchId);
  });

  it('returns the live workspace with branch policy and public identifiers', async () => {
    const response = await request(app(repository)).get('/api/v1/reception').set(auth).query({ branchPublicId: branchId });
    expect(response.status).toBe(200); expect(response.body.data.branch.checkInEarlyMinutes).toBe(120);
    expect(response.body.data.branch).toMatchObject({ queueSessionStatus: 'OPEN', queueLastNumber: 3,
      openTicketCount: 1, activeAppointmentCount: 1 });
    expect(response.body.data.branch).toMatchObject({ medicalLicenseNo: 'GPHĐ-001', addressLine: '1 Nguyễn Huệ' });
    expect(response.body.data.queue[0].displayNumber).toBe('A0001');
    expect(response.body.data.queue[0].bookingChannel).toBe('ONLINE');
    expect(response.body.data.queue[0].patient.dateOfBirth).toBe('1990-01-02');
    expect(response.body.data.queue[0].initialService).toMatchObject({ code: 'CONSULT', lineTotal: '200000.00' });
    expect(response.body.data.walkInSlots[0]).toMatchObject({ doctorPublicId: doctorId, roomPublicId: roomId });
    expect(response.body.data.queue[0]).not.toHaveProperty('queueTicketId');
  });

  it('requires authentication and idempotency for appointment check-in', async () => {
    const noAuth = await request(app(repository)).post(`/api/v1/check-ins/appointments/${appointmentId}`).send({});
    const noKey = await request(app(repository)).post(`/api/v1/check-ins/appointments/${appointmentId}`).set(auth).send({});
    expect(noAuth.status).toBe(401); expect(noKey.status).toBe(400);
    expect(noKey.body.error.code).toBe('IDEMPOTENCY_KEY_REQUIRED');
  });

  it('returns the same ticket when appointment check-in is retried', async () => {
    const key = randomUUID(); const path = `/api/v1/check-ins/appointments/${appointmentId}`;
    const first = await request(app(repository)).post(path).set(auth).set('idempotency-key', key).send({ priorityLevel: 2 });
    const retry = await request(app(repository)).post(path).set(auth).set('idempotency-key', key).send({ priorityLevel: 2 });
    expect(first.status).toBe(201); expect(retry.body.data).toEqual(first.body.data);
  });

  it('maps the configured check-in window conflict', async () => {
    repository.checkInError = 53209;
    const response = await request(app(repository)).post(`/api/v1/check-ins/appointments/${appointmentId}`)
      .set(auth).set('idempotency-key', randomUUID()).send({});
    expect(response.status).toBe(409); expect(response.body.error.code).toBe('CHECK_IN_WINDOW_CLOSED');
  });

  it('searches patients and creates a walk-in without an appointment', async () => {
    const searched = await request(app(repository)).get('/api/v1/reception/patients').set(auth)
      .query({ branchPublicId: branchId, query: 'An' });
    const created = await request(app(repository)).post('/api/v1/check-ins/walk-ins').set(auth)
      .set('idempotency-key', randomUUID()).send({ branchPublicId: branchId, patientPublicId: patientId,
        doctorPublicId: doctorId, roomPublicId: roomId, servicePublicId: serviceId, priorityLevel: 0 });
    expect(searched.body.data[0].publicId).toBe(patientId); expect(created.status).toBe(201);
    expect(created.body.data.displayNumber).toBe('A0005');
  });

  it('rejects an invalid priority before issuing a ticket', async () => {
    const response = await request(app(repository)).post('/api/v1/check-ins/walk-ins').set(auth)
      .set('idempotency-key', randomUUID()).send({ branchPublicId: branchId, patientPublicId: patientId,
        doctorPublicId: doctorId, roomPublicId: roomId, servicePublicId: serviceId, priorityLevel: 10 });
    expect(response.status).toBe(400); expect(response.body.error.code).toBe('VALIDATION_ERROR');
  });

  it('returns distinct patients to two concurrent call-next requests', async () => {
    const server = app(repository);
    const [first, second] = await Promise.all([
      request(server).post('/api/v1/queues/call-next').set(auth).send({ branchPublicId: branchId }),
      request(server).post('/api/v1/queues/call-next').set(auth).send({ branchPublicId: branchId }),
    ]);
    expect(first.status).toBe(200); expect(second.status).toBe(200);
    expect(new Set([first.body.data.queueTicketPublicId, second.body.data.queueTicketPublicId]).size).toBe(2);
  });

  it('serves a public queue board without authentication or patient details', async () => {
    const response = await request(app(repository)).get('/api/v1/public/queue-board').query({ branchPublicId: branchId });
    expect(response.status).toBe(200);
    expect(response.headers['cache-control']).toBe('no-store');
    expect(response.body.data).toEqual({ branch: { publicId: branchId, name: 'Chi nhánh chính',
      businessDate: '2026-09-13' }, tickets: [{ displayNumber: 'A0001', status: 'CALLED',
        roomName: 'Phòng 1', calledAtUtc: '2026-09-13T02:00:00.000Z', stage: 'EXAM' },
      { displayNumber: 'A0002', status: 'WAITING', roomName: 'Phòng 2', calledAtUtc: null, stage: 'EXAM' }] });
    expect(JSON.stringify(response.body)).not.toMatch(/Nguyễn An|0900000000|BN-1|patientPublicId|encounterPublicId/);
  });

  it('validates the public board branch and hides inactive branches', async () => {
    const invalid = await request(app(repository)).get('/api/v1/public/queue-board').query({ branchPublicId: 'bad' });
    repository.publicQueueError = 53750;
    const missing = await request(app(repository)).get('/api/v1/public/queue-board').query({ branchPublicId: branchId });
    expect(invalid.status).toBe(400);
    expect(missing.status).toBe(404);
  });

  it('explains when walk-in capacity is full', async () => {
    repository.walkInError = 53268;
    const response = await request(app(repository)).post('/api/v1/check-ins/walk-ins').set(auth)
      .set('idempotency-key', randomUUID()).send({ branchPublicId: branchId, patientPublicId: patientId,
        doctorPublicId: doctorId, roomPublicId: roomId, servicePublicId: serviceId, priorityLevel: 0 });
    expect(response.status).toBe(409);
    expect(response.body.error.code).toBe('WALK_IN_CAPACITY_FULL');
  });

  it('skips and recalls a called ticket with a reason and rejects stale actions', async () => {
    const path = `/api/v1/queues/${workspace.queue[0]!.publicId}`;
    const invalid = await request(app(repository)).post(`${path}/skip`).set(auth).send({ reason: 'Ngắn' });
    const skipped = await request(app(repository)).post(`${path}/skip`).set(auth)
      .send({ reason: 'Bệnh nhân tạm thời chưa có mặt.' });
    const stale = await request(app(repository)).post(`${path}/skip`).set(auth)
      .send({ reason: 'Bệnh nhân tạm thời chưa có mặt.' });
    const recalled = await request(app(repository)).post(`${path}/recall`).set(auth)
      .send({ reason: 'Bệnh nhân đã quay lại phòng khám.' });
    expect(invalid.status).toBe(400);
    expect(skipped.body.data.status).toBe('SKIPPED');
    expect(stale.status).toBe(409); expect(stale.body.error.code).toBe('QUEUE_STATE_CONFLICT');
    expect(recalled.body.data.status).toBe('CALLED');
  });

  it('requires a reason and authentication for an idempotent session action', async () => {
    const repository = new MemoryReception();
    const path = '/api/v1/queues/session';
    const body = { branchPublicId: branchId, action: 'CLOSE', reason: 'Kết thúc ca chiều.' };
    const noAuth = await request(app(repository)).post(path).send(body);
    const invalid = await request(app(repository)).post(path).set(auth).send({ ...body, reason: 'Ngắn' });
    const first = await request(app(repository)).post(path).set(auth).send(body);
    const retry = await request(app(repository)).post(path).set(auth).send(body);
    const reopened = await request(app(repository)).post(path).set(auth)
      .send({ ...body, action: 'REOPEN', reason: 'Tiếp tục tiếp nhận bệnh nhân.' });
    expect(noAuth.status).toBe(401); expect(invalid.status).toBe(400);
    expect(first.body.data.status).toBe('CLOSED'); expect(retry.body.data.status).toBe('CLOSED');
    expect(reopened.body.data.status).toBe('OPEN'); expect(repository.sessionChanges).toBe(2);
  });

  it('reports pending work and permission denial when changing a queue session', async () => {
    const repository = new MemoryReception();
    const body = { branchPublicId: branchId, action: 'CLOSE', reason: 'Kết thúc ca chiều.' };
    repository.sessionError = 53771;
    const pending = await request(app(repository)).post('/api/v1/queues/session').set(auth).send(body);
    repository.sessionError = 51002;
    const denied = await request(app(repository)).post('/api/v1/queues/session').set(auth).send(body);
    expect(pending.status).toBe(409); expect(pending.body.error.code).toBe('QUEUE_SESSION_HAS_PENDING_WORK');
    expect(denied.status).toBe(403);
  });

  it('rejects queue actions outside the staff branch scope', async () => {
    repository.queueActionError = 51002;
    const response = await request(app(repository)).post(`/api/v1/queues/${workspace.queue[0]!.publicId}/skip`)
      .set(auth).send({ reason: 'Bệnh nhân chưa có mặt tại quầy.' });
    expect(response.status).toBe(403); expect(response.body.error.code).toBe('FORBIDDEN');
  });

  it('cancels an encounter by public id with a mandatory reason', async () => {
    const encounterId = workspace.queue[0]!.encounterPublicId;
    const response = await request(app(repository)).post(`/api/v1/encounters/${encounterId}/cancel`).set(auth)
      .send({ reason: 'Bệnh nhân xin dừng lượt khám.' });
    expect(response.status).toBe(200);
    expect(response.body.data).toEqual({ publicId: encounterId, status: 'CANCELLED' });
    expect(repository.cancelled).toEqual({ encounterId, reason: 'Bệnh nhân xin dừng lượt khám.' });
  });

  it('asks to retry when pharmacy or cashier holds the encounter', async () => {
    repository.cancelError = 53282;
    const response = await request(app(repository)).post(`/api/v1/encounters/${workspace.queue[0]!.encounterPublicId}/cancel`)
      .set(auth).send({ reason: 'Bệnh nhân xin dừng lượt khám.' });
    expect(response.status).toBe(409);
    expect(response.body.error.code).toBe('ENCOUNTER_BUSY');
  });

  it('validates cancellation and reports downstream safety blockers', async () => {
    const encounterId = workspace.queue[0]!.encounterPublicId;
    const invalid = await request(app(repository)).post(`/api/v1/encounters/${encounterId}/cancel`).set(auth)
      .send({ reason: 'Ngắn' });
    repository.cancelError = 53254;
    const blocked = await request(app(repository)).post(`/api/v1/encounters/${encounterId}/cancel`).set(auth)
      .send({ reason: 'Bệnh nhân xin dừng lượt khám.' });
    expect(invalid.status).toBe(400);
    expect(blocked.status).toBe(409);
    expect(blocked.body.error.code).toBe('ENCOUNTER_MEDICATION_NOT_REVERSED');
  });

  it('maps branch-scoped queue denial to forbidden', async () => {
    repository.denied = true;
    const response = await request(app(repository)).get('/api/v1/reception').set(auth).query({ branchPublicId: branchId });
    expect(response.status).toBe(403); expect(response.body.error.code).toBe('FORBIDDEN');
  });
});
