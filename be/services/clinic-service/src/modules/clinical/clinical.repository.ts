import { executeCommand, sql } from '../../infrastructure/database/sql-database.js';
import { limitedRows } from '../../shared/database/limited-rows.js';
import type { ClinicPrincipal } from '../identity/index.js';
import type {
  AmendmentInput, ClinicalCareWorkspace, ClinicalEncounterDetail, ClinicalEncounterSummary,
  ClinicalRepository, ClinicalNotesInput, DiagnosisInput, CorrectResultInput, DoctorNextQueueTicket, EncounterStatus, FinalizeResultInput, ServiceResult, ServiceResultVersion,
  OrderServiceInput, PatientClinicalRecord, PatientClinicalRecordSummary, PatientPrescription, VitalSignsInput,
} from './clinical.types.js';

type Row = Record<string, unknown>;
const utc = (value: unknown) => value instanceof Date ? value.toISOString() : String(value);
const nullableUtc = (value: unknown) => value == null ? null : utc(value);
const dateOnly = (value: unknown) => value instanceof Date ? value.toISOString().slice(0, 10) : String(value).slice(0, 10);
const nullable = (value: unknown) => value == null ? null : String(value);
const numberOrNull = (value: unknown) => value == null ? null : Number(value);
const hex = (value: unknown) => Buffer.isBuffer(value) ? value.toString('hex').toUpperCase() : String(value ?? '');

function summary(row: Row): ClinicalEncounterSummary {
  return {
    publicId: String(row.publicId), code: String(row.code), source: row.source as ClinicalEncounterSummary['source'],
    status: row.status as EncounterStatus, arrivedAtUtc: utc(row.arrivedAtUtc), startedAtUtc: nullableUtc(row.startedAtUtc),
    completedAtUtc: nullableUtc(row.completedAtUtc), chiefComplaint: nullable(row.chiefComplaint),
    patient: { publicId: String(row.patientPublicId), code: String(row.patientCode), fullName: String(row.patientName),
      dateOfBirth: dateOnly(row.patientDateOfBirth), gender: String(row.patientGender) },
    doctor: { publicId: String(row.doctorPublicId), fullName: String(row.doctorName) },
    room: row.roomPublicId == null ? null : { publicId: String(row.roomPublicId), name: String(row.roomName), location: nullable(row.roomLocation) },
    queue: row.queueDisplayNumber == null ? null : { displayNumber: String(row.queueDisplayNumber), status: String(row.queueStatus) },
  };
}

function serviceResult(row: Row): ServiceResult | null {
  if (row.resultPublicId == null) return null;
  return { publicId: String(row.resultPublicId), version: Number(row.resultVersion), status: String(row.resultStatus),
    summary: nullable(row.resultSummary), conclusion: nullable(row.resultConclusion),
    result: row.resultJson == null ? null : JSON.parse(String(row.resultJson)) as unknown,
    correctionReason: nullable(row.resultCorrectionReason), enteredBy: String(row.resultEnteredBy),
    finalizedAtUtc: utc(row.resultFinalizedAtUtc),
    previousVersions: JSON.parse(String(row.previousVersionsJson ?? '[]')) as ServiceResultVersion[] };
}

