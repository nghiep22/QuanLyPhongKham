import { executeCommand, sql } from '../../infrastructure/database/sql-database.js';
import { limitedRows, type LimitedList } from '../../shared/database/limited-rows.js';
import type { ClinicPrincipal } from '../identity/index.js';
import type { Arrival, ArrivalChannel, ArrivalReceipt, IssueArrivalInput, RegisterArrivalInput, RegistrationReceipt,
  ServicePrepaymentOrder, MedicinePaymentOrder } from './registration.types.js';

type Row = Record<string, unknown>;
const utc = (value: unknown) => value instanceof Date ? value.toISOString() : String(value);
const maybe = (value: unknown) => value == null ? null : String(value);

export class SqlRegistrationRepository {
  async medicinePayments(actor: ClinicPrincipal, branchPublicId: string, prescriptionPublicId: string | null, requestId: string): Promise<MedicinePaymentOrder[]> {
    const result = await executeCommand<Row>('dbo.sp_clinic_list_medicine_payments', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'branch_public_id', type: sql.UniqueIdentifier, value: branchPublicId },
      { name: 'prescription_public_id', type: sql.UniqueIdentifier, value: prescriptionPublicId },
    ], { requestId, actorUserId: actor.userId });
    return result.recordset.map((r) => ({ publicId: String(r.publicId), dispensationPublicId: maybe(r.dispensationPublicId),
      prescriptionPublicId: String(r.prescriptionPublicId), prescriptionCode: String(r.prescriptionCode), dispensationCode: maybe(r.dispensationCode),
      encounterPublicId: String(r.encounterPublicId), encounterCode: String(r.encounterCode), patientCode: String(r.patientCode), patientName: String(r.patientName),
      preparationStatus: String(r.preparationStatus), amount: String(r.amount), paidAmount: String(r.paidAmount), balanceDue: String(r.balanceDue),
      paymentNumber: maybe(r.paymentNumber), paymentPublicId: maybe(r.paymentPublicId), paidAtUtc: r.paidAtUtc == null ? null : utc(r.paidAtUtc),
      handedOverAtUtc: r.handedOverAtUtc == null ? null : utc(r.handedOverAtUtc), paymentCleared: Boolean(r.paymentCleared),
      refundableAmount: String(r.refundableAmount), refundAllowed: Boolean(r.refundAllowed),
      items: JSON.parse(String(r.itemsJson ?? '[]')) as MedicinePaymentOrder['items'] }));
  }
  async payMedicine(actor: ClinicPrincipal, dispensationId: string, input: {
    expectedAmount: number; method: RegisterArrivalInput['paymentMethod']; externalTransactionId?: string | null;
  }, key: string, requestId: string) {
    await executeCommand('dbo.sp_clinic_pay_medicine_at_reception', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'dispensation_public_id', type: sql.UniqueIdentifier, value: dispensationId },
      { name: 'expected_amount', type: sql.Decimal(19, 2), value: input.expectedAmount },
      { name: 'payment_method', type: sql.VarChar(20), value: input.method },
      { name: 'external_transaction_id', type: sql.NVarChar(150), value: input.externalTransactionId ?? null },
      { name: 'idempotency_key', type: sql.UniqueIdentifier, value: key },
    ], { requestId, actorUserId: actor.userId });
    return { status: 'PAID' as const };
  }
  async refundMedicine(actor: ClinicPrincipal, dispensationId: string, input: {
    paymentPublicId: string; amount: number; method: RegisterArrivalInput['paymentMethod']; externalTransactionId?: string | null; reason: string;
  }, key: string, requestId: string) {
    await executeCommand('dbo.sp_clinic_refund_medicine_prepayment', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'dispensation_public_id', type: sql.UniqueIdentifier, value: dispensationId },
      { name: 'payment_public_id', type: sql.UniqueIdentifier, value: input.paymentPublicId },
      { name: 'amount', type: sql.Decimal(19, 2), value: input.amount },
      { name: 'refund_method', type: sql.VarChar(20), value: input.method },
      { name: 'external_transaction_id', type: sql.NVarChar(150), value: input.externalTransactionId ?? null },
      { name: 'reason', type: sql.NVarChar(500), value: input.reason },
      { name: 'idempotency_key', type: sql.UniqueIdentifier, value: key },
    ], { requestId, actorUserId: actor.userId });
    return { status: 'REFUNDED' as const };
  }
  async handoverMedicine(actor: ClinicPrincipal, dispensationId: string, receiptNumber: string, requestId: string, allergyOverrideReason?: string | null) {
    await executeCommand('dbo.sp_clinic_handover_medicine', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'dispensation_public_id', type: sql.UniqueIdentifier, value: dispensationId },
      { name: 'payment_receipt_checked', type: sql.Bit, value: true },
      { name: 'receipt_number', type: sql.VarChar(40), value: receiptNumber },
      { name: 'allergy_override_reason', type: sql.NVarChar(500), value: allergyOverrideReason ?? null },
    ], { requestId, actorUserId: actor.userId });
    return { status: 'HANDED_OVER' as const };
  }
  async servicePrepayments(actor: ClinicPrincipal, branchPublicId: string, query: string | undefined,
    requestId: string): Promise<LimitedList<ServicePrepaymentOrder>> {
    const result = await executeCommand<Row>('dbo.sp_clinic_list_service_prepayments', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'branch_public_id', type: sql.UniqueIdentifier, value: branchPublicId },
      { name: 'query', type: sql.NVarChar(100), value: query || null },
    ], { requestId, actorUserId: actor.userId });
    return limitedRows(result.recordset.map((row) => ({ publicId: String(row.publicId),
      encounterPublicId: String(row.encounterPublicId), encounterCode: String(row.encounterCode),
      patientName: String(row.patientName), patientCode: String(row.patientCode),
      destinationRoom: row.destinationRoomPublicId == null ? null : { publicId: String(row.destinationRoomPublicId),
        name: String(row.destinationRoomName), location: maybe(row.destinationRoomLocation) },
      serviceName: String(row.serviceName), serviceCode: String(row.serviceCode), amount: String(row.amount),
      status: row.status as ServicePrepaymentOrder['status'], displayNumber: maybe(row.displayNumber),
      doctorName: String(row.doctorName), paymentNumber: maybe(row.paymentNumber),
      paidAtUtc: row.paidAtUtc == null ? null : utc(row.paidAtUtc) })), 200);
  }
  async recordServicePrepayment(actor: ClinicPrincipal, servicePublicId: string,
    input: { method: RegisterArrivalInput['paymentMethod']; externalTransactionId?: string | null; expectedAmount?: number },
    idempotencyKey: string, requestId: string) {
    const result = await executeCommand('dbo.sp_clinic_record_service_prepayment', [
      { name: 'actor_user_id', type: sql.BigInt, value: actor.userId },
      { name: 'encounter_service_public_id', type: sql.UniqueIdentifier, value: servicePublicId },
      { name: 'expected_amount', type: sql.Decimal(19, 2), value: input.expectedAmount ?? null },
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
      { name: 'expected_amount', type: sql.Decimal(19, 2), value: input.expectedAmount ?? null },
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
