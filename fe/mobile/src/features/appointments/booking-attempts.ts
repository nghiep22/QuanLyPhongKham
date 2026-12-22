import { createBookingAttempts, type BookingRequest } from '@clinic/patient-appointments';
import * as SecureStore from 'expo-secure-store';
import { apiClient } from '../../shared/api/client';

function key() {
  if (globalThis.crypto?.randomUUID) return globalThis.crypto.randomUUID();
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (character) => {
    const random = Math.floor(Math.random() * 16); return (character === 'x' ? random : (random % 4) + 8).toString(16);
  });
}

// The request can contain the reason for the visit, so it is kept in encrypted storage.
export const bookingAttempts = createBookingAttempts({
  getItem: (name) => SecureStore.getItemAsync(name),
  setItem: (name, value) => SecureStore.setItemAsync(name, value),
  removeItem: (name) => SecureStore.deleteItemAsync(name),
}, key);

export const sendBooking = (request: BookingRequest, idempotencyKey: string) => request.type === 'book'
  ? apiClient.appointments.book(request.body, idempotencyKey)
  : apiClient.appointments.reschedule(request.appointmentPublicId, request.body, idempotencyKey);
