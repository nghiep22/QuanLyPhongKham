import type { Appointment } from '@clinic/generated-api-types';

export * from './booking-attempt';
export * from './prescription';

type AppointmentTiming = Pick<Appointment, 'status' | 'scheduledStartUtc' | 'scheduledEndUtc' | 'holdExpiresAtUtc'>;
type PatientAppointmentStatus = Appointment['status'] | 'OVERDUE';

export const appointmentStatusLabels: Record<PatientAppointmentStatus, string> = {
  PENDING: 'Chờ xác nhận', CONFIRMED: 'Đã xác nhận', CHECKED_IN: 'Đã tiếp nhận', IN_PROGRESS: 'Đang khám',
  COMPLETED: 'Hoàn tất', CANCELLED: 'Đã hủy', NO_SHOW: 'Không đến', EXPIRED: 'Hết giữ chỗ',
  OVERDUE: 'Quá giờ · chờ đối soát',
};

export function patientAppointmentStatus(appointment: AppointmentTiming, now: number): PatientAppointmentStatus {
  if (appointment.status === 'CONFIRMED' && Date.parse(appointment.scheduledEndUtc) <= now) return 'OVERDUE';
  if (appointment.status === 'PENDING' && appointment.holdExpiresAtUtc
    && Date.parse(appointment.holdExpiresAtUtc) <= now) return 'EXPIRED';
  return appointment.status;
}

export function isUpcomingAppointment(status: PatientAppointmentStatus): boolean {
  return status === 'PENDING' || status === 'CONFIRMED' || status === 'CHECKED_IN' || status === 'IN_PROGRESS';
}

export function canChangeAppointment(appointment: AppointmentTiming, deadlineMinutes: number | undefined, now: number): boolean {
  const status = patientAppointmentStatus(appointment, now);
  const deadline = Date.parse(appointment.scheduledStartUtc) - (deadlineMinutes ?? 0) * 60_000;
  return (status === 'PENDING' || status === 'CONFIRMED') && now <= deadline;
}
