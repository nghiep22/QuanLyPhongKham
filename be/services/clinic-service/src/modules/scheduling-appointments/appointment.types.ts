import type { ClinicPrincipal } from '../identity/index.js';

export const appointmentStatuses = [
  'PENDING', 'CONFIRMED', 'CHECKED_IN', 'IN_PROGRESS', 'COMPLETED', 'CANCELLED', 'NO_SHOW', 'EXPIRED',
] as const;
export type AppointmentStatus = typeof appointmentStatuses[number];

export type AvailabilitySlot = {
  publicId: string;
  branch: { publicId: string; code: string; name: string; timezoneName: string };
  doctor: { publicId: string; name: string };
  service: { publicId: string; code: string; name: string; price: { amount: string; currency: 'VND' } };
  room: { publicId: string; code: string; name: string };
  serviceDateLocal: string;
  startTimeLocal: string;
  endTimeLocal: string;
  startsAtUtc: string;
  endsAtUtc: string;
};

export type Appointment = {
  publicId: string;
  code: string;
  status: AppointmentStatus;
  bookingChannel: 'ONLINE' | 'PHONE' | 'COUNTER';
  scheduledStartUtc: string;
  scheduledEndUtc: string;
  serviceDateLocal: string;
  startTimeLocal: string;
  endTimeLocal: string;
  holdExpiresAtUtc: string | null;
  chiefComplaint: string | null;
  patientNote: string | null;
  cancellationReason: string | null;
  slotPublicId: string;
  branch: { publicId: string; name: string; timezoneName: string };
  patient: { publicId: string; code: string; fullName: string };
  doctor: { publicId: string; fullName: string };
  service: { publicId: string; code: string; name: string };
  roomName: string;
  roomLocation?: string | null;
  rowVersion: string;
};

export type ScheduleBreakInput = { localStartTime: string; localEndTime: string; breakName?: string | null };
export type CreateScheduleInput = {
  branchPublicId: string;
  doctorPublicId: string;
  roomPublicId: string;
  weekdayIso: number;
  localStartTime: string;
  localEndTime: string;
  slotDurationMinutes: number;
  effectiveFrom: string;
  effectiveTo?: string | null;
  bookingHorizonDays?: number | null;
  breaks?: ScheduleBreakInput[];
};

export type ScheduleWorkflowStatus = 'PROPOSED' | 'DOCTOR_CONFIRMED' | 'REJECTED' | 'PUBLISHED';

export type DoctorWorkingSchedule = {
  publicId: string;
  branchPublicId: string;
  branchName: string;
  timezoneName: string;
  roomName: string;
  weekdayIso: number;
  localStartTime: string;
  localEndTime: string;
  slotDurationMinutes: number;
  effectiveFrom: string;
  effectiveTo: string | null;
  workflowStatus: ScheduleWorkflowStatus;
  decisionNote: string | null;
  breaks: ScheduleBreakInput[];
};

export type DoctorTimeOff = {
  publicId: string;
  branchPublicId: string;
  branchName: string;
  doctorName: string;
  serviceDate: string;
  localStartTime: string;
  localEndTime: string;
  reason: string;
  decisionNote: string | null;
  status: 'PENDING' | 'APPROVED' | 'REJECTED' | 'CANCELLED';
  appointmentConflictCount: number;
};

export type RequestTimeOffInput = {
  branchPublicId: string;
  serviceDate: string;
  localStartTime: string;
  localEndTime: string;
  reason: string;
};

export type SchedulingData = {
  branch: { publicId: string; code: string; name: string; timezoneName: string; bookingHorizonDays: number };
  doctors: Array<{ publicId: string; fullName: string; defaultSlotMinutes: number; acceptsOnlineBooking: boolean }>;
  rooms: Array<{ publicId: string; code: string; name: string; type: string }>;
  schedules: Array<{
    publicId: string;
    doctorPublicId: string;
    doctorName: string;
    roomPublicId: string;
    roomName: string;
    weekdayIso: number;
    localStartTime: string;
    localEndTime: string;
    slotDurationMinutes: number;
    bookingHorizonDays: number | null;
    effectiveFrom: string;
    effectiveTo: string | null;
    isActive: boolean;
    workflowStatus: ScheduleWorkflowStatus;
    decisionNote: string | null;
    breaks: ScheduleBreakInput[];
    slotCount: number;
    rowVersion: string;
  }>;
};

