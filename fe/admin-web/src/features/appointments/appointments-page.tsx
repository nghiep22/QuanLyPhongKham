import { useWorkingBranch } from '../../shared/use-working-branch'
import { ApiClientError } from '@clinic/generated-api-client'
import type { Appointment, AppointmentStatus, AvailabilitySlot } from '@clinic/generated-api-types'
import { findBookedAppointment } from '@clinic/patient-appointments'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useEffect, useState } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { apiClient } from '../../shared/api/client'
import { appointmentPrintDocument, openPrintDocument } from '../../shared/printing'
import { CollapsiblePanel } from '../../shared/ui/collapsible-panel'
import { workflowUrl } from '../../shared/workflow-url'
import { getAdminAccess } from '../auth/admin-access'
import { useAuth } from '../auth/auth-context'
import { canMarkAppointmentNoShow } from './appointment-actions'
import { BookingAttemptPanel } from './booking-attempt-panel'
import { bookingAttempts, rescheduleScope, useBookingAttempt } from './booking-attempts'
import { CounterBooking } from './counter-booking'

const statuses: Array<['' | AppointmentStatus, string]> = [['', 'Tất cả'], ['PENDING', 'Chờ xác nhận'],
  ['CONFIRMED', 'Đã xác nhận'], ['CHECKED_IN', 'Đã check-in'], ['IN_PROGRESS', 'Đang khám'],
  ['COMPLETED', 'Hoàn tất'], ['CANCELLED', 'Đã hủy'], ['NO_SHOW', 'Không đến'], ['EXPIRED', 'Hết giữ chỗ']]
const today = () => { const value = new Date(); return `${value.getFullYear()}-${String(value.getMonth() + 1).padStart(2, '0')}-${String(value.getDate()).padStart(2, '0')}` }
const daysBefore = (value: string, days: number) => new Date(Date.parse(`${value}T00:00:00Z`) - days * 86_400_000).toISOString().slice(0, 10)
function message(error: unknown) {
  if (!(error instanceof ApiClientError)) return error instanceof Error ? error.message : 'Không thể kết nối hệ thống.'
  if (error.code === 'SLOT_CONFLICT') return 'Khung giờ vừa được đặt hoặc xung đột lịch bệnh nhân.'
  if (error.code === 'APPOINTMENT_STATE_CONFLICT') return 'Lịch hẹn đã chuyển trạng thái. Hãy tải lại.'
  if (error.code === 'BOOKING_POLICY_CONFLICT') return 'Đã ngoài thời hạn xử lý lịch hẹn.'
  if (error.status === 403) return 'Bạn không có quyền quản lý lịch tại chi nhánh này.'
  return error.message
}

