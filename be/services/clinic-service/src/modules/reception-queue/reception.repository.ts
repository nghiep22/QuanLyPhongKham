import { executeCommand, sql } from '../../infrastructure/database/sql-database.js';
import type { ClinicPrincipal } from '../identity/index.js';
import type {
  CheckInCandidate, QueueActionResult, QueueCommandResult, QueueSessionResult, QueueTicket, ReceptionPatient, ReceptionRepository,
  ReceptionWorkspace, PublicQueueBoard, WalkInInput,
} from './reception.types.js';

type Row = Record<string, unknown>;
const dateOnly = (value: unknown) => value instanceof Date ? value.toISOString().slice(0, 10) : String(value).slice(0, 10);
const utc = (value: unknown) => value instanceof Date ? value.toISOString() : String(value);
const nullableUtc = (value: unknown) => value == null ? null : utc(value);
const nullableText = (value: unknown) => value == null ? null : String(value);

const branchMetadata = (row: Row) => ({
  publicId: String(row.publicId), code: String(row.code), name: String(row.name),
  timezoneName: String(row.timezoneName), medicalLicenseNo: nullableText(row.medicalLicenseNo),
  phone: nullableText(row.phone), email: nullableText(row.email), addressLine: String(row.addressLine),
  ward: nullableText(row.ward), district: nullableText(row.district), province: nullableText(row.province),
});

function ticket(row: Row): QueueTicket {
  return {
    publicId: String(row.publicId), encounterPublicId: String(row.encounterPublicId),
    displayNumber: String(row.displayNumber), priorityLevel: Number(row.priorityLevel), status: row.status as QueueTicket['status'],
    issuedAtUtc: utc(row.issuedAtUtc), calledAtUtc: nullableUtc(row.calledAtUtc),
    plannedStartUtc: nullableUtc(row.plannedStartUtc), eligibleToCall: Boolean(row.eligibleToCall),
    plannedStartTimeLocal: nullableText(row.plannedStartTimeLocal),
    estimatedWaitMinutes: row.estimatedWaitMinutes == null ? null : Number(row.estimatedWaitMinutes),
    serviceStartedAtUtc: nullableUtc(row.serviceStartedAtUtc), encounterCode: String(row.encounterCode),
    encounterSource: row.encounterSource as QueueTicket['encounterSource'],
    bookingChannel: row.bookingChannel == null ? null : row.bookingChannel as QueueTicket['bookingChannel'],
    patient: {
      publicId: String(row.patientPublicId), code: String(row.patientCode), fullName: String(row.patientName),
      dateOfBirth: dateOnly(row.patientDateOfBirth), gender: row.patientGender as QueueTicket['patient']['gender'],
      phone: row.patientPhone == null ? null : String(row.patientPhone),
    },
    doctor: { publicId: String(row.doctorPublicId), fullName: String(row.doctorName) },
    room: row.roomPublicId == null ? null : { publicId: String(row.roomPublicId), name: String(row.roomName), location: nullableText(row.roomLocation) },
    initialService: row.initialServiceCode == null ? null : {
      code: String(row.initialServiceCode), name: String(row.initialServiceName),
      quantity: String(row.initialServiceQuantity), unitPrice: String(row.initialServiceUnitPrice),
      lineTotal: String(row.initialServiceLineTotal), currencyCode: String(row.initialServiceCurrencyCode) as 'VND',
    },
  };
}

function candidate(row: Row): CheckInCandidate {
  return {
    publicId: String(row.publicId), code: String(row.code),
    patient: { publicId: String(row.patientPublicId), code: String(row.patientCode), fullName: String(row.patientName) },
    doctor: { publicId: String(row.doctorPublicId), fullName: String(row.doctorName) },
    service: { publicId: String(row.servicePublicId), name: String(row.serviceName) },
    room: { publicId: String(row.roomPublicId), name: String(row.roomName), location: nullableText(row.roomLocation) },
    scheduledStartUtc: utc(row.scheduledStartUtc), scheduledEndUtc: utc(row.scheduledEndUtc),
    startTimeLocal: String(row.startTimeLocal).slice(0, 5),
    chiefComplaint: row.chiefComplaint == null ? null : String(row.chiefComplaint),
  };
}

function command(result: Awaited<ReturnType<typeof executeCommand>>): QueueCommandResult {
  return {
    queueTicketPublicId: String(result.output.queue_ticket_public_id),
    encounterPublicId: String(result.output.encounter_public_id),
    displayNumber: String(result.output.display_number),
  };
}

