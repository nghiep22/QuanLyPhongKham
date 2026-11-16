import { executeCommand, sql } from '../../infrastructure/database/sql-database.js';
import type { ClinicPrincipal } from '../identity/index.js';
import type { Arrival, ArrivalChannel, ArrivalReceipt, IssueArrivalInput, RegisterArrivalInput, RegistrationReceipt,
  ServicePrepaymentOrder } from './registration.types.js';

type Row = Record<string, unknown>;
const utc = (value: unknown) => value instanceof Date ? value.toISOString() : String(value);
const maybe = (value: unknown) => value == null ? null : String(value);

export class SqlRegistrationRepository {
  async servicePrepayments(actor: ClinicPrincipal, branchPublicId: string, requestId: string): Promise<ServicePrepaymentOrder[]> {
    const result = await executeCommand<Row>('dbo.sp_clinic_list_service_prepayments', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'branch_public_id', type: sql.UniqueIdentifier, value: branchPublicId },
    ], { requestId, actorUserId: actor.userId });
    return result.recordset.map((row) => ({ publicId: String(row.publicId),
      encounterPublicId: String(row.encounterPublicId), encounterCode: String(row.encounterCode),
      patientName: String(row.patientName), patientCode: String(row.patientCode),
      serviceName: String(row.serviceName), serviceCode: String(row.serviceCode), amount: String(row.amount),
      status: row.status as ServicePrepaymentOrder['status'], displayNumber: maybe(row.displayNumber),
      doctorName: String(row.doctorName), paymentNumber: maybe(row.paymentNumber),
      paidAtUtc: row.paidAtUtc == null ? null : utc(row.paidAtUtc) }));
  }
  async recordServicePrepayment(actor: ClinicPrincipal, servicePublicId: string,
    input: { method: RegisterArrivalInput['paymentMethod']; externalTransactionId?: string | null },
    idempotencyKey: string, requestId: string) {
    const result = await executeCommand('dbo.sp_clinic_record_service_prepayment', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'encounter_service_public_id', type: sql.UniqueIdentifier, value: servicePublicId },
      { name: 'payment_method', type: sql.VarChar(20), value: input.method },
      { name: 'external_transaction_id', type: sql.NVarChar(150), value: input.externalTransactionId ?? null },
      { name: 'idempotency_key', type: sql.UniqueIdentifier, value: idempotencyKey },
      { name: 'payment_public_id', type: sql.UniqueIdentifier, value: null, direction: 'output' },
    ], { requestId, actorUserId: actor.userId });
    return { publicId: String(result.output.payment_public_id) };
  }
  async list(actor: ClinicPrincipal, branchPublicId: string, requestId: string): Promise<Arrival[]> {
    const result = await executeCommand<Row>('dbo.sp_clinic_get_arrivals', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'branch_public_id', type: sql.UniqueIdentifier, value: branchPublicId },
    ], { requestId, actorUserId: actor.userId });
    return result.recordset.map((row) => ({
      publicId: String(row.publicId), displayNumber: String(row.displayNumber),
      arrivalChannel: row.arrivalChannel as ArrivalChannel, callCount: Number(row.callCount),
      displayName: String(row.displayName), identityLast4: maybe(row.identityLast4),
      status: row.status as Arrival['status'], arrivedAtUtc: utc(row.arrivedAtUtc),
      calledAtUtc: row.calledAtUtc == null ? null : utc(row.calledAtUtc),
      registeredAtUtc: row.registeredAtUtc == null ? null : utc(row.registeredAtUtc),
      appointmentPublicId: maybe(row.appointmentPublicId), appointmentCode: maybe(row.appointmentCode),
      patientPublicId: maybe(row.patientPublicId), encounterPublicId: maybe(row.encounterPublicId),
      scheduledStartUtc: row.scheduledStartUtc == null ? null : utc(row.scheduledStartUtc),
      doctorName: maybe(row.doctorName), roomName: maybe(row.roomName),
      paymentNumber: maybe(row.paymentNumber), paymentAmount: maybe(row.paymentAmount),
    }));
  }

  async issue(actor: ClinicPrincipal, input: IssueArrivalInput, idempotencyKey: string,
    requestId: string): Promise<ArrivalReceipt> {
    const result = await executeCommand('dbo.sp_clinic_issue_arrival', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'branch_public_id', type: sql.UniqueIdentifier, value: input.branchPublicId },
      { name: 'appointment_public_id', type: sql.UniqueIdentifier, value: input.appointmentPublicId ?? null },
      { name: 'display_name', type: sql.NVarChar(200), value: input.displayName ?? null },
      { name: 'identity_last4', type: sql.VarChar(4), value: input.identityLast4 ?? null },
      { name: 'idempotency_key', type: sql.UniqueIdentifier, value: idempotencyKey },
      { name: 'arrival_public_id', type: sql.UniqueIdentifier, value: null, direction: 'output' },
      { name: 'display_number', type: sql.VarChar(20), value: null, direction: 'output' },
    ], { requestId, actorUserId: actor.userId });
    return { publicId: String(result.output.arrival_public_id), displayNumber: String(result.output.display_number) };
  }

  async callNext(actor: ClinicPrincipal, branchPublicId: string, channel: ArrivalChannel,
    requestId: string): Promise<ArrivalReceipt | null> {
    const result = await executeCommand('dbo.sp_clinic_call_next_arrival', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'branch_public_id', type: sql.UniqueIdentifier, value: branchPublicId },
      { name: 'arrival_channel', type: sql.VarChar(10), value: channel },
      { name: 'arrival_public_id', type: sql.UniqueIdentifier, value: null, direction: 'output' },
      { name: 'display_number', type: sql.VarChar(20), value: null, direction: 'output' },
    ], { requestId, actorUserId: actor.userId });
    return result.output.arrival_public_id == null ? null
      : { publicId: String(result.output.arrival_public_id), displayNumber: String(result.output.display_number) };
  }

  async recall(actor: ClinicPrincipal, arrivalPublicId: string, requestId: string) {
    await executeCommand('dbo.sp_clinic_recall_arrival', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'arrival_public_id', type: sql.UniqueIdentifier, value: arrivalPublicId },
    ], { requestId, actorUserId: actor.userId });
  }

  async defer(actor: ClinicPrincipal, arrivalPublicId: string, requestId: string) {
    await executeCommand('dbo.sp_clinic_defer_arrival', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'arrival_public_id', type: sql.UniqueIdentifier, value: arrivalPublicId },
    ], { requestId, actorUserId: actor.userId });
  }

  async register(actor: ClinicPrincipal, arrivalPublicId: string, input: RegisterArrivalInput,
    idempotencyKey: string, requestId: string): Promise<RegistrationReceipt> {
    const result = await executeCommand('dbo.sp_clinic_register_arrival', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'arrival_public_id', type: sql.UniqueIdentifier, value: arrivalPublicId },
      { name: 'patient_public_id', type: sql.UniqueIdentifier, value: input.patientPublicId },
      { name: 'doctor_public_id', type: sql.UniqueIdentifier, value: input.doctorPublicId ?? null },
      { name: 'room_public_id', type: sql.UniqueIdentifier, value: input.roomPublicId ?? null },
      { name: 'service_public_id', type: sql.UniqueIdentifier, value: input.servicePublicId ?? null },
      { name: 'chief_complaint', type: sql.NVarChar(1000), value: input.chiefComplaint ?? null },
      { name: 'priority_level', type: sql.TinyInt, value: input.priorityLevel },
      { name: 'payment_method', type: sql.VarChar(20), value: input.paymentMethod },
      { name: 'external_transaction_id', type: sql.NVarChar(150), value: input.externalTransactionId ?? null },
      { name: 'idempotency_key', type: sql.UniqueIdentifier, value: idempotencyKey },
      { name: 'encounter_public_id', type: sql.UniqueIdentifier, value: null, direction: 'output' },
      { name: 'queue_ticket_public_id', type: sql.UniqueIdentifier, value: null, direction: 'output' },
      { name: 'payment_public_id', type: sql.UniqueIdentifier, value: null, direction: 'output' },
      { name: 'display_number', type: sql.VarChar(20), value: null, direction: 'output' },
      { name: 'payment_amount', type: sql.Decimal(19, 2), value: null, direction: 'output' },
    ], { requestId, actorUserId: actor.userId });
    return {
      encounterPublicId: String(result.output.encounter_public_id),
      queueTicketPublicId: String(result.output.queue_ticket_public_id),
      paymentPublicId: maybe(result.output.payment_public_id),
      displayNumber: String(result.output.display_number), paymentAmount: String(result.output.payment_amount),
    };
  }

  async cancel(actor: ClinicPrincipal, arrivalPublicId: string, reason: string, requestId: string) {
    await executeCommand('dbo.sp_clinic_cancel_arrival', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'arrival_public_id', type: sql.UniqueIdentifier, value: arrivalPublicId },
      { name: 'reason', type: sql.NVarChar(500), value: reason },
    ], { requestId, actorUserId: actor.userId });
  }

  async refund(actor: ClinicPrincipal, arrivalPublicId: string, input: {
    amount: number; method: RegisterArrivalInput['paymentMethod']; externalTransactionId?: string | null; reason: string;
  }, idempotencyKey: string, requestId: string) {
    const result = await executeCommand('dbo.sp_clinic_refund_registration', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'arrival_public_id', type: sql.UniqueIdentifier, value: arrivalPublicId },
      { name: 'amount', type: sql.Decimal(19, 2), value: input.amount },
      { name: 'refund_method', type: sql.VarChar(20), value: input.method },
      { name: 'external_transaction_id', type: sql.NVarChar(150), value: input.externalTransactionId ?? null },
      { name: 'reason', type: sql.NVarChar(500), value: input.reason },
      { name: 'idempotency_key', type: sql.UniqueIdentifier, value: idempotencyKey },
      { name: 'refund_public_id', type: sql.UniqueIdentifier, value: null, direction: 'output' },
    ], { requestId, actorUserId: actor.userId });
    return { publicId: String(result.output.refund_public_id) };
  }
}