function detail(result: Awaited<ReturnType<typeof executeCommand<Row>>>): ClinicalEncounterDetail {
  const sets = result.recordsets as unknown as Row[][]; const base = sets[0]?.[0];
  if (!base) throw Object.assign(new Error('Encounter not found.'), { number: 53802 });
  let signature: ClinicalEncounterDetail['signature'] = null;
  if (base.signatureSha256 != null) signature = { schemaVersion: String(base.signatureSchemaVersion),
    sha256: hex(base.signatureSha256), signedAtUtc: utc(base.signatureSignedAtUtc),
    isVerified: Boolean(base.signatureIsVerified) };
  return {
    ...summary(base), signedAtUtc: nullableUtc(base.signedAtUtc), signature,
    rowVersion: Buffer.from(base.rowVersion as Buffer).toString('base64'),
    patientRelease: base.patientReleasedAtUtc == null ? null : {
      releasedAtUtc: utc(base.patientReleasedAtUtc), releasedBy: String(base.patientReleasedBy),
    },
    historyOfPresentIllness: nullable(base.historyOfPresentIllness), physicalExamination: nullable(base.physicalExamination),
    clinicalAssessment: nullable(base.clinicalAssessment), treatmentPlan: nullable(base.treatmentPlan),
    followUpInstructions: nullable(base.followUpInstructions), followUpDate: base.followUpDate == null ? null : dateOnly(base.followUpDate),
    vitalSigns: (sets[1] ?? []).map((row) => ({ publicId: String(row.publicId), measuredAtUtc: utc(row.measuredAtUtc),
      temperatureC: numberOrNull(row.temperatureC), pulseBpm: numberOrNull(row.pulseBpm),
      respiratoryRateBpm: numberOrNull(row.respiratoryRateBpm), systolicBpMmhg: numberOrNull(row.systolicBpMmhg),
      diastolicBpMmhg: numberOrNull(row.diastolicBpMmhg), spo2Percent: numberOrNull(row.spo2Percent),
      heightCm: numberOrNull(row.heightCm), weightKg: numberOrNull(row.weightKg), bmi: numberOrNull(row.bmi),
      painScore: numberOrNull(row.painScore), notes: nullable(row.notes), measuredBy: String(row.measuredBy) })),
    diagnoses: (sets[2] ?? []).map((row) => ({ publicId: String(row.publicId), code: String(row.code), name: String(row.name),
      type: row.type as DiagnosisInput['type'], isPrimary: Boolean(row.isPrimary), notes: nullable(row.notes),
      createdAtUtc: utc(row.createdAtUtc), recordedBy: String(row.recordedBy) })),
    services: (sets[3] ?? []).map((row) => ({ publicId: String(row.publicId), catalogPublicId: String(row.catalogPublicId),
      code: String(row.code), name: String(row.name), type: String(row.type), quantity: String(row.quantity),
      unitPrice: String(row.unitPrice), status: row.status as ClinicalEncounterDetail['services'][number]['status'],
      destinationRoom: row.destinationRoomPublicId == null ? null : { publicId: String(row.destinationRoomPublicId),
        name: String(row.destinationRoomName), location: nullable(row.destinationRoomLocation) },
      notes: nullable(row.notes), requiresPrepayment: Boolean(row.requiresPrepayment),
      prepaymentNumber: nullable(row.prepaymentNumber), prepaidAtUtc: nullableUtc(row.prepaidAtUtc),
      resultSchema: row.resultSchemaJson == null ? null
        : JSON.parse(String(row.resultSchemaJson)) as ClinicalEncounterDetail['services'][number]['resultSchema'],
      result: serviceResult(row) })),
    amendments: (sets[4] ?? []).map((row) => ({ publicId: String(row.publicId), number: Number(row.number),
      reason: String(row.reason), content: String(row.content), hash: hex(row.hash), amendedAtUtc: utc(row.amendedAtUtc),
      amendedBy: String(row.amendedBy) })),
    availableServices: (sets[5] ?? []).map((row) => ({ publicId: String(row.publicId), code: String(row.code),
      name: String(row.name), type: String(row.type), priceAmount: String(row.priceAmount),
      defaultRoom: row.defaultRoomPublicId == null ? null : { publicId: String(row.defaultRoomPublicId),
        name: String(row.defaultRoomName), location: nullable(row.defaultRoomLocation) } })),
  };
}

function patientSummary(row: Row): PatientClinicalRecordSummary {
  return {
    publicId: String(row.publicId), code: String(row.code), arrivedAtUtc: utc(row.arrivedAtUtc),
    completedAtUtc: utc(row.completedAtUtc), signedAtUtc: utc(row.signedAtUtc), releasedAtUtc: utc(row.releasedAtUtc),
    chiefComplaint: nullable(row.chiefComplaint),
    patient: { publicId: String(row.patientPublicId), code: String(row.patientCode), fullName: String(row.patientName) },
    branch: { publicId: String(row.branchPublicId), name: String(row.branchName), timezoneName: String(row.timezoneName) },
    doctor: { publicId: String(row.doctorPublicId), fullName: String(row.doctorName) },
    primaryDiagnosis: row.primaryDiagnosisCode == null ? null : {
      code: String(row.primaryDiagnosisCode), name: String(row.primaryDiagnosisName),
    },
  };
}

