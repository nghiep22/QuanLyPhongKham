import { createBookingAttempts, type BookingRequest } from '@clinic/patient-appointments'
import { api } from './api'

export const bookingAttempts = createBookingAttempts({
  getItem: (name) => sessionStorage.getItem(name),
  setItem: (name, value) => sessionStorage.setItem(name, value),
  removeItem: (name) => sessionStorage.removeItem(name),
}, () => crypto.randomUUID())

export const sendBooking = (request: BookingRequest, key: string) => request.type === 'book'
  ? api.appointments.book(request.body, key)
  : api.appointments.reschedule(request.appointmentPublicId, request.body, key)
