import type { ClinicPrincipal } from '../identity/index.js';
import type { LimitedList } from '../../shared/database/limited-rows.js';
import type { ClinicalResultSchema } from '../organization-catalog/catalog.types.js';

export type EncounterStatus = 'WAITING' | 'IN_PROGRESS' | 'COMPLETED' | 'SIGNED' | 'CANCELLED';

export type ClinicalBranch = {
  publicId: string;
  code: string;
  name: string;
  timezoneName: string;
  medicalLicenseNo: string | null;
  phone: string | null;
  email: string | null;
  addressLine: string;
  ward: string | null;
  district: string | null;
  province: string | null;
};

export type ClinicalEncounterSummary = {
  publicId: string;
  code: string;
  source: 'APPOINTMENT' | 'WALK_IN';
  status: EncounterStatus;
  arrivedAtUtc: string;
  startedAtUtc: string | null;
  completedAtUtc: string | null;
  patient: { publicId: string; code: string; fullName: string; dateOfBirth: string; gender: string };
  doctor: { publicId: string; fullName: string };
  room: { publicId: string; name: string; location?: string | null } | null;
  queue: { displayNumber: string; status: string } | null;
  chiefComplaint: string | null;
};

export type DoctorNextQueueTicket = {
  encounterPublicId: string;
  displayNumber: string;
  patientName: string;
  patientCode: string;
  roomName: string | null;
};

export type VitalSignsInput = {
  temperatureC?: number | null;
  pulseBpm?: number | null;
  respiratoryRateBpm?: number | null;
  systolicBpMmhg?: number | null;
  diastolicBpMmhg?: number | null;
  spo2Percent?: number | null;
  heightCm?: number | null;
  weightKg?: number | null;
  painScore?: number | null;
  notes?: string | null;
};

export type ClinicalNotesInput = {
  historyOfPresentIllness?: string | null;
  physicalExamination?: string | null;
  clinicalAssessment?: string | null;
  treatmentPlan?: string | null;
  followUpInstructions?: string | null;
  followUpDate?: string | null;
};

export type DiagnosisInput = {
  code: string;
  name: string;
  type: 'PROVISIONAL' | 'DIFFERENTIAL' | 'FINAL';
  isPrimary: boolean;
  notes?: string | null;
};

export type OrderServiceInput = {
  servicePublicId: string;
  quantity: number;
  notes?: string | null;
  requiresPrepayment?: boolean;
};

export type ServiceResultVersion = { publicId: string; version: number; summary: string | null; conclusion: string | null;
  result: unknown; correctionReason: string | null; enteredBy: string; finalizedAtUtc: string };
export type ServiceResult = ServiceResultVersion & { status: string; previousVersions: ServiceResultVersion[] };
export type CorrectResultInput = FinalizeResultInput & { expectedResultId: string; reason: string };
export type FinalizeResultInput = {
  summary?: string | null;
  conclusion?: string | null;
  result?: Record<string, unknown> | null;
};

export type AmendmentInput = { reason: string; content: string };

export type ClinicalEncounterDetail = ClinicalEncounterSummary & ClinicalNotesInput & {
  rowVersion: string;
  signedAtUtc: string | null;
  patientRelease: { releasedAtUtc: string; releasedBy: string } | null;
  signature: { schemaVersion: string; sha256: string; signedAtUtc: string; isVerified: boolean } | null;
  vitalSigns: Array<VitalSignsInput & { publicId: string; measuredAtUtc: string; bmi: number | null; measuredBy: string }>;
  diagnoses: Array<DiagnosisInput & { publicId: string; createdAtUtc: string; recordedBy: string }>;
  services: Array<{
    publicId: string;
    catalogPublicId: string;
    destinationRoom?: { publicId: string; name: string; location: string | null } | null;
    code: string;
    name: string;
    type: string;
    quantity: string;
    unitPrice: string;
    status: 'ORDERED' | 'IN_PROGRESS' | 'COMPLETED' | 'CANCELLED';
    notes: string | null;
    requiresPrepayment: boolean;
    prepaymentNumber: string | null;
    prepaidAtUtc: string | null;
    resultSchema: ClinicalResultSchema | null;
    result: ServiceResult | null;
  }>;
  amendments: Array<{ publicId: string; number: number; reason: string; content: string; hash: string;
    amendedAtUtc: string; amendedBy: string }>;
  availableServices: Array<{ publicId: string; code: string; name: string; type: string; priceAmount: string; defaultRoom?: { publicId: string; name: string; location: string | null } | null }>;
};

export type PatientClinicalRecordSummary = {
  publicId: string;
  code: string;
  arrivedAtUtc: string;
  completedAtUtc: string;
  signedAtUtc: string;
  releasedAtUtc: string;
  chiefComplaint: string | null;
  patient: { publicId: string; code: string; fullName: string };
  branch: { publicId: string; name: string; timezoneName: string };
  doctor: { publicId: string; fullName: string };
  primaryDiagnosis: { code: string; name: string } | null;
};

export type PatientPrescription = {
  publicId: string;
  code: string;
  status: 'NOT_DELIVERED' | 'PARTIALLY_DELIVERED' | 'DELIVERED' | 'EXPIRED' | 'CANCELLED';
  issuedAtUtc: string;
  validUntil: string | null;
  generalInstructions: string | null;
  items: Array<{ publicId: string; medicineName: string; strength: string; dosageForm: string; route: string; unit: string;
    dose: string; frequency: string; durationDays: number | null; timingInstruction: string | null;
    usageInstruction: string; prescribedQuantity: string; deliveredQuantity: string; returnedQuantity: string }>;
};