export type ScheduleSlot = {
  publicId: string;
  schedulePublicId: string;
  doctorPublicId: string;
  doctorName: string;
  roomPublicId: string;
  roomName: string;
  serviceDateLocal: string;
  startTimeLocal: string;
  endTimeLocal: string;
  status: 'OPEN' | 'BOOKED' | 'BLOCKED' | 'CANCELLED';
  blockedReason: string | null;
};

export type BookAppointmentInput = {
  patientPublicId: string;
  slotPublicId: string;
  servicePublicId: string;
  bookingChannel: Appointment['bookingChannel'];
  chiefComplaint?: string | null;
  patientNote?: string | null;
};

export interface AppointmentRepository {
  availability(branchPublicId: string, servicePublicId: string, fromDate: string, toDate: string,
    doctorPublicId?: string): Promise<AvailabilitySlot[]>;
  adminAvailability(actor: ClinicPrincipal, branchPublicId: string, servicePublicId: string,
    serviceDate: string, requestId: string): Promise<AvailabilitySlot[]>;
  scheduling(actor: ClinicPrincipal, branchPublicId: string, requestId: string): Promise<SchedulingData>;
  listScheduleSlots(actor: ClinicPrincipal, branchPublicId: string, serviceDate: string, requestId: string): Promise<ScheduleSlot[]>;
  createSchedule(actor: ClinicPrincipal, input: CreateScheduleInput, requestId: string): Promise<string>;
  updateSchedule(actor: ClinicPrincipal, publicId: string, rowVersion: string,
    input: Omit<CreateScheduleInput, 'branchPublicId'>, requestId: string): Promise<void>;
  deleteSchedule(actor: ClinicPrincipal, publicId: string, rowVersion: string, requestId: string): Promise<void>;
  listMySchedules(actor: ClinicPrincipal, requestId: string): Promise<DoctorWorkingSchedule[]>;
  decideSchedule(actor: ClinicPrincipal, schedulePublicId: string, decision: 'CONFIRM' | 'REJECT',
    reason: string | null, requestId: string): Promise<void>;
  publishSchedule(actor: ClinicPrincipal, schedulePublicId: string, requestId: string): Promise<void>;
  requestTimeOff(actor: ClinicPrincipal, input: RequestTimeOffInput, requestId: string): Promise<string>;
  listTimeOff(actor: ClinicPrincipal, branchPublicId: string | null, requestId: string): Promise<DoctorTimeOff[]>;
  decideTimeOff(actor: ClinicPrincipal, timeOffPublicId: string, decision: 'APPROVE' | 'REJECT' | 'CANCEL',
    reason: string | null, requestId: string): Promise<void>;
  generateSlots(actor: ClinicPrincipal, schedulePublicId: string, fromDate: string, toDate: string,
    requestId: string): Promise<number>;
  listMine(actor: ClinicPrincipal, requestId: string): Promise<Appointment[]>;
  listAdmin(actor: ClinicPrincipal, branchPublicId: string, serviceDate: string, requestId: string,
    status?: AppointmentStatus, query?: string, endDate?: string, overdueOnly?: boolean): Promise<Appointment[]>;
  get(actor: ClinicPrincipal, publicId: string, requestId: string): Promise<Appointment>;
  book(actor: ClinicPrincipal, input: BookAppointmentInput, idempotencyKey: string,
    requestId: string): Promise<string>;
  reschedule(actor: ClinicPrincipal, publicId: string, slotPublicId: string, reason: string,
    idempotencyKey: string, requestId: string, servicePublicId?: string): Promise<void>;
  confirm(actor: ClinicPrincipal, publicId: string, requestId: string): Promise<void>;
  cancel(actor: ClinicPrincipal, publicId: string, reason: string, requestId: string): Promise<void>;
  noShow(actor: ClinicPrincipal, publicId: string, reason: string | undefined, requestId: string): Promise<void>;
}