export function AppointmentsPage() {
  const { user } = useAuth()
  const { canManagePatients, canManageReception, canIssueReceptionNumber, canUseClinical } = getAdminAccess(user)
  const doctorOnly = Boolean(user?.roles.some((role) => role.code === 'DOCTOR')) && !canManageReception
  const [params] = useSearchParams()
  const client = useQueryClient()
  const [now, setNow] = useState(0)
  const branches = useQuery({ queryKey: ['appointment-branches', user?.publicId, canManagePatients, canUseClinical], queryFn: async () => {
    if (canManagePatients) return (await apiClient.patients.references()).data.branches
    if (canUseClinical) return (await apiClient.clinical.branches()).data
    return (await apiClient.reception.branches()).data
  } })
  const [branchId, setBranchId] = useWorkingBranch(branches.data)
  const [date, setDate] = useState(params.get('serviceDate') ?? today())
  const [overdueOnly, setOverdueOnly] = useState(false)
  const [overdueFrom, setOverdueFrom] = useState(() => daysBefore(today(), 30))
  const [overdueTo, setOverdueTo] = useState(today)
  const [status, setStatus] = useState<'' | AppointmentStatus>(''); const [query, setQuery] = useState('')
  const selectedBranchId = branches.data?.some((branch) => branch.publicId === branchId)
    ? branchId : branches.data?.[0]?.publicId || ''
  const initialPatientId = (!params.get('branchId') || params.get('branchId') === selectedBranchId)
    ? params.get('patientId') ?? '' : ''
  const fromDate = overdueOnly ? overdueFrom : date
  const endDate = overdueOnly ? overdueTo : date
  const validRange = Boolean(fromDate && endDate && endDate >= fromDate
    && Date.parse(`${endDate}T00:00:00Z`) - Date.parse(`${fromDate}T00:00:00Z`) <= 30 * 86_400_000)
  const list = useQuery({ queryKey: ['appointments-admin', selectedBranchId, fromDate, endDate, overdueOnly, status, query],
    queryFn: () => apiClient.appointmentAdmin.list({ branchPublicId: selectedBranchId, serviceDate: fromDate,
      ...(overdueOnly ? { endDate, overdueOnly: true } : {}),
      ...(status ? { status } : {}), ...(query.trim() ? { query: query.trim() } : {}) }), enabled: Boolean(selectedBranchId && validRange),
    refetchInterval: overdueOnly ? 30_000 : false })
  const refresh = () => void client.invalidateQueries({ queryKey: ['appointments-admin', selectedBranchId] })
  useEffect(() => {
    const updateNow = () => setNow(Date.now())
    const initial = window.setTimeout(updateNow, 0)
    const timer = window.setInterval(updateNow, 30_000)
    return () => { window.clearTimeout(initial); window.clearInterval(timer) }
  }, [])
  const visibleAppointments = list.data?.data ?? []
  if (branches.isLoading) return <div className="page-state">Đang tải phạm vi lịch hẹn…</div>
  if (branches.error) return <div className="page-state error-state">{message(branches.error)}</div>
  if (!branches.data?.length) return <div className="page-state panel">Tài khoản chưa có chi nhánh được phân công quản lý lịch hẹn.</div>
  return <><header><div><span className="eyebrow">ĐIỀU PHỐI LỊCH HẸN</span><h1>{doctorOnly ? 'Lịch hẹn của tôi' : 'Lịch hẹn'}</h1>
    <p>{doctorOnly ? 'Theo dõi các lịch hẹn được phân công cho bạn.'
      : 'Đặt lịch tại quầy, xác nhận lịch online và theo dõi trạng thái trong đúng phạm vi chi nhánh.'}</p></div></header>
    <section className="panel appointment-toolbar">
      <label>Chi nhánh<select value={selectedBranchId} onChange={(event) => setBranchId(event.target.value)}>
        {branches.data.map((item) => <option key={item.publicId} value={item.publicId}>{item.name}</option>)}</select></label>
      {overdueOnly ? <><label>Từ ngày<input type="date" value={overdueFrom} onChange={(event) => setOverdueFrom(event.target.value)} /></label>
        <label>Đến ngày<input type="date" value={overdueTo} onChange={(event) => setOverdueTo(event.target.value)} /></label></>
        : <label>Ngày khám<input type="date" value={date} onChange={(event) => setDate(event.target.value)} /></label>}
      <label>Trạng thái<select value={status} onChange={(event) => { setStatus(event.target.value as typeof status); setOverdueOnly(false) }}>
        {statuses.map(([value, label]) => <option key={value} value={value}>{label}</option>)}</select></label>
      <label className="checkbox"><input type="checkbox" checked={overdueOnly} onChange={(event) => {
        setOverdueOnly(event.target.checked); if (event.target.checked) setStatus('CONFIRMED')
      }} />Chỉ lịch quá giờ chờ đối soát</label>
      <label>Tìm kiếm<input value={query} maxLength={100} placeholder="Mã lịch, mã BN, họ tên" onChange={(event) => setQuery(event.target.value)} /></label>
    </section>
    {overdueOnly && <p>Tổng hợp lịch đã hết giờ chờ đối soát, tối đa 31 ngày mỗi lần. Chọn khoảng ngày cũ hơn để rà tồn đọng.</p>}
    {!validRange && <div className="form-error" role="alert">Chọn khoảng ngày hợp lệ, tối đa 31 ngày.</div>}
    {!overdueOnly && canManagePatients && selectedBranchId && <CounterBooking key={selectedBranchId} branchId={selectedBranchId}
      initialDate={date} initialPatientId={initialPatientId} startOpen={params.get('new') === '1'}
      canIssueReceptionNumber={canIssueReceptionNumber}
      onBooked={(bookedDate) => { setDate(bookedDate); refresh() }} />}
    <CollapsiblePanel title={overdueOnly ? 'Lịch quá giờ chờ đối soát' : 'Lịch trong ngày'} detail={validRange && list.data ? `${visibleAppointments.length} lịch theo bộ lọc` : undefined} scrollable>
    <div className="appointment-list">
      {!validRange ? <div className="page-state panel">Điều chỉnh khoảng ngày để tra cứu.</div>
        : list.isLoading ? <div className="page-state panel">Đang tải lịch hẹn…</div>
        : list.error ? <div className="page-state error-state">{message(list.error)}</div>
          : visibleAppointments.length ? visibleAppointments.map((item) => <AppointmentCard key={item.publicId} item={item} now={now}
              canManageReception={canManageReception}
              canIssueReceptionNumber={canIssueReceptionNumber}
              onDone={refresh} onRescheduled={(newDate) => {
                setDate(newDate); refresh()
              }} />)
            : <div className="page-state panel">Không có lịch phù hợp bộ lọc.</div>}
    </div></CollapsiblePanel>
  </>
}

