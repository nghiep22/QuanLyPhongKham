import { ApiClientError, ApiNetworkError } from '@clinic/generated-api-client';
import type { Appointment } from '@clinic/generated-api-types';
import { BookingAttemptError, createBookingAttempts, findBookedAppointment, type BookingRequest } from '@clinic/patient-appointments';
import { describe, expect, it, vi } from 'vitest';

const book = (slotPublicId = 'slot-1'): BookingRequest => ({ type: 'book',
  body: { patientPublicId: 'patient-1', slotPublicId, servicePublicId: 'service-1' } });
const draft = (request = book()) => ({ request, summary: 'Lịch thử' });

function setup() {
  const data = new Map<string, string>();
  const storage = {
    getItem: vi.fn(async (key: string) => data.get(key) ?? null),
    setItem: vi.fn(async (key: string, value: string) => { data.set(key, value); }),
    removeItem: vi.fn(async (key: string) => { data.delete(key); }),
  };
  let count = 0;
  // Each call stands for a fresh page or app start that shares the same device storage.
  const start = () => createBookingAttempts(storage, () => `key-${++count}`);
  return { data, storage, start };
}
const lost = () => Promise.reject(new ApiNetworkError(new Error('offline')));
const rejects = (status: number, code: string) => () => Promise.reject(new ApiClientError(status, code, code));

describe('booking attempts', () => {
  it('saves the request before sending and forgets it after success', async () => {
    const { data, start } = setup(); const attempts = start();
    await expect(attempts.submit('user', draft(), async (_request, key) => {
      expect(data.size).toBe(1);
      return key;
    })).resolves.toBe('key-1');
    expect(await attempts.load('user')).toBeNull();
  });

  it('resends the same request and key after a lost response and a restart', async () => {
    const { start } = setup();
    await expect(start().submit('user', draft(), lost)).rejects.toBeInstanceOf(ApiNetworkError);
    const restarted = start(); const pending = await restarted.load('user');
    expect(pending).toMatchObject({ key: 'key-1', request: book() });
    const send = vi.fn(async () => 'ok');
    await restarted.submit('user', pending!, send);
    expect(send).toHaveBeenCalledWith(book(), 'key-1');
    expect(await restarted.load('user')).toBeNull();
  });

  it('refuses a different request while a result is unknown, without sending it', async () => {
    const { start } = setup(); const attempts = start(); const send = vi.fn(async () => 'ok');
    await expect(attempts.submit('user', draft(), lost)).rejects.toThrow();
    await expect(attempts.submit('user', draft(book('slot-2')), send)).rejects.toBeInstanceOf(BookingAttemptError);
    expect(send).not.toHaveBeenCalled();
    await attempts.submit('other-user', draft(book('slot-2')), send);
    expect(send).toHaveBeenCalledTimes(1);
    await attempts.clear('user');
    await attempts.submit('user', draft(book('slot-2')), send);
    expect(send).toHaveBeenLastCalledWith(book('slot-2'), 'key-3');
  });

  it.each([[400, 'VALIDATION_ERROR'], [403, 'FORBIDDEN'], [409, 'SLOT_CONFLICT']])(
    'releases a first attempt rejected with %s %s', async (status, code) => {
      const attempts = setup().start();
      await expect(attempts.submit('user', draft(), rejects(status, code))).rejects.toThrow(code);
      expect(await attempts.load('user')).toBeNull();
    });

  it.each([[408, 'HTTP_ERROR'], [409, 'REQUEST_IN_PROGRESS'], [429, 'RATE_LIMITED'], [500, 'INTERNAL_ERROR'], [502, 'HTTP_ERROR']])(
    'keeps a first attempt that ended with %s %s', async (status, code) => {
      const attempts = setup().start();
      await expect(attempts.submit('user', draft(), rejects(status, code))).rejects.toThrow(code);
      expect(await attempts.load('user')).not.toBeNull();
    });

  it('releases a retry only when the server answered after looking the key up', async () => {
    const attempts = setup().start();
    await expect(attempts.submit('user', draft(), lost)).rejects.toThrow();
    await expect(attempts.submit('user', draft(), rejects(401, 'ACCESS_TOKEN_INVALID'))).rejects.toThrow();
    await expect(attempts.submit('user', draft(), rejects(403, 'FORBIDDEN'))).rejects.toThrow();
    expect(await attempts.load('user')).not.toBeNull();
    await expect(attempts.submit('user', draft(), rejects(409, 'SLOT_CONFLICT'))).rejects.toThrow();
    expect(await attempts.load('user')).toBeNull();
  });

  it('sends once on a double click and cannot be cleared while sending', async () => {
    const attempts = setup().start(); let finish = (_value: string) => {};
    const send = vi.fn(() => new Promise<string>((resolve) => { finish = resolve; }));
    const first = attempts.submit('user', draft(), send);
    await expect(attempts.submit('user', draft(), send)).rejects.toBeInstanceOf(BookingAttemptError);
    await expect(attempts.clear('user')).rejects.toBeInstanceOf(BookingAttemptError);
    await vi.waitFor(() => expect(send).toHaveBeenCalledTimes(1));
    finish('ok');
    await expect(first).resolves.toBe('ok');
  });

  it('does not send when the request cannot be saved', async () => {
    const { storage, start } = setup(); const send = vi.fn(async () => 'ok');
    storage.setItem.mockRejectedValueOnce(new Error('full'));
    await expect(start().submit('user', draft(), send)).rejects.toBeInstanceOf(BookingAttemptError);
    expect(send).not.toHaveBeenCalled();
  });
});

describe('findBookedAppointment', () => {
  const appointment = { publicId: 'appointment-1', status: 'PENDING', slotPublicId: 'slot-1',
    patient: { publicId: 'patient-1' }, service: { publicId: 'service-1' } } as Appointment;

  it('recognizes a booking by patient, slot and service, but not a cancelled one', () => {
    expect(findBookedAppointment(book(), [appointment])).toBe(appointment);
    expect(findBookedAppointment(book('slot-2'), [appointment])).toBeUndefined();
    expect(findBookedAppointment(book(), [{ ...appointment, status: 'CANCELLED' }])).toBeUndefined();
  });

  it('recognizes a move only when that appointment is in the new slot', () => {
    const move: BookingRequest = { type: 'reschedule', appointmentPublicId: 'appointment-1',
      body: { newSlotPublicId: 'slot-2', newServicePublicId: 'service-1', reason: 'Đổi lịch' } };
    expect(findBookedAppointment(move, [appointment])).toBeUndefined();
    expect(findBookedAppointment(move, [{ ...appointment, slotPublicId: 'slot-2' }])).toBeDefined();
  });
});
