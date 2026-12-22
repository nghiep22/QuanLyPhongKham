import type { Appointment } from '@clinic/generated-api-types';

export type BookingRequest =
  | { type: 'book'; body: {
    patientPublicId: string; slotPublicId: string; servicePublicId: string;
    chiefComplaint?: string; bookingChannel?: 'COUNTER';
  } }
  | { type: 'reschedule'; appointmentPublicId: string; body: {
    newSlotPublicId: string; newServicePublicId: string; reason: string;
  } };

/** A stored attempt was sent, or was about to be, and its result has not been established. */
export type BookingAttempt = {
  key: string;
  request: BookingRequest;
  summary: string;
  /** Where staff look the appointment up; patients see their whole list. */
  lookup?: { serviceDate: string; query: string };
};

export type BookingAttemptStorage = {
  getItem: (key: string) => string | null | Promise<string | null>;
  setItem: (key: string, value: string) => void | Promise<void>;
  removeItem: (key: string) => void | Promise<void>;
};

/** Raised before anything is sent, so its message can be shown as it is. */
export class BookingAttemptError extends Error {}

const activeStatuses: readonly Appointment['status'][] = ['PENDING', 'CONFIRMED', 'CHECKED_IN', 'IN_PROGRESS', 'COMPLETED'];
// The server checks these rules only after it has looked the key up, in the same transaction. Receiving
// one of them therefore also proves that an earlier send of the same key was never committed.
const rejectedAfterKeyLookup = ['SLOT_CONFLICT', 'BOOKING_POLICY_CONFLICT', 'AVAILABILITY_CHANGED', 'APPOINTMENT_STATE_CONFLICT'];

function isRejected(error: unknown, isRetry: boolean) {
  if (typeof error !== 'object' || error === null || !('status' in error) || !('code' in error)) return false;
  const { status, code } = error;
  if (typeof status !== 'number' || status < 400 || status >= 500) return false;
  if (rejectedAfterKeyLookup.includes(String(code))) return true;
  return !isRetry && ![408, 409, 429].includes(status);
}

export function findBookedAppointment(request: BookingRequest, appointments: readonly Appointment[]) {
  return appointments.find((item) => activeStatuses.includes(item.status) && (request.type === 'book'
    ? item.patient.publicId === request.body.patientPublicId && item.slotPublicId === request.body.slotPublicId
      && item.service.publicId === request.body.servicePublicId
    : item.publicId === request.appointmentPublicId && item.slotPublicId === request.body.newSlotPublicId
      && item.service.publicId === request.body.newServicePublicId));
}

function parseAttempt(value: string | null): BookingAttempt | null {
  if (!value) return null;
  try {
    const attempt = JSON.parse(value) as BookingAttempt | null;
    return attempt?.key && attempt.request?.body && attempt.summary ? attempt : null;
  } catch { return null; }
}

export function createBookingAttempts(storage: BookingAttemptStorage, createKey: () => string) {
  const sending = new Set<string>();
  // SecureStore accepts only letters, digits, ".", "-" and "_" in a key.
  const storageKey = (scope: string) => `clinic.booking-attempt.${scope}`;
  const load = async (scope: string) => parseAttempt(await storage.getItem(storageKey(scope)));
  const clear = async (scope: string) => {
    if (sending.has(scope)) throw new BookingAttemptError('Yêu cầu đang được gửi. Vui lòng chờ kết quả.');
    await storage.removeItem(storageKey(scope));
  };

  /**
   * Saves the request with its key before sending it, and forgets it only once the result is known.
   * To send a loaded attempt again, pass it whole: its key makes the server return the original result.
   */
  async function submit<T>(scope: string, draft: Omit<BookingAttempt, 'key'> & { key?: string },
    send: (request: BookingRequest, key: string) => Promise<T>): Promise<T> {
    // Reserve synchronously so that a double click cannot send two requests.
    if (sending.has(scope)) throw new BookingAttemptError('Yêu cầu đang được gửi. Vui lòng chờ kết quả.');
    sending.add(scope);
    try {
      let previous: BookingAttempt | null;
      let attempt: BookingAttempt;
      try {
        previous = await load(scope);
        attempt = previous ?? { ...draft, key: draft.key ?? createKey() };
        if (!previous) await storage.setItem(storageKey(scope), JSON.stringify(attempt));
      } catch {
        throw new BookingAttemptError('Không lưu được yêu cầu trên thiết bị nên chưa gửi. Hãy thử lại.');
      }
      if (previous && JSON.stringify(previous.request) !== JSON.stringify(draft.request))
        throw new BookingAttemptError('Yêu cầu trước chưa rõ kết quả. Hãy đối chiếu yêu cầu đó trước khi gửi yêu cầu khác.');
      // Failing to forget a finished attempt is harmless: sending its key again returns the same result.
      const forget = async () => { try { await storage.removeItem(storageKey(scope)); } catch { /* see above */ } };
      try {
        const result = await send(attempt.request, attempt.key);
        await forget();
        return result;
      } catch (error) {
        if (isRejected(error, previous !== null)) await forget();
        throw error;
      }
    } finally { sending.delete(scope); }
  }

  return { load, clear, submit };
}
