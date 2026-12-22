import type { ClinicPrincipal } from '../identity/index.js';

export type QueueStatus = 'WAITING' | 'CALLED' | 'SERVING' | 'SKIPPED';

export type ReceptionBranch = {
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

export type QueueTicket = {
  publicId: string;
  encounterPublicId: string;
  displayNumber: string;
  priorityLevel: number;
  status: QueueStatus;
  issuedAtUtc: string;
  plannedStartUtc: string | null;
  plannedStartTimeLocal: string | null;
  eligibleToCall: boolean;
  estimatedWaitMinutes: number | null;
  calledAtUtc: string | null;
  serviceStartedAtUtc: string | null;
  encounterCode: string;
  encounterSource: 'APPOINTMENT' | 'WALK_IN';
  bookingChannel: 'ONLINE' | 'PHONE' | 'COUNTER' | null;
  patient: {
    publicId: string;
    code: string;
    fullName: string;
    dateOfBirth: string;
    gender: 'MALE' | 'FEMALE' | 'OTHER';
    phone: string | null;
  };
  doctor: { publicId: string; fullName: string };
  room: { publicId: string; name: string; location?: string | null } | null;
  initialService: {
    code: string;
    name: string;
    quantity: string;
    unitPrice: string;
    lineTotal: string;
    currencyCode: 'VND';
  } | null;
};

export type CheckInCandidate = {
  publicId: string;
  code: string;
  patient: { publicId: string; code: string; fullName: string };
  doctor: { publicId: string; fullName: string };
  service: { publicId: string; name: string };
  room: { publicId: string; name: string; location?: string | null };
  scheduledStartUtc: string;
  scheduledEndUtc: string;
  startTimeLocal: string;
  chiefComplaint: string | null;
};

export type ReceptionPatient = {
  publicId: string;
  code: string;
  fullName: string;
  dateOfBirth: string;
  gender: string;
  phone: string | null;
  nationalIdLast4?: string | null;
};

export type ReceptionWorkspace = {
  branch: ReceptionBranch & {
    businessDate: string;
    queueSessionStatus: 'NONE' | 'OPEN' | 'CLOSED';
    queueLastNumber: number;
    openTicketCount: number;
    activeAppointmentCount: number;
    checkInEarlyMinutes: number;
    checkInLateMinutes: number;
    walkInMaxWaitMinutes: number;
  };
  queue: QueueTicket[];
  appointments: CheckInCandidate[];
  doctors: Array<{ publicId: string; fullName: string }>;
  rooms: Array<{ publicId: string; code: string; name: string; location?: string | null }>;
  services: Array<{ publicId: string; code: string; name: string; priceAmount: string; currencyCode: 'VND';
    serviceType?: string; categoryName?: string }>;
  walkInRooms?: Array<{ doctorPublicId: string; doctorName: string; roomPublicId: string; roomName: string; roomLocation?: string | null;
    servicePublicId: string; pendingCount: number }>;
  doctorServices: Array<{ doctorPublicId: string; servicePublicId: string }>;
  walkInSlots: Array<{ doctorPublicId: string; roomPublicId: string; servicePublicId: string;
    startsAtUtc: string; startTimeLocal: string }>;
};

export type WalkInInput = {
  branchPublicId: string;
  patientPublicId: string;
  doctorPublicId: string;
  roomPublicId: string;
  servicePublicId: string;
  chiefComplaint?: string | null;
  priorityLevel: number;
};

export type QueueCommandResult = {
  queueTicketPublicId: string;
  encounterPublicId: string;
  displayNumber: string;
};

/** Only these fields may leave the clinic on an unauthenticated waiting-room display. */
export type PublicQueueBoard = {
  branch: { publicId: string; name: string; businessDate: string };
  tickets: Array<{
    displayNumber: string;
    status: 'WAITING' | 'CALLED' | 'SERVING';
    roomName: string | null;
    calledAtUtc: string | null;
    stage: 'RECEPTION' | 'EXAM';
  }>;
};
export type QueueActionResult = QueueCommandResult & { status: 'SKIPPED' | 'CALLED' };
export type QueueSessionResult = { publicId: string; businessDate: string; status: 'OPEN' | 'CLOSED'; lastNumber: number };

export interface ReceptionRepository {
  publicQueueBoard(branchPublicId: string, requestId: string): Promise<PublicQueueBoard>;
  branches(actor: ClinicPrincipal, requestId: string): Promise<ReceptionBranch[]>;
  workspace(actor: ClinicPrincipal, branchPublicId: string, requestId: string): Promise<ReceptionWorkspace>;
  searchPatients(actor: ClinicPrincipal, branchPublicId: string, query: string, requestId: string): Promise<ReceptionPatient[]>;
  checkIn(actor: ClinicPrincipal, appointmentPublicId: string, priorityLevel: number,
    idempotencyKey: string, requestId: string): Promise<QueueCommandResult>;
  createWalkIn(actor: ClinicPrincipal, input: WalkInInput, idempotencyKey: string,
    requestId: string): Promise<QueueCommandResult>;
  callNext(actor: ClinicPrincipal, branchPublicId: string, requestId: string): Promise<QueueCommandResult | null>;
  changeTicketStatus(actor: ClinicPrincipal, ticketPublicId: string, action: 'SKIP' | 'RECALL',
    reason: string, requestId: string): Promise<QueueActionResult>;
  changeQueueSessionStatus(actor: ClinicPrincipal, branchPublicId: string, action: 'CLOSE' | 'REOPEN',
    reason: string, requestId: string): Promise<QueueSessionResult>;
  cancelEncounter(actor: ClinicPrincipal, encounterPublicId: string, reason: string, requestId: string): Promise<void>;
}
