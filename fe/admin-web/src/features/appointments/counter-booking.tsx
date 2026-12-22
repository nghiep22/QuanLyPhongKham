import { ApiClientError } from '@clinic/generated-api-client'
import type { Appointment, PatientSummary } from '@clinic/generated-api-types'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useEffect, useRef, useState } from 'react'
import { Link } from 'react-router-dom'
import { apiClient } from '../../shared/api/client'
import { appointmentPrintDocument, openPrintDocument } from '../../shared/printing'
import { workflowUrl } from '../../shared/workflow-url'
import { useAuth } from '../auth/auth-context'
import { BookingAttemptPanel } from './booking-attempt-panel'
import { useBookingAttempt } from './booking-attempts'
import { BookingPatientForm } from './booking-patient-form'

const today = () => {
  const value = new Date()
  return `${value.getFullYear()}-${String(value.getMonth() + 1).padStart(2, '0')}-${String(value.getDate()).padStart(2, '0')}`
}

function message(error: unknown) {
  if (error instanceof ApiClientError) {
    if (error.code === 'SLOT_CONFLICT') return 'Giờ này vừa được đặt hoặc bệnh nhân có lịch trùng. Hãy chọn giờ khác.'
    if (error.status === 403) return 'Bạn không có quyền đặt lịch tại chi nhánh này.'
    return error.message
  }
  return error instanceof Error ? error.message : 'Không thể kết nối hệ thống.'
}