export class SqlReceptionRepository implements ReceptionRepository {
  async publicQueueBoard(branchPublicId: string, requestId: string): Promise<PublicQueueBoard> {
    const result = await executeCommand<Row>('dbo.sp_clinic_public_queue_board', [
      { name: 'branch_public_id', type: sql.UniqueIdentifier, value: branchPublicId },
    ], { requestId });
    const sets = result.recordsets as unknown as Row[][];
    const branch = sets[0]?.[0];
    if (!branch) throw new Error('Public queue board returned no branch.');
    return {
      branch: { publicId: String(branch.publicId), name: String(branch.name), businessDate: dateOnly(branch.businessDate) },
      tickets: (sets[1] ?? []).map((row) => ({
        displayNumber: String(row.displayNumber), status: row.status as 'WAITING' | 'CALLED' | 'SERVING',
        roomName: nullableText(row.roomName), calledAtUtc: nullableUtc(row.calledAtUtc),
        stage: row.stage as 'RECEPTION' | 'EXAM',
      })),
    };
  }

  async branches(actor: ClinicPrincipal, requestId: string) {
    const result = await executeCommand<Row>('dbo.sp_clinic_reception_branches', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
    ], { requestId, actorUserId: actor.userId });
    return result.recordset.map(branchMetadata);
  }

  async workspace(actor: ClinicPrincipal, branchPublicId: string, requestId: string) {
    const result = await executeCommand<Row>('dbo.sp_clinic_get_reception', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'branch_public_id', type: sql.UniqueIdentifier, value: branchPublicId },
    ], { requestId, actorUserId: actor.userId });
    const sets = result.recordsets as unknown as Row[][];
    const branchRow = sets[0]?.[0];
    if (!branchRow) throw new Error('Reception procedure returned no branch.');
    return {
      branch: { ...branchMetadata(branchRow), businessDate: dateOnly(branchRow.businessDate),
        queueSessionStatus: branchRow.queueSessionStatus as ReceptionWorkspace['branch']['queueSessionStatus'],
        queueLastNumber: Number(branchRow.queueLastNumber), openTicketCount: Number(branchRow.openTicketCount),
        activeAppointmentCount: Number(branchRow.activeAppointmentCount),
        checkInEarlyMinutes: Number(branchRow.checkInEarlyMinutes), checkInLateMinutes: Number(branchRow.checkInLateMinutes),
        walkInMaxWaitMinutes: Number(branchRow.walkInMaxWaitMinutes) },
      queue: (sets[1] ?? []).map(ticket), appointments: (sets[2] ?? []).map(candidate),
      doctors: (sets[3] ?? []).map((row) => ({ publicId: String(row.publicId), fullName: String(row.fullName) })),
      rooms: (sets[4] ?? []).map((row) => ({ publicId: String(row.publicId), code: String(row.code), name: String(row.name), location: nullableText(row.location) })),
      services: (sets[5] ?? []).map((row) => ({ publicId: String(row.publicId), code: String(row.code),
        name: String(row.name), priceAmount: String(row.priceAmount), currencyCode: 'VND' as const,
        serviceType: String(row.serviceType), categoryName: String(row.categoryName) })),
      walkInRooms: (sets[8] ?? []).map((row) => ({ doctorPublicId: String(row.doctorPublicId),
        doctorName: String(row.doctorName), roomPublicId: String(row.roomPublicId), roomName: String(row.roomName), roomLocation: nullableText(row.roomLocation),
        servicePublicId: String(row.servicePublicId), pendingCount: Number(row.pendingCount) })),
      doctorServices: (sets[6] ?? []).map((row) => ({ doctorPublicId: String(row.doctorPublicId),
        servicePublicId: String(row.servicePublicId) })),
      walkInSlots: (sets[7] ?? []).map((row) => ({ doctorPublicId: String(row.doctorPublicId),
        roomPublicId: String(row.roomPublicId), servicePublicId: String(row.servicePublicId),
        startsAtUtc: utc(row.startsAtUtc), startTimeLocal: String(row.startTimeLocal).slice(0, 5) })),
    } satisfies ReceptionWorkspace;
  }

  async searchPatients(actor: ClinicPrincipal, branchPublicId: string, query: string, requestId: string) {
    const result = await executeCommand<Row>('dbo.sp_clinic_search_reception_patients', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'branch_public_id', type: sql.UniqueIdentifier, value: branchPublicId },
      { name: 'query', type: sql.NVarChar(100), value: query },
    ], { requestId, actorUserId: actor.userId });
    return result.recordset.map((row): ReceptionPatient => ({ publicId: String(row.publicId), code: String(row.code),
      fullName: String(row.fullName), dateOfBirth: dateOnly(row.dateOfBirth), gender: String(row.gender),
      phone: row.phone == null ? null : String(row.phone), nationalIdLast4: nullableText(row.nationalIdLast4) }));
  }

  async checkIn(actor: ClinicPrincipal, appointmentPublicId: string, priorityLevel: number,
    idempotencyKey: string, requestId: string) {
    return command(await executeCommand('dbo.sp_clinic_check_in_appointment', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'appointment_public_id', type: sql.UniqueIdentifier, value: appointmentPublicId },
      { name: 'priority_level', type: sql.TinyInt, value: priorityLevel },
      { name: 'idempotency_key', type: sql.UniqueIdentifier, value: idempotencyKey },
      { name: 'encounter_public_id', type: sql.UniqueIdentifier, value: null, direction: 'output' },
      { name: 'queue_ticket_public_id', type: sql.UniqueIdentifier, value: null, direction: 'output' },
      { name: 'display_number', type: sql.VarChar(20), value: null, direction: 'output' },
    ], { requestId, actorUserId: actor.userId }));
  }

  async createWalkIn(actor: ClinicPrincipal, input: WalkInInput, idempotencyKey: string, requestId: string) {
    return command(await executeCommand('dbo.sp_clinic_create_walk_in_encounter', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'branch_public_id', type: sql.UniqueIdentifier, value: input.branchPublicId },
      { name: 'patient_public_id', type: sql.UniqueIdentifier, value: input.patientPublicId },
      { name: 'doctor_public_id', type: sql.UniqueIdentifier, value: input.doctorPublicId },
      { name: 'room_public_id', type: sql.UniqueIdentifier, value: input.roomPublicId },
      { name: 'service_public_id', type: sql.UniqueIdentifier, value: input.servicePublicId },
      { name: 'chief_complaint', type: sql.NVarChar(1000), value: input.chiefComplaint ?? null },
      { name: 'priority_level', type: sql.TinyInt, value: input.priorityLevel },
      { name: 'idempotency_key', type: sql.UniqueIdentifier, value: idempotencyKey },
      { name: 'encounter_public_id', type: sql.UniqueIdentifier, value: null, direction: 'output' },
      { name: 'queue_ticket_public_id', type: sql.UniqueIdentifier, value: null, direction: 'output' },
      { name: 'display_number', type: sql.VarChar(20), value: null, direction: 'output' },
    ], { requestId, actorUserId: actor.userId }));
  }

  async callNext(actor: ClinicPrincipal, branchPublicId: string, requestId: string) {
    const result = await executeCommand('dbo.sp_clinic_call_next_queue_ticket', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'branch_public_id', type: sql.UniqueIdentifier, value: branchPublicId },
      { name: 'queue_type', type: sql.VarChar(20), value: 'GENERAL' },
      { name: 'queue_ticket_public_id', type: sql.UniqueIdentifier, value: null, direction: 'output' },
      { name: 'encounter_public_id', type: sql.UniqueIdentifier, value: null, direction: 'output' },
      { name: 'display_number', type: sql.VarChar(20), value: null, direction: 'output' },
    ], { requestId, actorUserId: actor.userId });
    return result.output.queue_ticket_public_id == null ? null : command(result);
  }

  async changeTicketStatus(actor: ClinicPrincipal, ticketPublicId: string, action: 'SKIP' | 'RECALL',
    reason: string, requestId: string): Promise<QueueActionResult> {
    const result = await executeCommand<Row>('dbo.sp_clinic_change_queue_ticket_status', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'queue_ticket_public_id', type: sql.UniqueIdentifier, value: ticketPublicId },
      { name: 'action', type: sql.VarChar(10), value: action },
      { name: 'reason', type: sql.NVarChar(500), value: reason },
    ], { requestId, actorUserId: actor.userId });
    const row = result.recordset[0];
    if (!row) throw new Error('Queue action returned no ticket.');
    return { queueTicketPublicId: String(row.queueTicketPublicId),
      encounterPublicId: String(row.encounterPublicId), displayNumber: String(row.displayNumber),
      status: row.status as QueueActionResult['status'] };
  }

  async changeQueueSessionStatus(actor: ClinicPrincipal, branchPublicId: string, action: 'CLOSE' | 'REOPEN',
    reason: string, requestId: string): Promise<QueueSessionResult> {
    const result = await executeCommand<Row>('dbo.sp_clinic_change_queue_session_status', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'branch_public_id', type: sql.UniqueIdentifier, value: branchPublicId },
      { name: 'action', type: sql.VarChar(10), value: action },
      { name: 'reason', type: sql.NVarChar(500), value: reason },
    ], { requestId, actorUserId: actor.userId });
    const row = result.recordset[0];
    if (!row) throw new Error('Queue session command returned no session.');
    return { publicId: String(row.publicId), businessDate: dateOnly(row.businessDate),
      status: row.status as QueueSessionResult['status'], lastNumber: Number(row.lastNumber) };
  }

  async cancelEncounter(actor: ClinicPrincipal, encounterPublicId: string, reason: string, requestId: string) {
    await executeCommand('dbo.sp_clinic_cancel_encounter', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'encounter_public_id', type: sql.UniqueIdentifier, value: encounterPublicId },
      { name: 'reason', type: sql.NVarChar(500), value: reason },
    ], { requestId, actorUserId: actor.userId });
  }
}
