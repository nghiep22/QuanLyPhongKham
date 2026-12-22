import type { Appointment } from '@clinic/generated-api-types'
import { createBookingAttempts, findBookedAppointment, type BookingAttempt, type BookingRequest } from '@clinic/patient-appointments'
import { useEffect, useState } from 'react'
import { apiClient } from '../../shared/api/client'

const key = () => {
  if (globalThis.crypto?.randomUUID) return globalThis.crypto.randomUUID()
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (character) => {
    const random = Math.floor(Math.random() * 16)
    return (character === 'x' ? random : (random % 4) + 8).toString(16)
  })
}

export const bookingAttempts = createBookingAttempts({
  getItem: (name) => sessionStorage.getItem(name),
  setItem: (name, value) => sessionStorage.setItem(name, value),
  removeItem: (name) => sessionStorage.removeItem(name),
}, key)

export const rescheduleScope = (userId: string | undefined, appointmentId: string) => `staff-${userId}-reschedule-${appointmentId}`

const send = (request: BookingRequest, idempotencyKey: string) => request.type === 'book'
  ? apiClient.appointmentAdmin.book({ ...request.body, bookingChannel: 'COUNTER' }, idempotencyKey)
  : apiClient.appointmentAdmin.reschedule(request.appointmentPublicId, request.body, idempotencyKey)

export function useBookingAttempt(scope: string, branchId: string, onSettled: (appointment: Appointment) => void) {
  const [pending, setPending] = useState<BookingAttempt | null>(null)
  const [reconciled, setReconciled] = useState(false)
  const [working, setWorking] = useState(false)
  const refresh = async () => {
    const attempt = await bookingAttempts.load(scope).catch(() => null)
    setPending(attempt)
    return attempt
  }
  useEffect(() => {
    let active = true
    void bookingAttempts.load(scope).catch(() => null).then((attempt) => { if (active) setPending(attempt) })
    return () => { active = false }
  }, [scope])

  const submit = async (draft: Omit<BookingAttempt, 'key'> & { key?: string }) => {
    setWorking(true); setReconciled(false)
    try {
      const response = await bookingAttempts.submit(scope, draft, send)
      setPending(null)
      onSettled(response.data)
    } catch (cause) { await refresh(); throw cause } finally { setWorking(false) }
  }
  /** Looks for the appointment the pending request would have produced; only then may staff drop the request. */
  const reconcile = async () => {
    if (!pending?.lookup) return
    setWorking(true); setReconciled(false)
    try {
      const response = await apiClient.appointmentAdmin.list({ branchPublicId: branchId, ...pending.lookup })
      const appointment = findBookedAppointment(pending.request, response.data)
      if (!appointment) { setReconciled(true); return }
      await bookingAttempts.clear(scope)
      setPending(null)
      onSettled(appointment)
    } finally { setWorking(false) }
  }
  const discard = async () => {
    await bookingAttempts.clear(scope)
    setPending(null); setReconciled(false)
  }
  return { pending, reconciled, working, submit, reconcile, discard }
}