export function patientRecord(result: Awaited<ReturnType<typeof executeCommand<Row>>>): PatientClinicalRecord {
  const sets = result.recordsets as unknown as Row[][]; const base = sets[0]?.[0];
  if (!base) throw Object.assign(new Error('Released clinical record not found.'), { number: 53806 });
  return {
    ...patientSummary(base),
    patient: { publicId: String(base.patientPublicId), code: String(base.patientCode), fullName: String(base.patientName),
      dateOfBirth: dateOnly(base.patientDateOfBirth), gender: String(base.patientGender) },
    historyOfPresentIllness: nullable(base.historyOfPresentIllness), physicalExamination: nullable(base.physicalExamination),
    clinicalAssessment: nullable(base.clinicalAssessment), treatmentPlan: nullable(base.treatmentPlan),
    followUpInstructions: nullable(base.followUpInstructions),
    followUpDate: base.followUpDate == null ? null : dateOnly(base.followUpDate),
    signature: { schemaVersion: String(base.signatureSchemaVersion), sha256: hex(base.signatureSha256),
      signedAtUtc: utc(base.signatureSignedAtUtc), isVerified: Boolean(base.signatureIsVerified) },
    vitalSigns: (sets[1] ?? []).map((row) => ({ publicId: String(row.publicId), measuredAtUtc: utc(row.measuredAtUtc),
      temperatureC: numberOrNull(row.temperatureC), pulseBpm: numberOrNull(row.pulseBpm),
      respiratoryRateBpm: numberOrNull(row.respiratoryRateBpm), systolicBpMmhg: numberOrNull(row.systolicBpMmhg),
      diastolicBpMmhg: numberOrNull(row.diastolicBpMmhg), spo2Percent: numberOrNull(row.spo2Percent),
      heightCm: numberOrNull(row.heightCm), weightKg: numberOrNull(row.weightKg), bmi: numberOrNull(row.bmi),
      painScore: numberOrNull(row.painScore), notes: nullable(row.notes) })),
    diagnoses: (sets[2] ?? []).map((row) => ({ publicId: String(row.publicId), code: String(row.code),
      name: String(row.name), type: row.type as DiagnosisInput['type'], isPrimary: Boolean(row.isPrimary),
      notes: nullable(row.notes), createdAtUtc: utc(row.createdAtUtc) })),
    services: (sets[3] ?? []).map((row) => ({ publicId: String(row.publicId), code: String(row.code),
      name: String(row.name), type: String(row.type), status: row.status as PatientClinicalRecord['services'][number]['status'],
      notes: nullable(row.notes), result: row.resultPublicId == null ? null : {
        publicId: String(row.resultPublicId), version: Number(row.resultVersion),
        status: row.resultStatus as 'FINAL' | 'AMENDED', releasedToPatient: true, summary: nullable(row.resultSummary),
        conclusion: nullable(row.resultConclusion),
        result: row.resultJson == null ? null : JSON.parse(String(row.resultJson)) as unknown,
        releasedAtUtc: utc(row.resultReleasedAtUtc),
      } })),
    amendments: (sets[4] ?? []).map((row) => ({ publicId: String(row.publicId), number: Number(row.number),
      reason: String(row.reason), content: String(row.content), amendedAtUtc: utc(row.amendedAtUtc) })),
    prescriptions: (sets[5] ?? []).map((row) => ({ publicId: String(row.publicId), code: String(row.code),
      status: row.status as PatientPrescription['status'], issuedAtUtc: utc(row.issuedAtUtc),
      validUntil: row.validUntil == null ? null : dateOnly(row.validUntil), generalInstructions: nullable(row.generalInstructions),
      items: (sets[6] ?? []).filter((item) => item.prescriptionPublicId === row.publicId).map((item) => ({
        publicId: String(item.publicId), medicineName: String(item.medicineName), strength: String(item.strength),
        dosageForm: String(item.dosageForm), route: String(item.route), unit: String(item.unit), dose: String(item.dose),
        frequency: String(item.frequency), durationDays: numberOrNull(item.durationDays),
        timingInstruction: nullable(item.timingInstruction), usageInstruction: String(item.usageInstruction),
        prescribedQuantity: String(item.prescribedQuantity), deliveredQuantity: String(item.deliveredQuantity),
        returnedQuantity: String(item.returnedQuantity) })) })),
  };
}