function RescheduleEditor({ item, onDone }: { item: Appointment; onDone: (newDate: string) => void }) {
  const { user } = useAuth()
  const [date, setDate] = useState(item.serviceDateLocal)
  const [serviceId, setServiceId] = useState(item.service.publicId)
  const [reason, setReason] = useState('')
  const [search, setSearch] = useState<{ date: string; serviceId: string } | null>(null)
  const [error, setError] = useState<unknown>(null)
  const [busy, setBusy] = useState(false)
  const queryClient = useQueryClient()
  const services = useQuery({ queryKey: ['reschedule-services', item.branch.publicId],
    queryFn: () => apiClient.publicCatalog.services({ branchPublicId: item.branch.publicId }) })
  const availability = useQuery({ queryKey: ['admin-availability', item.branch.publicId, search?.serviceId, search?.date],
    queryFn: () => apiClient.appointmentAdmin.availability(item.branch.publicId, search!.serviceId, search!.date),
    enabled: Boolean(search) })
  const currentSearch = search?.date === date && search.serviceId === serviceId
  const attempt = useBookingAttempt(rescheduleScope(user?.publicId, item.publicId), item.branch.publicId,
    (appointment) => onDone(appointment.serviceDateLocal))
  const submit = async (slot: AvailabilitySlot) => {
    if (reason.trim().length < 3 || !currentSearch || availability.isFetching || availability.error
      || !availability.data?.data.some((candidate) => candidate.publicId === slot.publicId)
      || slot.serviceDateLocal !== date || slot.service.publicId !== serviceId
      || slot.branch.publicId !== item.branch.publicId) {
      setError(new Error('Chọn slot mới còn hiệu lực và nhập lý do ít nhất 3 ký tự.')); return
    }
    setBusy(true); setError(null)
    const body = { newSlotPublicId: slot.publicId, newServicePublicId: serviceId, reason: reason.trim() }
    try {
      await attempt.submit({ request: { type: 'reschedule', appointmentPublicId: item.publicId, body },
        summary: `Đổi lịch ${item.code} của ${item.patient.fullName} sang ${slot.serviceDateLocal} ${slot.startTimeLocal} · ${slot.doctor.name}`,
        lookup: { serviceDate: slot.serviceDateLocal, query: item.code } })
    } catch (cause) {
      setError(cause)
      if (cause instanceof ApiClientError && cause.status === 409) void availability.refetch()
    } finally { setBusy(false) }
  }
  if (attempt.pending) return <section className="panel"><h4>Đổi lịch {item.code}</h4>
    <BookingAttemptPanel attempt={attempt} message={message} error={error} setError={setError} /></section>
  return <section className="panel"><h4>Đổi lịch {item.code}</h4>
    <div className="booking-fields"><label>Ngày mới<input type="date" value={date} onChange={(event) => {
      setDate(event.target.value); setSearch(null)
    }} /></label>
      <label>Dịch vụ<select value={serviceId} onChange={(event) => { setServiceId(event.target.value); setSearch(null) }}>
        {services.data?.data.map((service) => <option key={service.publicId} value={service.publicId}>{service.name}</option>)}
      </select></label>
      <label>Lý do đổi lịch<input required minLength={3} maxLength={500} value={reason}
        onChange={(event) => setReason(event.target.value)} /></label>
      <button type="button" disabled={!serviceId || !date || services.isLoading || busy}
        onClick={() => {
          void queryClient.invalidateQueries({ queryKey: ['admin-availability', item.branch.publicId, serviceId, date] })
          setSearch({ date, serviceId }); setError(null)
        }}>Tìm slot mới</button></div>
    {services.error && <div className="form-error" role="alert">{message(services.error)}</div>}
    {currentSearch && availability.isFetching && <p>Đang tìm slot…</p>}
    {currentSearch && availability.error && <div className="form-error" role="alert">{message(availability.error)}</div>}
    {currentSearch && !availability.isFetching && !availability.error && availability.data && <div className="choice-list">
      {availability.data.data.filter((slot) => slot.publicId !== item.slotPublicId).map((slot) =>
        <button type="button" key={slot.publicId} disabled={busy || reason.trim().length < 3}
          onClick={() => void submit(slot)}>{slot.serviceDateLocal} · {slot.startTimeLocal} · {slot.doctor.name} · {slot.room.name}</button>)}
      {!availability.data.data.some((slot) => slot.publicId !== item.slotPublicId) && <p>Không có slot phù hợp.</p>}
    </div>}
    {Boolean(error) && <div className="form-error" role="alert">{message(error)}</div>}
  </section>
}

