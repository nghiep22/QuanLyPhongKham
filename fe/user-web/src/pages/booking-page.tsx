import type { Appointment, AvailabilitySlot, PatientAccessLink, PublicBranch, PublicService } from '@clinic/generated-api-types'
import { appointmentStatusLabels, canChangeAppointment, findBookedAppointment, isUpcomingAppointment, patientAppointmentStatus,
  type BookingAttempt, type BookingRequest } from '@clinic/patient-appointments'
import { useQueryClient } from '@tanstack/react-query'
import { useEffect, useRef, useState } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { api, dateTime, errorMessage, localDate, money } from '../api'
import { useAuth } from '../auth'
import { bookingAttempts, sendBooking } from '../booking-attempts'
import { Icon } from '../ui-icon'
import { useAppointmentClock } from '../use-appointment-clock'
import { useDoctors } from './catalog'

const changeUnavailable = 'Lịch không còn tự đổi hoặc hủy được. Hãy tải lại danh sách hoặc liên hệ phòng khám.'
type SearchWindow = { from: string; to: string }
type ServiceCatalog = { branchId: string; services: PublicService[] }
type Feedback = { section: 'search' | 'slots' | 'appointments' | 'attempt'; kind: 'error' | 'success'; message: string }
const bookingDateLabel = new Intl.DateTimeFormat('vi-VN', {
  weekday: 'long', day: 'numeric', month: 'long', timeZone: 'UTC',
})
function validDate(date: string) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date)) return false
  const value = new Date(`${date}T00:00:00.000Z`)
  return !Number.isNaN(value.valueOf()) && value.toISOString().slice(0, 10) === date
}
function addDays(date: string, days: number) {
  const value = new Date(`${date}T00:00:00.000Z`)
  value.setUTCDate(value.getUTCDate() + days)
  return value.toISOString().slice(0, 10)
}
const formatServiceDate = (date: string) => {
  const [year, month, day] = date.split('-')
  return `${day}/${month}/${year}`
}
export function BookingPage() {
  const [params] = useSearchParams(); const queries = useQueryClient()
  const [profiles, setProfiles] = useState<PatientAccessLink[]>([]); const [branches, setBranches] = useState<PublicBranch[]>([])
  const [serviceCatalog, setServiceCatalog] = useState<ServiceCatalog | null>(null)
  const [appointments, setAppointments] = useState<Appointment[]>([])
  const [slots, setSlots] = useState<AvailabilitySlot[]>([]); const [searchWindow, setSearchWindow] = useState<SearchWindow | null>(null)
  const [profileId, setProfileId] = useState('')
  const [branchId, setBranchId] = useState(params.get('branch') ?? ''); const [serviceId, setServiceId] = useState(params.get('service') ?? '')
  const [doctorId, setDoctorId] = useState(params.get('doctor') ?? ''); const [date, setDate] = useState(localDate(1))
  const [complaint, setComplaint] = useState(''); const [rescheduling, setRescheduling] = useState<Appointment | null>(null)
  const [loading, setLoading] = useState(true); const [serviceLoading, setServiceLoading] = useState(false)
  const [serviceError, setServiceError] = useState(''); const [serviceReload, setServiceReload] = useState(0)
  const [searching, setSearching] = useState(false); const [busy, setBusy] = useState(false)
  const [feedback, setFeedback] = useState<Feedback | null>(null)
  const [loadError, setLoadError] = useState('')
  const now = useAppointmentClock()
  const [appointmentView, setAppointmentView] = useState<'upcoming' | 'history'>('upcoming')
  const request = useRef(0); const serviceRequest = useRef(0); const loadRequest = useRef(0)
  const { user } = useAuth(); const attemptScope = `patient-${user?.publicId}`
  const [pending, setPending] = useState<BookingAttempt | null>(null); const [reconciled, setReconciled] = useState(false)
  const sending = useRef(false); const attemptPanel = useRef<HTMLElement>(null)
  const slotPanel = useRef<HTMLElement>(null)
  const doctors = useDoctors({ branchId, serviceId })
  const invalidateSlots = () => { request.current++; setSlots([]); setSearchWindow(null); setSearching(false) }
  const readAttempt = () => bookingAttempts.load(attemptScope).catch(() => null)
  const load = async () => { const current = ++loadRequest.current; setLoading(true); setLoadError('')
    try { if (!sending.current) setPending(await readAttempt())
      const [access, locations, visits] = await Promise.all([api.patientAccess.get(), api.publicCatalog.branches(), api.appointments.list()])
      if (current !== loadRequest.current) return false
      const attempt = sending.current ? null : await readAttempt()
      const booked = attempt && findBookedAppointment(attempt.request, visits.data)
      if (booked) {
        await bookingAttempts.clear(attemptScope)
        setPending(null); setReconciled(false); setRescheduling(null); invalidateSlots()
        setFeedback({ section: 'slots', kind: 'success', message: `Yêu cầu trước đã thành công: lịch ${booked.code}, ${formatServiceDate(booked.serviceDateLocal)} lúc ${booked.startTimeLocal.slice(0, 5)}.` })
      }
      const allowed = access.data.links.filter((link) => link.bookingAllowed)
      setProfiles(allowed); setBranches(locations.data); setAppointments(visits.data)
      setProfileId((current) => allowed.some((link) => link.patient.publicId === current) ? current : allowed[0]?.patient.publicId ?? '')
      setBranchId((current) => rescheduling?.branch.publicId
        ?? (locations.data.some((item) => item.publicId === current) ? current : locations.data[0]?.publicId ?? ''))
      await queries.invalidateQueries({ queryKey: ['user', 'appointments'] })
      return true
    } catch (cause) { if (current === loadRequest.current) setLoadError(errorMessage(cause)); return false }
    finally { if (current === loadRequest.current) setLoading(false) } }
  useEffect(() => { void load(); return () => { loadRequest.current++ } }, []) // initial list and user-scoped access
  useEffect(() => { if (pending) attemptPanel.current?.scrollIntoView({ block: 'nearest' }) }, [pending?.key])
  useEffect(() => { if (!branchId) return
    let active = true; const current = ++serviceRequest.current
    invalidateSlots(); setServiceCatalog(null); setServiceError(''); setServiceLoading(true)
    void api.publicCatalog.services({ branchPublicId: branchId }).then((response) => {
      if (!active || current !== serviceRequest.current) return
      setServiceCatalog({ branchId, services: response.data })
      setServiceId((value) => value || response.data[0]?.publicId || '')
    }).catch((cause) => { if (active) setServiceError(errorMessage(cause)) }).finally(() => { if (active) setServiceLoading(false) })
    return () => { active = false }
  }, [branchId, serviceReload])
  useEffect(() => {
    if (doctorId && doctors.data && !doctors.data.some((item) => item.publicId === doctorId)) {
      setDoctorId(''); invalidateSlots()
    }
  }, [doctorId, doctors.data])
  const services = serviceCatalog?.branchId === branchId ? serviceCatalog.services : []
  const selectedService = services.find((item) => item.publicId === serviceId)
  const bookingDoctorId = selectedService?.type === 'CONSULTATION' ? doctorId : ''
  const canChange = (item: Appointment, timestamp: number) => canChangeAppointment(item,
    branches.find((branch) => branch.publicId === item.branch.publicId)?.cancellationDeadlineMinutes, timestamp)
  const reschedulingAppointment = appointments.find((item) => item.publicId === rescheduling?.publicId)
  const canSearchSlots = Boolean(selectedService && branches.some((branch) => branch.publicId === branchId))
    && (!rescheduling || rescheduling.branch.publicId === branchId)
  const findSlots = async (days: 1 | 7) => {
    if (!canSearchSlots || !validDate(date) || date < localDate()) {
      setFeedback({ section: 'search', kind: 'error', message: 'Chọn chi nhánh, dịch vụ và ngày khám hợp lệ.' }); return
    }
    if (rescheduling && (!reschedulingAppointment || !canChange(reschedulingAppointment, Date.now()))) {
      setFeedback({ section: 'search', kind: 'error', message: changeUnavailable }); return
    }
    const current = ++request.current; const range = { from: date, to: addDays(date, days - 1) }
    setSlots([]); setSearchWindow(null); setSearching(true); setFeedback(null)
    try { const response = await api.publicCatalog.availability({ branchPublicId: branchId, servicePublicId: serviceId,
      ...(bookingDoctorId ? { doctorPublicId: bookingDoctorId } : {}), fromDate: range.from, toDate: range.to })
      if (current === request.current) {
        setSlots(response.data)
        setSearchWindow(range)
        if (window.matchMedia('(max-width: 800px)').matches) {
          slotPanel.current?.scrollIntoView({ block: 'start' })
        }
      } }
    catch (cause) { if (current === request.current) setFeedback({ section: 'search', kind: 'error', message: errorMessage(cause) }) }
    finally { if (current === request.current) setSearching(false) } }
  const chooseSlot = async (slot: AvailabilitySlot) => {
    if (busy || pending) return
    if (!canSearchSlots || !searchWindow || !slots.some((item) => item.publicId === slot.publicId) || slot.branch.publicId !== branchId
      || slot.service.publicId !== serviceId || slot.serviceDateLocal < searchWindow.from
      || slot.serviceDateLocal > searchWindow.to || (bookingDoctorId && slot.doctor.publicId !== bookingDoctorId)) {
      setFeedback({ section: 'slots', kind: 'error', message: 'Khung giờ không còn khớp lựa chọn hiện tại. Hãy tìm lại.' }); return
    }
    if (!rescheduling && !profiles.some((link) => link.patient.publicId === profileId && link.bookingAllowed)) {
      setFeedback({ section: 'slots', kind: 'error', message: 'Hãy chọn hồ sơ được phép đặt lịch.' }); return
    }
    if (rescheduling && (!reschedulingAppointment || !canChange(reschedulingAppointment, Date.now()))) {
      setFeedback({ section: 'slots', kind: 'error', message: changeUnavailable }); return
    }
    const request: BookingRequest = rescheduling ? { type: 'reschedule', appointmentPublicId: rescheduling.publicId,
      body: { newSlotPublicId: slot.publicId, newServicePublicId: serviceId, reason: 'Bệnh nhân chủ động đổi lịch trên web' } }
      : { type: 'book', body: { patientPublicId: profileId, slotPublicId: slot.publicId, servicePublicId: serviceId,
        ...(complaint.trim() ? { chiefComplaint: complaint.trim() } : {}) } }
    const subject = rescheduling ? `Đổi lịch ${rescheduling.code} sang`
      : `Đặt lịch cho ${profiles.find((link) => link.patient.publicId === profileId)?.patient.fullName},`
    await submitBooking({ request,
      summary: `${subject} ${formatServiceDate(slot.serviceDateLocal)} lúc ${slot.startTimeLocal.slice(0, 5)} · ${slot.service.name}` })
  }
  const submitBooking = async (draft: Omit<BookingAttempt, 'key'> & { key?: string }) => {
    if (sending.current) return
    sending.current = true; setBusy(true); setFeedback(null); setReconciled(false)
    try { await bookingAttempts.submit(attemptScope, draft, sendBooking)
      sending.current = false; setPending(null); invalidateSlots(); setRescheduling(null); setComplaint('')
      setFeedback({ section: 'slots', kind: 'success', message: draft.request.type === 'reschedule' ? 'Đã đổi sang khung giờ mới.' : 'Đã giữ chỗ. Phòng khám sẽ xác nhận lịch hẹn.' })
      await load()
    } catch (cause) { const unresolved = await readAttempt(); setPending(unresolved)
      setFeedback({ section: unresolved ? 'attempt' : 'slots', kind: 'error', message: errorMessage(cause) }) }
    finally { sending.current = false; setBusy(false) } }
  const reconcile = async () => {
    setBusy(true); setFeedback(null); setReconciled(false)
    if (await load() && await readAttempt()) setReconciled(true)
    setBusy(false)
  }
  const discardAttempt = async () => {
    if (!window.confirm('Bỏ yêu cầu chưa rõ kết quả này để chọn lại lịch?')) return
    try { await bookingAttempts.clear(attemptScope); setPending(null); setReconciled(false); setFeedback(null); invalidateSlots() }
    catch (cause) { setFeedback({ section: 'attempt', kind: 'error', message: errorMessage(cause) }) }
  }
  const startReschedule = (item: Appointment) => {
    if (!canChange(item, Date.now())) { setFeedback({ section: 'appointments', kind: 'error', message: changeUnavailable }); return }
    setFeedback(null); setRescheduling(item); setBranchId(item.branch.publicId)
    setServiceId(item.service.publicId); setDoctorId('')
    const tomorrow = localDate(1)
    setDate(item.serviceDateLocal < tomorrow ? tomorrow : item.serviceDateLocal)
    invalidateSlots(); window.scrollTo({ top: 0 })
  }
  const cancel = async (item: Appointment) => {
    if (busy) return
    if (!canChange(item, Date.now())) { setFeedback({ section: 'appointments', kind: 'error', message: changeUnavailable }); return }
    if (!window.confirm(`Hủy lịch ${item.code} · ${item.service.name}?`)) return
    if (!canChange(item, Date.now())) { setFeedback({ section: 'appointments', kind: 'error', message: changeUnavailable }); return }
    setBusy(true); setFeedback(null)
    try { await api.appointments.cancel(item.publicId, { reason: 'Bệnh nhân chủ động hủy trên web' })
      setFeedback({ section: 'appointments', kind: 'success', message: `Đã hủy lịch ${item.code}.` }); await load() }
    catch (cause) { setFeedback({ section: 'appointments', kind: 'error', message: errorMessage(cause) }) } finally { setBusy(false) } }
  const today = localDate()
  const hasValidDate = validDate(date)
  const appointmentRows = appointments.map((item) => ({ item, status: patientAppointmentStatus(item, now) }))
  const upcomingCount = appointmentRows.filter(({ status }) => isUpcomingAppointment(status)).length
  const shownAppointments = appointmentRows.filter(({ status }) => isUpcomingAppointment(status) === (appointmentView === 'upcoming'))
    .sort((left, right) => (appointmentView === 'upcoming' ? 1 : -1)
      * (Date.parse(left.item.scheduledStartUtc) - Date.parse(right.item.scheduledStartUtc)))
  const slotsByDate = new Map<string, AvailabilitySlot[]>()
  for (const slot of [...slots].sort((left, right) => left.serviceDateLocal.localeCompare(right.serviceDateLocal)
    || left.startTimeLocal.localeCompare(right.startTimeLocal))) {
    const daySlots = slotsByDate.get(slot.serviceDateLocal)
    if (daySlots) daySlots.push(slot)
    else slotsByDate.set(slot.serviceDateLocal, [slot])
  }
  const showAppointments = !loadError || appointments.length > 0
  const feedbackMessage = feedback && <div className={feedback.kind} role={feedback.kind === 'error' ? 'alert' : 'status'}>{feedback.message}</div>

  return <main className="clinic-wrap booking-page">
    <header className="booking-hero">
      <div className="booking-hero-copy">
        <span className="eyebrow">ĐẶT LỊCH TRỰC TUYẾN</span>
        <h1>Đặt lịch khám</h1>
        <p>Chọn hồ sơ, dịch vụ và thời gian khám phù hợp với bạn.</p>
      </div>
      {showAppointments && <a className="booking-hero-link" href="#booking-appointments">
        <Icon name="records" size={18} /> Lịch của bạn
      </a>}
    </header>
    {loadError && <div className="error" role="alert">{loadError} <button className="inline-link" onClick={() => void load()}>Thử tải lại</button></div>}
    {pending && <section className="booking-surface booking-attempt" aria-labelledby="booking-attempt-title" ref={attemptPanel}>
      <h2 id="booking-attempt-title">Chưa rõ kết quả yêu cầu trước</h2>
      <p role="alert"><strong>{pending.summary}</strong></p>
      <p>Lịch có thể đã được ghi nhận dù bạn chưa nhận được phản hồi. Gửi lại sẽ không tạo lịch trùng.</p>
      {feedback?.section === 'attempt' && feedbackMessage}
      {reconciled && <p className="info-strip" role="status">Danh sách lịch vừa tải chưa có lịch này. Bạn có thể gửi lại, hoặc bỏ yêu cầu để chọn lịch khác.</p>}
      <div className="booking-search-actions">
        <button className="button" disabled={busy || loading} onClick={() => void submitBooking(pending)}>{busy ? 'Đang xử lý…' : 'Gửi lại yêu cầu này'}</button>
        <button className="button button-ghost" disabled={busy || loading} onClick={() => void reconcile()}>Tải lịch để đối chiếu</button>
        {reconciled && <button className="button button-danger" disabled={busy || loading} onClick={() => void discardAttempt()}>Bỏ yêu cầu này</button>}
      </div>
    </section>}
    {(!loadError || branches.length > 0 || appointments.length > 0) && <div className="booking-layout">
      <section className="booking-surface booking-form" aria-labelledby="booking-details">
        <div className="booking-section-head">
          <span className="booking-icon"><Icon name="records" /></span>
          <h2 id="booking-details">{rescheduling ? `Đổi lịch ${rescheduling.code}` : 'Thông tin đặt lịch'}</h2>
          {rescheduling && <button className="inline-link" onClick={() => { setRescheduling(null); invalidateSlots() }}>Thoát đổi lịch</button>}
        </div>
        {loading ? <div className="state" role="status">Đang tải dữ liệu…</div> : <div className="booking-fields">
          <div className="booking-field-row">
            {!rescheduling && <label>
              Hồ sơ đi khám
              <select value={profileId} disabled={busy} onChange={(event) => { setProfileId(event.target.value); invalidateSlots() }}>
                <option value="">Chọn hồ sơ</option>
                {profiles.map((link) => <option key={link.publicId} value={link.patient.publicId}>{link.patient.fullName} · {link.patient.code}</option>)}
              </select>
            </label>}
            <label>
              Chi nhánh
              <select value={rescheduling?.branch.publicId ?? branchId} disabled={busy || !!rescheduling}
                onChange={(event) => { setBranchId(event.target.value); setServiceId(''); setDoctorId(''); invalidateSlots() }}>
                <option value="">Chọn chi nhánh</option>
                {rescheduling && !branches.some((item) => item.publicId === rescheduling.branch.publicId)
                  && <option value={rescheduling.branch.publicId}>{rescheduling.branch.name}</option>}
                {branches.map((item) => <option key={item.publicId} value={item.publicId}>{item.name}</option>)}
              </select>
            </label>
          </div>
          {!profiles.length && !rescheduling && <div className="info-strip">
            Bạn cần hồ sơ đã xác minh để giữ chỗ. <Link to="/profiles">Liên kết hồ sơ</Link>
          </div>}
          {rescheduling && !branches.some((item) => item.publicId === rescheduling.branch.publicId)
            && <p className="hint" role="status">Liên hệ chi nhánh để được hỗ trợ đổi lịch.</p>}
          <div className="booking-field-row">
            <label>
              Dịch vụ
              <select value={selectedService?.publicId ?? ''} disabled={busy || serviceLoading || !!serviceError}
                aria-describedby={selectedService ? 'booking-service-details' : undefined}
                onChange={(event) => { setServiceId(event.target.value); setDoctorId(''); invalidateSlots() }}>
                <option value="">{serviceLoading ? 'Đang tải dịch vụ…' : 'Chọn dịch vụ'}</option>
                {services.map((item) => <option key={item.publicId} value={item.publicId}>{item.name} · {item.code}</option>)}
              </select>
            </label>
            {selectedService?.type === 'CONSULTATION' && <label>
              Bác sĩ <span className="booking-optional">(không bắt buộc)</span>
              <select value={doctorId} disabled={busy || !serviceId || doctors.isLoading}
                onChange={(event) => { setDoctorId(event.target.value); invalidateSlots() }}>
                <option value="">{doctors.isLoading ? 'Đang tải bác sĩ…' : 'Bất kỳ bác sĩ phù hợp'}</option>
                {doctors.data?.map((item) => <option key={item.publicId} value={item.publicId}>{item.fullName}</option>)}
              </select>
            </label>}
          </div>
          {selectedService && <p className="booking-service-details" id="booking-service-details">
            <span><Icon name="clock" size={16} /> {selectedService.durationMinutes} phút</span>
            <strong>{money(selectedService.price.amount)}</strong>
          </p>}
          {serviceError && <div className="error" role="alert">
            Không tải được dịch vụ. {serviceError} <button className="inline-link" onClick={() => setServiceReload((value) => value + 1)}>Thử lại</button>
          </div>}
          {serviceCatalog?.branchId === branchId && serviceId && !selectedService && <p className="hint" role="status">
            Dịch vụ đã chọn hiện không nhận đặt lịch tại chi nhánh này. Hãy chọn dịch vụ khác để tìm giờ.
          </p>}
          {selectedService?.type === 'CONSULTATION' && <>
            {doctors.isError && <div className="error" role="alert">
              Không tải được danh sách bác sĩ. Bạn vẫn có thể tìm lịch chung. <button className="inline-link" onClick={() => void doctors.refetch()}>Thử lại</button>
            </div>}
            {!doctors.isLoading && !doctors.isError && !doctors.data?.length
              && <p className="hint">Chưa có danh sách bác sĩ để chọn. Bạn vẫn có thể tìm lịch chung.</p>}
          </>}
          <div className="booking-field-row booking-date-row">
            <div>
              <label>
                Ngày bắt đầu tìm
                <input type="date" min={today} value={date} disabled={busy} aria-describedby={hasValidDate ? 'booking-date-label' : undefined}
                  onChange={(event) => { setDate(event.target.value); invalidateSlots() }} />
              </label>
              {hasValidDate && <p className="booking-date-label" id="booking-date-label">
                {bookingDateLabel.format(new Date(`${date}T00:00:00Z`))}
              </p>}
            </div>
            {!rescheduling && <label>
              Lý do khám <span className="booking-optional">(không bắt buộc)</span>
              <input value={complaint} maxLength={1000} disabled={busy} onChange={(event) => setComplaint(event.target.value)} placeholder="Mô tả ngắn gọn" />
            </label>}
          </div>
          <div className="booking-search-actions">
            <button className="button" disabled={!canSearchSlots || busy || searching || serviceLoading} onClick={() => void findSlots(1)}>
              <Icon name="search" size={18} /> Tìm trong ngày
            </button>
            <button className="button button-ghost" disabled={!canSearchSlots || busy || searching || serviceLoading} onClick={() => void findSlots(7)}>
              Tìm trong 7 ngày
            </button>
          </div>
          {feedback?.section === 'search' && feedbackMessage}
        </div>}
      </section>

      <section className="booking-surface booking-availability" aria-labelledby="booking-times" ref={slotPanel}>
        <div className="booking-section-head">
          <span className="booking-icon"><Icon name="clock" /></span>
          <h2 id="booking-times">Chọn khung giờ</h2>
          {searchWindow && <span className="booking-slot-count">{slots.length} khung giờ</span>}
        </div>
        {feedback?.section === 'slots' && feedbackMessage}
        {feedback?.section === 'slots' && feedback.kind === 'success' ? null
          : searching ? <div className="state booking-slot-state" role="status">Đang tìm lịch trống…</div>
          : slotsByDate.size > 0 ? <div className="booking-slot-days">
            {[...slotsByDate].map(([day, daySlots]) => <section className="booking-slot-day" key={day}>
              <h3><Icon name="calendar" size={16} /><time dateTime={day}>{formatServiceDate(day)}</time></h3>
              <ul>
                {daySlots.map((slot) => <li className="booking-slot" key={slot.publicId}>
                  <span className="booking-slot-time">{slot.startTimeLocal.slice(0, 5)}</span>
                  <div className="booking-slot-details" id={`booking-slot-${slot.publicId}`}>
                    <strong>{selectedService?.type === 'CONSULTATION' ? slot.doctor.name : slot.room.name}</strong>
                    <small>{selectedService?.type === 'CONSULTATION' ? `${slot.room.name} · ${slot.branch.name}` : slot.branch.name}</small>
                  </div>
                  <button className="button button-small" disabled={busy || Boolean(pending)} onClick={() => void chooseSlot(slot)}
                    aria-describedby={`booking-slot-${slot.publicId}`}
                    aria-label={`${rescheduling ? 'Chuyển lịch' : 'Giữ chỗ'} lúc ${slot.startTimeLocal.slice(0, 5)} ngày ${formatServiceDate(day)}`}>
                    {rescheduling ? 'Chuyển lịch' : 'Giữ chỗ'}
                  </button>
                </li>)}
              </ul>
            </section>)}
          </div>
          : <div className="booking-empty booking-slot-state" role="status">
            <span className="booking-empty-icon"><Icon name="calendar" size={26} /></span>
            <strong>{searchWindow ? 'Không có khung giờ trống' : 'Tìm khung giờ phù hợp'}</strong>
            <p>{searchWindow ? 'Thử đổi ngày hoặc dịch vụ để tìm lịch khác.' : 'Chọn ngày bắt đầu, sau đó tìm lịch trong ngày hoặc trong 7 ngày.'}</p>
          </div>}
        <aside className="booking-visit-note" aria-label="Khi đến phòng khám">
          <Icon name="shield" size={22} />
          <div>
            <strong>Khi đến phòng khám</strong>
            <p>Mang CCCD đến lễ tân để nhận số thứ tự. Khi được gọi, đến quầy để hoàn tất hồ sơ và thanh toán phí khám.</p>
          </div>
        </aside>
      </section>
    </div>}

    {showAppointments && <section className="booking-surface booking-appointments" id="booking-appointments" aria-labelledby="booking-appointments-title">
      <div className="booking-section-head">
        <span className="booking-icon"><Icon name="calendar" /></span>
        <h2 id="booking-appointments-title">Lịch của bạn</h2>
        <button className="booking-reload" disabled={loading} onClick={() => void load()}>
          <Icon name="refresh" size={17} /> {loading ? 'Đang tải…' : 'Tải lại'}
        </button>
      </div>
      <div className="appointment-filter" role="group" aria-label="Lọc lịch khám">
        <button type="button" className={appointmentView === 'upcoming' ? 'active' : ''} aria-pressed={appointmentView === 'upcoming'}
          onClick={() => setAppointmentView('upcoming')}>Sắp tới <span>{upcomingCount}</span></button>
        <button type="button" className={appointmentView === 'history' ? 'active' : ''} aria-pressed={appointmentView === 'history'}
          onClick={() => setAppointmentView('history')}>Lịch sử <span>{appointments.length - upcomingCount}</span></button>
      </div>
      {feedback?.section === 'appointments' && feedbackMessage}
      {loading && !appointments.length ? <div className="state" role="status">Đang tải lịch khám…</div>
        : shownAppointments.length ? <div className="appointment-grid">
          {shownAppointments.map(({ item, status }) => <article className="appointment-card" key={item.publicId}>
            <div className="appointment-head">
              <span className={`pill appointment-status status-${status.toLowerCase()}`}>{appointmentStatusLabels[status]}</span>
              <small>{item.code}</small>
            </div>
            <h3>{item.service.name}</h3>
            <strong className="appointment-date">
              <Icon name="calendar" size={17} /> {formatServiceDate(item.serviceDateLocal)} · {item.startTimeLocal.slice(0, 5)}–{item.endTimeLocal.slice(0, 5)}
            </strong>
            <p>{item.doctor.fullName} · {item.branch.name} · {item.roomName}</p>
            <p>Hồ sơ {item.patient.fullName}</p>
            {status === 'PENDING' && item.holdExpiresAtUtc && <p className="hint">Giữ chỗ đến {dateTime(item.holdExpiresAtUtc)}</p>}
            {canChange(item, now) ? <div className="appointment-actions">
              <button disabled={busy} className="button button-ghost" onClick={() => startReschedule(item)}>Đổi lịch</button>
              <button disabled={busy} className="button button-danger" onClick={() => void cancel(item)}>Hủy lịch</button>
            </div> : (status === 'PENDING' || status === 'CONFIRMED') && <p className="hint">Liên hệ phòng khám nếu bạn cần đổi hoặc hủy lịch.</p>}
          </article>)}
        </div>
        : <div className="booking-empty booking-appointments-empty">
          <Icon name="calendar" size={22} />
          <strong>{appointmentView === 'upcoming' ? 'Chưa có lịch khám sắp tới' : 'Chưa có lịch sử khám'}</strong>
        </div>}
    </section>}
  </main>
}