const context = (actor: ClinicPrincipal, requestId: string) => ({ requestId, actorUserId: actor.userId });
const actorParam = (actor: ClinicPrincipal) => ({ name: 'actor_user_id', type: sql.BigInt, value: actor.userId });
const encounterParam = (publicId: string) => ({ name: 'encounter_public_id', type: sql.UniqueIdentifier, value: publicId });
const outId = (name: string) => ({ name, type: sql.UniqueIdentifier, value: null, direction: 'output' as const });

export class SqlClinicalRepository implements ClinicalRepository {
  async careWorkspace(actor: ClinicPrincipal, requestId: string): Promise<ClinicalCareWorkspace> {
    const sets = (await executeCommand<Row>('dbo.sp_clinic_care_workspace', [actorParam(actor)], context(actor, requestId))).recordsets as unknown as Row[][];
    const base = sets[0]?.[0];
    if (!base) throw Object.assign(new Error('Care assignment not found'), { number: 53224 });
    return { role: base.role as ClinicalCareWorkspace['role'], branchPublicId: String(base.branchPublicId), branchName: String(base.branchName),
      patients: (sets[1] ?? []).map((r) => ({ publicId: String(r.publicId), code: String(r.code), status: String(r.status),
        patientCode: String(r.patientCode), patientName: String(r.patientName), dateOfBirth: dateOnly(r.dateOfBirth), gender: String(r.gender),
        roomName: nullable(r.roomName), displayNumber: nullable(r.displayNumber),
        vitalSigns: JSON.parse(String(r.vitalSignsJson ?? '[]')) as ClinicalCareWorkspace['patients'][number]['vitalSigns'] })),
      services: (sets[2] ?? []).map((r) => ({ publicId: String(r.publicId), catalogPublicId: String(r.catalogPublicId),
        code: String(r.code), name: String(r.name), type: String(r.type), quantity: String(r.quantity), unitPrice: String(r.unitPrice),
        status: r.status as ClinicalCareWorkspace['services'][number]['status'], notes: nullable(r.notes),
        destinationRoom: r.destinationRoomPublicId == null ? null : { publicId: String(r.destinationRoomPublicId),
          name: String(r.destinationRoomName), location: nullable(r.destinationRoomLocation) },
        requiresPrepayment: Boolean(r.requiresPrepayment), prepaymentNumber: nullable(r.prepaymentNumber), prepaidAtUtc: nullableUtc(r.prepaidAtUtc),
        resultSchema: r.resultSchemaJson == null ? null : JSON.parse(String(r.resultSchemaJson)), result: serviceResult(r),
        encounterCode: String(r.encounterCode), patientCode: String(r.patientCode), patientName: String(r.patientName),
        dateOfBirth: dateOnly(r.dateOfBirth), gender: String(r.gender), roomName: nullable(r.roomName), displayNumber: nullable(r.displayNumber) })),
    };
  }
  async branches(actor: ClinicPrincipal, requestId: string) {
    const result = await executeCommand<Row>('dbo.sp_clinic_clinical_branches', [actorParam(actor)], context(actor, requestId));
    return result.recordset.map((row) => ({ publicId: String(row.publicId), code: String(row.code), name: String(row.name),
      timezoneName: String(row.timezoneName), medicalLicenseNo: nullable(row.medicalLicenseNo),
      phone: nullable(row.phone), email: nullable(row.email), addressLine: String(row.addressLine),
      ward: nullable(row.ward), district: nullable(row.district), province: nullable(row.province) }));
  }
  async list(actor: ClinicPrincipal, branchPublicId: string, statuses: EncounterStatus[], query: string | undefined, requestId: string) {
    const result = await executeCommand<Row>('dbo.sp_clinic_list_encounters', [actorParam(actor),
      { name: 'branch_public_id', type: sql.UniqueIdentifier, value: branchPublicId },
      { name: 'statuses', type: sql.VarChar(200), value: statuses.join(',') },
      { name: 'query', type: sql.NVarChar(100), value: query || null }], context(actor, requestId));
    return limitedRows(result.recordset.map(summary), 100);
  }
  async nextQueueTicket(actor: ClinicPrincipal, branchPublicId: string, requestId: string): Promise<DoctorNextQueueTicket | null> {
    const result = await executeCommand<Row>('dbo.sp_clinic_preview_doctor_next_queue_ticket', [actorParam(actor),
      { name: 'branch_public_id', type: sql.UniqueIdentifier, value: branchPublicId }], context(actor, requestId));
    const row = result.recordset[0];
    return row ? { encounterPublicId: String(row.encounterPublicId), displayNumber: String(row.displayNumber),
      patientName: String(row.patientName), patientCode: String(row.patientCode), roomName: nullable(row.roomName) } : null;
  }
  async get(actor: ClinicPrincipal, encounterPublicId: string, requestId: string) {
    return detail(await executeCommand<Row>('dbo.sp_clinic_get_encounter', [actorParam(actor), encounterParam(encounterPublicId)],
      context(actor, requestId)));
  }
  async queueAction(actor: ClinicPrincipal, encounterPublicId: string, action: 'SKIP' | 'RECALL',
    reason: string, requestId: string) {
    const result = await executeCommand<Row>('dbo.sp_clinic_doctor_queue_action', [actorParam(actor),
      encounterParam(encounterPublicId), { name: 'action', type: sql.VarChar(10), value: action },
      { name: 'reason', type: sql.NVarChar(500), value: reason }], context(actor, requestId));
    const row = result.recordset[0];
    if (!row) throw new Error('Doctor queue action returned no ticket.');
    return { queueTicketPublicId: String(row.queueTicketPublicId),
      encounterPublicId: String(row.encounterPublicId), displayNumber: String(row.displayNumber),
      status: row.status as 'SKIPPED' | 'CALLED' };
  }
  async start(actor: ClinicPrincipal, encounterPublicId: string, roomPublicId: string | null,
    queueBypassReason: string | null, requestId: string, paymentReceiptChecked = false) {
    await executeCommand('dbo.sp_clinic_start_encounter', [actorParam(actor), encounterParam(encounterPublicId),
      { name: 'room_public_id', type: sql.UniqueIdentifier, value: roomPublicId },
      { name: 'queue_bypass_reason', type: sql.NVarChar(500), value: queueBypassReason },
      { name: 'payment_receipt_checked', type: sql.Bit, value: paymentReceiptChecked }], context(actor, requestId));
  }
  async updateNotes(actor: ClinicPrincipal, encounterPublicId: string, input: ClinicalNotesInput,
    expectedRowVersion: string, requestId: string) {
    await executeCommand('dbo.sp_clinic_update_encounter_clinical_notes', [actorParam(actor), encounterParam(encounterPublicId),
      { name: 'expected_row_ver', type: sql.VarBinary(8), value: Buffer.from(expectedRowVersion, 'base64') },
      { name: 'history_of_present_illness', type: sql.NVarChar(sql.MAX), value: input.historyOfPresentIllness ?? null },
      { name: 'physical_examination', type: sql.NVarChar(sql.MAX), value: input.physicalExamination ?? null },
      { name: 'clinical_assessment', type: sql.NVarChar(sql.MAX), value: input.clinicalAssessment ?? null },
      { name: 'treatment_plan', type: sql.NVarChar(sql.MAX), value: input.treatmentPlan ?? null },
      { name: 'follow_up_instructions', type: sql.NVarChar(sql.MAX), value: input.followUpInstructions ?? null },
      { name: 'follow_up_date', type: sql.Date, value: input.followUpDate ?? null }], context(actor, requestId));
  }
  async addVitalSigns(actor: ClinicPrincipal, encounterPublicId: string, input: VitalSignsInput, requestId: string) {
    const result = await executeCommand('dbo.sp_clinic_add_vital_signs', [actorParam(actor), encounterParam(encounterPublicId),
      { name: 'temperature_c', type: sql.Decimal(4, 1), value: input.temperatureC ?? null },
      { name: 'pulse_bpm', type: sql.SmallInt, value: input.pulseBpm ?? null },
      { name: 'respiratory_rate_bpm', type: sql.SmallInt, value: input.respiratoryRateBpm ?? null },
      { name: 'systolic_bp_mmhg', type: sql.SmallInt, value: input.systolicBpMmhg ?? null },
      { name: 'diastolic_bp_mmhg', type: sql.SmallInt, value: input.diastolicBpMmhg ?? null },
      { name: 'spo2_percent', type: sql.Decimal(5, 2), value: input.spo2Percent ?? null },
      { name: 'height_cm', type: sql.Decimal(6, 2), value: input.heightCm ?? null },
      { name: 'weight_kg', type: sql.Decimal(6, 2), value: input.weightKg ?? null },
      { name: 'pain_score', type: sql.TinyInt, value: input.painScore ?? null },
      { name: 'notes', type: sql.NVarChar(500), value: input.notes ?? null }, outId('vital_sign_public_id')], context(actor, requestId));
    return { publicId: String(result.output.vital_sign_public_id) };
  }
  async addDiagnosis(actor: ClinicPrincipal, encounterPublicId: string, input: DiagnosisInput, requestId: string) {
    const result = await executeCommand('dbo.sp_clinic_add_encounter_diagnosis', [actorParam(actor), encounterParam(encounterPublicId),
      { name: 'diagnosis_code', type: sql.VarChar(30), value: input.code },
      { name: 'diagnosis_name', type: sql.NVarChar(500), value: input.name },
      { name: 'diagnosis_type', type: sql.VarChar(20), value: input.type },
      { name: 'is_primary', type: sql.Bit, value: input.isPrimary },
      { name: 'notes', type: sql.NVarChar(1000), value: input.notes ?? null }, outId('diagnosis_public_id')], context(actor, requestId));
    return { publicId: String(result.output.diagnosis_public_id) };
  }
  async updateDiagnosis(actor: ClinicPrincipal, encounterPublicId: string, diagnosisPublicId: string,
    input: DiagnosisInput & { reason: string }, expectedRowVersion: string, requestId: string) {
    await executeCommand('dbo.sp_clinic_update_diagnosis', [actorParam(actor), encounterParam(encounterPublicId),
      { name: 'diagnosis_public_id', type: sql.UniqueIdentifier, value: diagnosisPublicId },
      { name: 'expected_row_ver', type: sql.VarBinary(8), value: Buffer.from(expectedRowVersion, 'base64') },
      { name: 'diagnosis_code', type: sql.VarChar(30), value: input.code },
      { name: 'diagnosis_name', type: sql.NVarChar(500), value: input.name },
      { name: 'diagnosis_type', type: sql.VarChar(20), value: input.type },
      { name: 'is_primary', type: sql.Bit, value: input.isPrimary },
      { name: 'reason', type: sql.NVarChar(500), value: input.reason },
      { name: 'notes', type: sql.NVarChar(1000), value: input.notes ?? null }], context(actor, requestId));
  }
  async cancelServiceOrder(actor: ClinicPrincipal, encounterPublicId: string, servicePublicId: string,
    reason: string, expectedRowVersion: string, requestId: string) {
    await executeCommand('dbo.sp_clinic_cancel_service_order', [actorParam(actor), encounterParam(encounterPublicId),
      { name: 'service_public_id', type: sql.UniqueIdentifier, value: servicePublicId },
      { name: 'expected_row_ver', type: sql.VarBinary(8), value: Buffer.from(expectedRowVersion, 'base64') },
      { name: 'reason', type: sql.NVarChar(500), value: reason }], context(actor, requestId));
  }
  async orderService(actor: ClinicPrincipal, encounterPublicId: string, input: OrderServiceInput, requestId: string) {
    const result = await executeCommand('dbo.sp_clinic_order_encounter_service', [actorParam(actor), encounterParam(encounterPublicId),
      { name: 'service_public_id', type: sql.UniqueIdentifier, value: input.servicePublicId },
      { name: 'quantity', type: sql.Decimal(12, 3), value: input.quantity },
      { name: 'notes', type: sql.NVarChar(1000), value: input.notes ?? null },
      { name: 'requires_prepayment', type: sql.Bit, value: input.requiresPrepayment ?? false },
      outId('encounter_service_public_id')], context(actor, requestId));
    return { publicId: String(result.output.encounter_service_public_id) };
  }
  async correctResult(actor: ClinicPrincipal, encounterServicePublicId: string, input: CorrectResultInput, requestId: string) {
    const result = await executeCommand('dbo.sp_clinic_correct_service_result', [actorParam(actor),
      { name: 'encounter_service_public_id', type: sql.UniqueIdentifier, value: encounterServicePublicId },
      { name: 'expected_result_public_id', type: sql.UniqueIdentifier, value: input.expectedResultId },
      { name: 'reason', type: sql.NVarChar(500), value: input.reason },
      { name: 'summary', type: sql.NVarChar(sql.MAX), value: input.summary ?? null },
      { name: 'conclusion', type: sql.NVarChar(sql.MAX), value: input.conclusion ?? null },
      { name: 'result_json', type: sql.NVarChar(sql.MAX), value: input.result == null ? null : JSON.stringify(input.result) },
      outId('service_result_public_id')], context(actor, requestId));
    return { publicId: String(result.output.service_result_public_id) };
  }
  async finalizeResult(actor: ClinicPrincipal, encounterServicePublicId: string, input: FinalizeResultInput, requestId: string) {
    const result = await executeCommand('dbo.sp_clinic_finalize_service_result', [actorParam(actor),
      { name: 'encounter_service_public_id', type: sql.UniqueIdentifier, value: encounterServicePublicId },
      { name: 'summary', type: sql.NVarChar(sql.MAX), value: input.summary ?? null },
      { name: 'conclusion', type: sql.NVarChar(sql.MAX), value: input.conclusion ?? null },
      { name: 'result_json', type: sql.NVarChar(sql.MAX), value: input.result == null ? null : JSON.stringify(input.result) },
      outId('service_result_public_id')], context(actor, requestId));
    return { publicId: String(result.output.service_result_public_id) };
  }
  async complete(actor: ClinicPrincipal, encounterPublicId: string, requestId: string) {
    await executeCommand('dbo.sp_clinic_complete_encounter', [actorParam(actor), encounterParam(encounterPublicId)], context(actor, requestId));
  }
  async sign(actor: ClinicPrincipal, encounterPublicId: string, requestId: string) {
    const result = await executeCommand('dbo.sp_clinic_sign_encounter', [actorParam(actor), encounterParam(encounterPublicId),
      { name: 'payload_sha256', type: sql.VarBinary(32), value: null, direction: 'output' }], context(actor, requestId));
    return { publicId: encounterPublicId, sha256: hex(result.output.payload_sha256) };
  }
  async releaseToPatient(actor: ClinicPrincipal, encounterPublicId: string, requestId: string) {
    await executeCommand('dbo.sp_clinic_release_encounter_to_patient', [actorParam(actor), encounterParam(encounterPublicId)],
      context(actor, requestId));
  }
  async amend(actor: ClinicPrincipal, encounterPublicId: string, input: AmendmentInput, requestId: string) {
    const result = await executeCommand('dbo.sp_clinic_add_encounter_amendment', [actorParam(actor), encounterParam(encounterPublicId),
      { name: 'reason', type: sql.NVarChar(1000), value: input.reason },
      { name: 'amendment_content', type: sql.NVarChar(sql.MAX), value: input.content }, outId('amendment_public_id'),
      { name: 'amendment_hash', type: sql.VarBinary(32), value: null, direction: 'output' }], context(actor, requestId));
    return { publicId: String(result.output.amendment_public_id), sha256: hex(result.output.amendment_hash) };
  }
  async patientHistory(actor: ClinicPrincipal, patientPublicId: string, requestId: string) {
    const result = await executeCommand<Row>('dbo.sp_clinic_list_patient_clinical_records', [actorParam(actor),
      { name: 'patient_public_id', type: sql.UniqueIdentifier, value: patientPublicId }], context(actor, requestId));
    return result.recordset.map(patientSummary);
  }
  async patientRecord(actor: ClinicPrincipal, patientPublicId: string, encounterPublicId: string, requestId: string) {
    return patientRecord(await executeCommand<Row>('dbo.sp_clinic_get_patient_clinical_record', [actorParam(actor),
      { name: 'patient_public_id', type: sql.UniqueIdentifier, value: patientPublicId },
      encounterParam(encounterPublicId)], context(actor, requestId)));
  }
}