function AppointmentCard({ item, now, canManageReception, canIssueReceptionNumber, onDone, onRescheduled }: {
  item: Appointment; now: number; canManageReception: boolean; canIssueReceptionNumber: boolean;
  onDone: () => void; onRescheduled: (newDate: string) => void
}) {
  const [error, setError] = useState<unknown>(null); const [busy, setBusy] = useState(false)
  const [rescheduling, setRescheduling] = useState(false)
  const { user } = useAuth()
  useEffect(() => {
    // After a reload, reopen a move whose result is unknown, or forget it when this appointment shows it succeeded.
    const scope = rescheduleScope(user?.publicId, item.publicId)
    void bookingAttempts.load(scope).then((attempt) => {
      if (!attempt) return
      if (findBookedAppointment(attempt.request, [item])) return bookingAttempts.clear(scope)
      setRescheduling(true)
    }).catch(() => undefined)
  }, [user?.publicId, item])
  const run = async (action: () => Promise<unknown>) => { setBusy(true); setError(null); try { await action(); onDone() } catch (cause) { setError(cause) } finally { setBusy(false) } }
  const cancel = () => { const reason = window.prompt('Lý do hủy lịch (tối thiểu 3 ký tự):'); if (reason?.trim() && reason.trim().length >= 3)
    void run(() => apiClient.appointmentAdmin.cancel(item.publicId, { reason: reason.trim() })) }
  return <article className="appointment-card"><div className="catalog-card-heading"><div><span className={`status status-${item.status.toLowerCase()}`}>{canMarkAppointmentNoShow(item, now) ? 'Quá giờ · chờ đối soát' : statuses.find(([value]) => value === item.status)?.[1]}</span>
    <h3>{item.serviceDateLocal.split('-').reverse().join('/')} · {item.startTimeLocal} · {item.patient.fullName}</h3><p>{item.code} · {item.patient.code} · {item.service.name}</p></div>
    <strong>{item.doctor.fullName}</strong></div>
    <p>{item.roomName}{item.chiefComplaint ? ` · ${item.chiefComplaint}` : ''}</p>
    {item.holdExpiresAtUtc && <p className="appointment-warning">Giữ chỗ đến {new Date(item.holdExpiresAtUtc).toLocaleString('vi-VN')}</p>}
    <div className="appointment-actions">
      {(['CONFIRMED', 'CHECKED_IN', 'IN_PROGRESS', 'COMPLETED'] as AppointmentStatus[]).includes(item.status)
        && <button className="secondary" type="button"
          onClick={() => openPrintDocument(appointmentPrintDocument(item))}>In phiếu hẹn</button>}
      {canIssueReceptionNumber && item.status === 'CONFIRMED' && item.serviceDateLocal === today()
        && <Link className="secondary workflow-link" to={workflowUrl('/reception/issue', {
          branchId: item.branch.publicId, appointmentId: item.publicId,
        })}>Mở tại Phát số</Link>}
      {canManageReception && (['CHECKED_IN', 'IN_PROGRESS'] as AppointmentStatus[]).includes(item.status)
        && <Link className="secondary workflow-link" to={workflowUrl('/reception', {
          branchId: item.branch.publicId, appointmentId: item.publicId, patientId: item.patient.publicId,
        })}>Mở tại tiếp nhận</Link>}
      {item.status === 'PENDING' && <button disabled={busy} type="button" onClick={() => void run(() => apiClient.appointmentAdmin.confirm(item.publicId))}>Xác nhận</button>}
      {(['PENDING', 'CONFIRMED'] as AppointmentStatus[]).includes(item.status) && <button type="button" className="secondary"
        disabled={busy} onClick={() => setRescheduling((value) => !value)}>{rescheduling ? 'Đóng đổi lịch' : 'Đổi lịch'}</button>}
      {(['PENDING', 'CONFIRMED'] as AppointmentStatus[]).includes(item.status) && <button disabled={busy} className="danger-button" type="button" onClick={cancel}>Hủy lịch</button>}
      {canMarkAppointmentNoShow(item, now) && <button disabled={busy} className="secondary" type="button"
        onClick={() => void run(() => apiClient.appointmentAdmin.noShow(item.publicId, { reason: 'Bệnh nhân không đến' }))}>Không đến</button>}
    </div>{rescheduling && <RescheduleEditor item={item}
      onDone={(newDate) => { setRescheduling(false); onRescheduled(newDate) }} />}
    {Boolean(error) && <div className="form-error">{message(error)}</div>}
  </article>
}