export type PatientClinicalRecord = PatientClinicalRecordSummary & ClinicalNotesInput & {
  patient: PatientClinicalRecordSummary['patient'] & { dateOfBirth: string; gender: string };
  signature: { schemaVersion: string; sha256: string; signedAtUtc: string; isVerified: boolean };
  vitalSigns: Array<VitalSignsInput & { publicId: string; measuredAtUtc: string; bmi: number | null }>;
  diagnoses: Array<DiagnosisInput & { publicId: string; createdAtUtc: string }>;
  services: Array<{
    publicId: string;
    code: string;
    name: string;
    type: string;
    status: 'ORDERED' | 'IN_PROGRESS' | 'COMPLETED';
    notes: string | null;
    result: null | {
      publicId: string;
      version: number;
      status: 'FINAL' | 'AMENDED';
      releasedToPatient: true;
      summary: string | null;
      conclusion: string | null;
      result: unknown;
      releasedAtUtc: string;
    };
  }>;
  amendments: Array<{ publicId: string; number: number; reason: string; content: string; amendedAtUtc: string }>;
  prescriptions: PatientPrescription[];
};

export type ClinicalCommandResult = { publicId: string; sha256?: string };


export type CarePatient = { publicId: string; code: string; status: string; patientCode: string; patientName: string;
  dateOfBirth: string; gender: string; roomName: string | null; displayNumber: string | null;
  vitalSigns: Array<{ measuredAtUtc: string; temperatureC: number | null; pulseBpm: number | null;
    systolicBpMmhg: number | null; diastolicBpMmhg: number | null; spo2Percent: number | null;
    heightCm: number | null; weightKg: number | null; bmi: number | null; notes: string | null; measuredBy: string }> };
export type CareService = ClinicalEncounterDetail['services'][number] & {
  encounterCode: string; patientCode: string; patientName: string; dateOfBirth: string; gender: string;
  roomName: string | null; displayNumber: string | null };
export type ClinicalCareWorkspace = { role: 'NURSE' | 'LAB_TECH'; branchPublicId: string; branchName: string;
  patients: CarePatient[]; services: CareService[] };

export interface ClinicalRepository {
  careWorkspace(actor: ClinicPrincipal, requestId: string): Promise<ClinicalCareWorkspace>;
  branches(actor: ClinicPrincipal, requestId: string): Promise<ClinicalBranch[]>;
  list(actor: ClinicPrincipal, branchPublicId: string, statuses: EncounterStatus[], query: string | undefined,
    requestId: string): Promise<LimitedList<ClinicalEncounterSummary>>;
  nextQueueTicket(actor: ClinicPrincipal, branchPublicId: string, requestId: string): Promise<DoctorNextQueueTicket | null>;
  get(actor: ClinicPrincipal, encounterPublicId: string, requestId: string): Promise<ClinicalEncounterDetail>;
  queueAction(actor: ClinicPrincipal, encounterPublicId: string, action: 'SKIP' | 'RECALL',
    reason: string, requestId: string): Promise<{ queueTicketPublicId: string; encounterPublicId: string;
      displayNumber: string; status: 'SKIPPED' | 'CALLED' }>;
  start(actor: ClinicPrincipal, encounterPublicId: string, roomPublicId: string | null,
    queueBypassReason: string | null, requestId: string, paymentReceiptChecked?: boolean): Promise<void>;
  updateNotes(actor: ClinicPrincipal, encounterPublicId: string, input: ClinicalNotesInput,
    expectedRowVersion: string, requestId: string): Promise<void>;
  addVitalSigns(actor: ClinicPrincipal, encounterPublicId: string, input: VitalSignsInput,
    requestId: string): Promise<ClinicalCommandResult>;
  addDiagnosis(actor: ClinicPrincipal, encounterPublicId: string, input: DiagnosisInput,
    requestId: string): Promise<ClinicalCommandResult>;
  updateDiagnosis(actor: ClinicPrincipal, encounterPublicId: string, diagnosisPublicId: string,
    input: DiagnosisInput & { reason: string }, expectedRowVersion: string, requestId: string): Promise<void>;
  cancelServiceOrder(actor: ClinicPrincipal, encounterPublicId: string, servicePublicId: string,
    reason: string, expectedRowVersion: string, requestId: string): Promise<void>;
  orderService(actor: ClinicPrincipal, encounterPublicId: string, input: OrderServiceInput,
    requestId: string): Promise<ClinicalCommandResult>;
  correctResult(actor: ClinicPrincipal, encounterServicePublicId: string, input: CorrectResultInput,
    requestId: string): Promise<ClinicalCommandResult>;
  finalizeResult(actor: ClinicPrincipal, encounterServicePublicId: string, input: FinalizeResultInput,
    requestId: string): Promise<ClinicalCommandResult>;
  complete(actor: ClinicPrincipal, encounterPublicId: string, requestId: string): Promise<void>;
  sign(actor: ClinicPrincipal, encounterPublicId: string, requestId: string): Promise<ClinicalCommandResult>;
  releaseToPatient(actor: ClinicPrincipal, encounterPublicId: string, requestId: string): Promise<void>;
  amend(actor: ClinicPrincipal, encounterPublicId: string, input: AmendmentInput,
    requestId: string): Promise<ClinicalCommandResult>;
  patientHistory(actor: ClinicPrincipal, patientPublicId: string, requestId: string): Promise<PatientClinicalRecordSummary[]>;
  patientRecord(actor: ClinicPrincipal, patientPublicId: string, encounterPublicId: string,
    requestId: string): Promise<PatientClinicalRecord>;
}
