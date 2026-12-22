import { describe, expect, it } from 'vitest';
import { canChangeAppointment, isUpcomingAppointment, patientAppointmentStatus } from '@clinic/patient-appointments';

const confirmed = {
  status: 'CONFIRMED' as const,
  scheduledStartUtc: '2026-11-30T02:00:00Z',
  scheduledEndUtc: '2026-11-30T02:30:00Z',
  holdExpiresAtUtc: null,
};
const pending = { ...confirmed, status: 'PENDING' as const, holdExpiresAtUtc: '2026-11-30T00:30:00Z' };

describe('patient appointment status', () => {
  it('moves confirmed appointments to history at their scheduled end instant', () => {
    const end = Date.parse('2026-11-30T09:30:00+07:00');
    expect(isUpcomingAppointment(patientAppointmentStatus(confirmed, end - 1))).toBe(true);
    const status = patientAppointmentStatus(confirmed, end);
    expect(status).toBe('OVERDUE');
    expect(isUpcomingAppointment(status)).toBe(false);
  });

  it('moves an elapsed hold to history even if the returned status is still pending', () => {
    const expires = Date.parse(pending.holdExpiresAtUtc);
    expect(canChangeAppointment(pending, 0, expires - 1)).toBe(true);
    expect(patientAppointmentStatus(pending, expires)).toBe('EXPIRED');
    expect(isUpcomingAppointment(patientAppointmentStatus(pending, expires))).toBe(false);
    expect(canChangeAppointment(pending, 0, expires)).toBe(false);
  });

  it.each(['CHECKED_IN', 'IN_PROGRESS'] as const)('keeps %s visible after the scheduled end', (status) => {
    const item = { ...confirmed, status };
    const afterEnd = Date.parse('2026-11-30T03:00:00Z');
    expect(isUpcomingAppointment(patientAppointmentStatus(item, afterEnd))).toBe(true);
    expect(canChangeAppointment(item, 0, afterEnd)).toBe(false);
  });

  it.each(['COMPLETED', 'CANCELLED', 'NO_SHOW', 'EXPIRED'] as const)('shows %s in history regardless of the planned time', (status) => {
    expect(isUpcomingAppointment(patientAppointmentStatus({ ...confirmed, status }, 0))).toBe(false);
  });
});

describe('patient appointment changes', () => {
  it('keeps a confirmed appointment upcoming after the branch deadline but hides change actions', () => {
    const deadline = Date.parse('2026-11-30T01:00:00Z');
    expect(canChangeAppointment(confirmed, 60, deadline)).toBe(true);
    expect(canChangeAppointment(confirmed, 60, deadline + 1)).toBe(false);
    expect(canChangeAppointment(confirmed, 30, deadline + 1)).toBe(true);
    expect(patientAppointmentStatus(confirmed, deadline + 1)).toBe('CONFIRMED');
  });

  it('uses the scheduled start as a fallback when the branch policy is unavailable', () => {
    const start = Date.parse(confirmed.scheduledStartUtc);
    expect(canChangeAppointment(confirmed, undefined, start - 1)).toBe(true);
    expect(canChangeAppointment(confirmed, undefined, start + 1)).toBe(false);
  });
});