export function CounterBooking({ branchId, initialDate, initialPatientId, startOpen, canIssueReceptionNumber, onBooked }: {
  branchId: string; initialDate: string; initialPatientId: string; startOpen: boolean;
  canIssueReceptionNumber: boolean; onBooked: (date: string) => void
}) {
  const client = useQueryClient()
  const { user } = useAuth()
  const [openChoice, setOpen] = useState(startOpen || Boolean(initialPatientId))
  const [patientQuery, setPatientQuery] = useState('')
  const [searchTerm, setSearchTerm] = useState('')
  const [patientChoice, setPatientChoice] = useState<PatientSummary | null | undefined>(undefined)
  const [step, setStep] = useState<1 | 2 | 3>(initialPatientId ? 2 : 1)
  const [newPatient, setNewPatient] = useState(false)
  const [date, setDate] = useState(initialDate >= today() ? initialDate : today())
  const [serviceId, setServiceId] = useState('')
  const [doctorId, setDoctorId] = useState('')
  const [slotId, setSlotId] = useState('')
  const [complaint, setComplaint] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const [created, setCreated] = useState<Appointment | null>(null)
  const submitting = useRef(false)
  const attempt = useBookingAttempt(`staff-${user?.publicId}-book-${branchId}`, branchId, (appointment) => {
    // A pending request alone keeps the form open after a reload; keep its outcome visible too.
    setOpen(true)
    setCreated(appointment)
    onBooked(appointment.serviceDateLocal)
  })
  const open = openChoice || Boolean(attempt.pending)

  useEffect(() => {
    const timer = window.setTimeout(() => setSearchTerm(patientQuery.trim()), 300)
    return () => window.clearTimeout(timer)
  }, [patientQuery])

  const linkedPatient = useQuery({ queryKey: ['counter-patient', branchId, initialPatientId],
    queryFn: () => apiClient.patients.get(initialPatientId, branchId), enabled: Boolean(initialPatientId) })
  const patient = patientChoice === undefined ? linkedPatient.data?.data ?? null : patientChoice
  const search = useQuery({ queryKey: ['counter-patient-search', branchId, searchTerm],
    queryFn: () => apiClient.patients.search({ branchPublicId: branchId, query: searchTerm }),
    enabled: open && !created && step === 1 && !newPatient && searchTerm.length >= 2 })
  const services = useQuery({ queryKey: ['counter-services', branchId], queryFn: () =>
    apiClient.publicCatalog.services({ branchPublicId: branchId }), enabled: open && Boolean(patient) })
  const selectedServiceId = serviceId || (services.data?.data.length === 1 ? services.data.data[0].publicId : '')
  const availability = useQuery({ queryKey: ['counter-availability', branchId, selectedServiceId, date],
    queryFn: () => apiClient.appointmentAdmin.availability(branchId, selectedServiceId, date),
    enabled: open && Boolean(patient && selectedServiceId && date && !created) })

  const slots = availability.data?.data ?? []
  const doctors = [...new Map(slots.map((slot) => [slot.doctor.publicId, slot.doctor.name])).entries()]
  const visibleSlots = doctorId ? slots.filter((slot) => slot.doctor.publicId === doctorId) : slots
  const selectedSlot = visibleSlots.find((slot) => slot.publicId === slotId && slot.serviceDateLocal === date
    && slot.service.publicId === selectedServiceId && slot.branch.publicId === branchId)
  const selectedService = services.data?.data.find((item) => item.publicId === selectedServiceId)
  const currentStep = patient ? step : 1
  const selectPatient = (selected: PatientSummary) => {
    setPatientChoice(selected); setPatientQuery(''); setSearchTerm(''); setSlotId(''); setError(null)
    setNewPatient(false); setStep(2)
  }
  const changeDate = (value: string) => {
    setDate(value); setDoctorId(''); setSlotId(''); setError(null)
  }

  const reset = () => {
    setPatientChoice(null); setPatientQuery(''); setSearchTerm(''); setServiceId(''); setDoctorId('')
    setSlotId(''); setComplaint(''); setCreated(null); setError(null)
    setStep(1); setNewPatient(false)
  }
  const book = async () => {
    if (submitting.current || !patient || !selectedSlot || !selectedServiceId || availability.isFetching || availability.error) return
    const body = { patientPublicId: patient.publicId, slotPublicId: selectedSlot.publicId,
      servicePublicId: selectedServiceId, bookingChannel: 'COUNTER' as const,
      ...(complaint.trim() ? { chiefComplaint: complaint.trim() } : {}) }
    submitting.current = true; setBusy(true); setError(null)
    try {
      await attempt.submit({ request: { type: 'book', body },
        summary: `Đặt lịch cho ${patient.fullName} · ${patient.code} · ${selectedSlot.serviceDateLocal} ${selectedSlot.startTimeLocal} · ${selectedSlot.doctor.name}`,
        lookup: { serviceDate: selectedSlot.serviceDateLocal, query: patient.code } })
    } catch (cause) {
      setError(cause)
      if (cause instanceof ApiClientError && cause.status === 409) {
        setSlotId(''); setDoctorId(''); setStep(2)
        void client.invalidateQueries({ queryKey: ['counter-availability', branchId, selectedServiceId, date] })
      }
    } finally { submitting.current = false; setBusy(false) }
  }

  return <section className="panel counter-booking" id="counter-booking">
    <div className="detail-heading"><div><span className="eyebrow">LỄ TÂN</span><h2>Đặt lịch hẹn</h2>
      <p>Chọn bệnh nhân → chọn giờ → xác nhận lịch hẹn.</p></div>
      <button type="button" className="secondary" disabled={busy || Boolean(attempt.pending)} onClick={() => {
        if (!open && !patient && !created) changeDate(initialDate >= today() ? initialDate : today())
        setOpen((value) => !value)
      }}>
        {open ? 'Thu gọn' : 'Đặt lịch mới'}</button></div>
    <div className="counter-flow" hidden={!open}>
      {created ? <div className="booking-success" role="status"><span className="eyebrow">ĐẶT LỊCH THÀNH CÔNG</span>
        <h3>{created.code} · {created.patient.fullName}</h3>
        <p>{created.serviceDateLocal} · {created.startTimeLocal}–{created.endTimeLocal} · {created.doctor.fullName}</p>
        <p>Bệnh nhân nhận số thứ tự tại quầy phát số khi đến khám.</p>
        <div className="action-row"><button type="button" onClick={() => openPrintDocument(appointmentPrintDocument(created))}>In phiếu hẹn</button>
          <button type="button" className="secondary" onClick={reset}>Đặt lịch cho người khác</button>
          {canIssueReceptionNumber && <Link className="secondary workflow-link" to={workflowUrl('/reception/issue', {
            branchId, appointmentId: created.publicId,
          })}>Mở màn hình phát số</Link>}</div>
      </div> : attempt.pending ? <BookingAttemptPanel attempt={attempt} message={message} error={error}
        setError={(cause) => { setError(cause); setOpen(true) }} /> : <>
        <nav className="workflow-steps" aria-label="Các bước đặt lịch">
          {(['Bệnh nhân', 'Giờ khám', 'Xác nhận'] as const).map((label, index) => <button type="button" key={label}
            className={currentStep === index + 1 ? 'workflow-step-current' : 'secondary'}
            aria-current={currentStep === index + 1 ? 'step' : undefined}
            disabled={busy || (index > 0 && (!patient || newPatient)) || (index === 2 && !selectedSlot)}
            onClick={() => { setStep((index + 1) as 1 | 2 | 3); setError(null) }}>
            <span>{index + 1}</span>{label}</button>)}
        </nav>
        {linkedPatient.isLoading && <p>Đang mở hồ sơ bệnh nhân…</p>}
        {patientChoice === undefined && linkedPatient.error && <div className="form-error" role="alert">{message(linkedPatient.error)}</div>}
        {patient && <div className="booking-selected-patient"><div><strong>{patient.fullName} · {patient.code}</strong>
          <span>Sinh ngày {patient.dateOfBirth} · {patient.phone ?? 'Chưa có số điện thoại'}</span></div>
          <button type="button" className="secondary" disabled={busy} onClick={() => setStep(1)}>Đổi bệnh nhân</button></div>}

        {currentStep === 1 && <div className="booking-stage">
          {newPatient ? <BookingPatientForm branchId={branchId} onSelect={selectPatient} onCancel={() => setNewPatient(false)} onBusyChange={setBusy} /> : <>
            <h3>Đặt lịch cho ai?</h3>
            <label>Tìm bệnh nhân<input autoFocus value={patientQuery} disabled={busy} maxLength={100}
              onChange={(event) => setPatientQuery(event.target.value)} placeholder="Mã bệnh nhân, họ tên hoặc số điện thoại" /></label>
            {patientQuery.trim().length < 2 && <p className="workflow-hint">Nhập ít nhất 2 ký tự, rồi chọn đúng người trong kết quả.</p>}
            {patientQuery.trim().length >= 2 && search.isFetching && <p role="status">Đang tìm bệnh nhân…</p>}
            {search.error && <div className="form-error" role="alert">{message(search.error)}</div>}
            {searchTerm.length >= 2 && patientQuery.trim() === searchTerm && !search.isFetching && search.data && <div className="booking-patient-results">
              {search.data.data.map((item) => <button type="button" key={item.publicId} disabled={busy}
                className={patient?.publicId === item.publicId ? 'selected-choice' : 'secondary'} onClick={() => selectPatient(item)}>
                <strong>{item.fullName} · {item.code}</strong><span>Sinh ngày {item.dateOfBirth} · {item.phone ?? 'Chưa có số điện thoại'}</span></button>)}
              {!search.data.data.length && <p>Không tìm thấy hồ sơ phù hợp.</p>}
            </div>}
            <div className="workflow-footer"><button type="button" className="secondary" onClick={() => setNewPatient(true)}>+ Tạo hồ sơ mới tại đây</button>
              {patient && <button type="button" onClick={() => setStep(2)}>Tiếp tục với {patient.fullName}</button>}</div>
          </>}
        </div>}

        {currentStep === 2 && patient && <div className="booking-stage"><h3>Chọn dịch vụ và giờ trống</h3>
          <div className="booking-fields"><label>Dịch vụ<select value={selectedServiceId} disabled={busy || services.isLoading}
            onChange={(event) => { setServiceId(event.target.value); setDoctorId(''); setSlotId(''); setError(null) }}>
            <option value="">Chọn dịch vụ</option>
            {services.data?.data.map((item) => <option key={item.publicId} value={item.publicId}>
              {item.name} · {item.code} · {item.durationMinutes} phút · {Number(item.price.amount).toLocaleString('vi-VN')} ₫</option>)}</select></label>
            <label>Ngày khám<input type="date" min={today()} value={date} disabled={busy}
              onChange={(event) => changeDate(event.target.value)} /></label>
            <label>Bác sĩ<select value={doctorId} disabled={busy || !slots.length}
              onChange={(event) => { setDoctorId(event.target.value); setSlotId('') }}>
              <option value="">Tất cả bác sĩ</option>
              {doctors.map(([id, name]) => <option key={id} value={id}>{name}</option>)}</select></label></div>
          <div className="booking-quick-dates"><button type="button" className="secondary" onClick={() => changeDate(today())}>Hôm nay</button>
            <button type="button" className="secondary" onClick={() => {
              const tomorrow = new Date(); tomorrow.setDate(tomorrow.getDate() + 1)
              changeDate(`${tomorrow.getFullYear()}-${String(tomorrow.getMonth() + 1).padStart(2, '0')}-${String(tomorrow.getDate()).padStart(2, '0')}`)
            }}>Ngày mai</button><span>Chọn một giờ để sang bước xác nhận.</span></div>
          {services.error && <div className="form-error" role="alert">{message(services.error)}</div>}
          {!services.isLoading && !services.error && services.data && !services.data.data.length
            && <p className="empty-column">Chi nhánh này chưa có dịch vụ nhận đặt lịch.</p>}
          {selectedServiceId && availability.isFetching && <p role="status">Đang tải giờ trống…</p>}
          {selectedServiceId && availability.error && <div className="form-error" role="alert">{message(availability.error)}
            <button type="button" className="secondary" onClick={() => void availability.refetch()}>Thử lại</button></div>}
          {selectedServiceId && !availability.isFetching && !availability.error && availability.data && <>
            {(['Buổi sáng', 'Buổi chiều'] as const).map((period, index) => {
              const options = visibleSlots.filter((slot) => index === 0 ? slot.startTimeLocal < '12:00' : slot.startTimeLocal >= '12:00')
              return options.length ? <div className="booking-slots" key={period}><h4>{period}</h4>
                <div className="choice-list">{options.map((slot) => <button type="button" key={slot.publicId}
                  disabled={busy} aria-pressed={slotId === slot.publicId}
                  className={slotId === slot.publicId ? 'selected-choice' : 'secondary'}
                  onClick={() => { setSlotId(slot.publicId); setError(null); setStep(3) }}>
                  <strong>{slot.startTimeLocal}</strong><span>{slot.doctor.name} · {slot.room.name}</span></button>)}</div></div> : null
            })}
            {!visibleSlots.length && <p className="empty-column">Không có giờ trống phù hợp. Hãy chọn ngày hoặc bác sĩ khác.</p>}
          </>}
          <div className="workflow-footer"><button type="button" className="secondary" onClick={() => setStep(1)}>Quay lại bệnh nhân</button></div>
        </div>}

        {currentStep === 3 && patient && <div className="booking-stage"><h3>Kiểm tra lịch hẹn</h3>
          {selectedSlot ? <>
          <div className="booking-review"><strong>{patient.fullName} · {patient.code}</strong>
            <span>{selectedService?.name} · {selectedService ? Number(selectedService.price.amount).toLocaleString('vi-VN') : ''} ₫</span>
            <span>{selectedSlot.serviceDateLocal} · {selectedSlot.startTimeLocal}–{selectedSlot.endTimeLocal}</span>
            <span>{selectedSlot.doctor.name} · {selectedSlot.room.name}</span></div>
          <label>Lý do khám (không bắt buộc)<input maxLength={1000} value={complaint} disabled={busy}
            onChange={(event) => setComplaint(event.target.value)} /></label>
          </> : <p className="form-error" role="alert">Giờ đã chọn không còn trong danh sách giờ trống. Hãy chọn lại.</p>}
          {availability.error && <p className="form-error" role="alert">Chưa kiểm tra được giờ trống. Quay lại chọn giờ và thử tải lại.</p>}
          <div className="workflow-footer"><button type="button" className="secondary" disabled={busy} onClick={() => setStep(2)}>Đổi giờ khám</button>
            <button type="button" disabled={busy || !selectedSlot || availability.isFetching || Boolean(availability.error)} onClick={() => void book()}>
              {busy ? 'Đang xác nhận…' : 'Xác nhận đặt lịch'}</button></div>
        </div>}
        {Boolean(error) && <div className="form-error" role="alert">{message(error)}</div>}
      </>}
    </div>
  </section>
}
