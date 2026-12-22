import { ApiClientError } from '@clinic/generated-api-client'
import type { DoctorWorkingSchedule } from '@clinic/generated-api-types'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useState } from 'react'
import { apiClient } from '../../shared/api/client'
import { CollapsiblePanel } from '../../shared/ui/collapsible-panel'

const weekdays = ['', 'Thứ Hai', 'Thứ Ba', 'Thứ Tư', 'Thứ Năm', 'Thứ Sáu', 'Thứ Bảy', 'Chủ nhật']
const labels = {
  PROPOSED: 'Chờ bạn xác nhận', DOCTOR_CONFIRMED: 'Đã xác nhận, chờ admin công bố',
  REJECTED: 'Đã từ chối', PUBLISHED: 'Đã công bố',
} as const
const timeOffLabels = { PENDING: 'Chờ admin duyệt', APPROVED: 'Đã duyệt',
  REJECTED: 'Đã từ chối', CANCELLED: 'Đã hủy' } as const

function localDate(date: Date) {
  return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`
}

function timeMinutes(time: string) {
  const [hours, minutes] = time.slice(0, 5).split(':').map(Number)
  return hours * 60 + minutes
}

function suggestedStartTime(schedule: DoctorWorkingSchedule, date: string) {
  const start = schedule.localStartTime.slice(0, 5)
  const now = new Date()
  if (date !== localDate(now)) return start
  const minutes = Math.max(timeMinutes(start), now.getHours() * 60 + now.getMinutes() + 5)
  return `${String(Math.floor(minutes / 60)).padStart(2, '0')}:${String(minutes % 60).padStart(2, '0')}`
}

function nextShiftDate(schedule: DoctorWorkingSchedule) {
  const now = new Date()
  const today = localDate(now)
  const firstDate = schedule.effectiveFrom > today ? schedule.effectiveFrom : today
  const candidate = new Date(`${firstDate}T12:00:00`)
  const currentMinutes = now.getHours() * 60 + now.getMinutes()
  for (let day = 0; day < 8; day++) {
    const date = localDate(candidate)
    const weekdayIso = ((candidate.getDay() + 6) % 7) + 1
    if (weekdayIso === schedule.weekdayIso && (!schedule.effectiveTo || date <= schedule.effectiveTo)
      && (date !== today || timeMinutes(schedule.localEndTime) > currentMinutes + 5)) return date
    candidate.setDate(candidate.getDate() + 1)
  }
  return ''
}

function dateMatchesShift(date: string, schedule: DoctorWorkingSchedule) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || date < schedule.effectiveFrom
    || (schedule.effectiveTo && date > schedule.effectiveTo)) return false
  const selected = new Date(`${date}T12:00:00`)
  return !Number.isNaN(selected.getTime()) && ((selected.getDay() + 6) % 7) + 1 === schedule.weekdayIso
}

function errorMessage(error: unknown) {
  if (error instanceof ApiClientError) return error.message
  return 'Không thể kết nối hệ thống.'
}

function ScheduleDecision({ schedule }: { schedule: DoctorWorkingSchedule }) {
  const client = useQueryClient()
  const [reason, setReason] = useState('')
  const [timeOffOpen, setTimeOffOpen] = useState(false)
  const [serviceDate, setServiceDate] = useState(() => nextShiftDate(schedule))
  const [startTime, setStartTime] = useState(() => suggestedStartTime(schedule, nextShiftDate(schedule)))
  const [endTime, setEndTime] = useState(schedule.localEndTime.slice(0, 5))
  const [timeOffReason, setTimeOffReason] = useState('')
  const [timeOffNotice, setTimeOffNotice] = useState('')
  const confirm = useMutation({ mutationFn: () => apiClient.scheduling.confirm(schedule.publicId),
    onSuccess: () => void client.invalidateQueries({ queryKey: ['doctor-schedules'] }) })
  const reject = useMutation({ mutationFn: () => apiClient.scheduling.reject(schedule.publicId, reason.trim()),
    onSuccess: () => { setReason(''); void client.invalidateQueries({ queryKey: ['doctor-schedules'] }) } })
  const requestTimeOff = useMutation({ mutationFn: () => apiClient.scheduling.requestTimeOff({
    branchPublicId: schedule.branchPublicId, serviceDate, localStartTime: startTime,
    localEndTime: endTime, reason: timeOffReason.trim(),
  }), onSuccess: () => {
    setTimeOffOpen(false); setTimeOffReason(''); setTimeOffNotice('Đã gửi yêu cầu báo bận cho Admin duyệt.')
    void client.invalidateQueries({ queryKey: ['doctor-time-off'] })
  } })
  const busy = confirm.isPending || reject.isPending
  const nextDate = nextShiftDate(schedule)
  const validDate = dateMatchesShift(serviceDate, schedule)
  const validTime = startTime >= schedule.localStartTime.slice(0, 5)
    && endTime <= schedule.localEndTime.slice(0, 5) && startTime < endTime
    && (serviceDate !== localDate(new Date()) || timeMinutes(startTime) > new Date().getHours() * 60 + new Date().getMinutes())

  return <article className="panel schedule-card">
    <div className="catalog-card-heading doctor-schedule-heading"><div>
      <span className="status status-active">{labels[schedule.workflowStatus]}</span>
      <h2>{weekdays[schedule.weekdayIso]} · {schedule.localStartTime}–{schedule.localEndTime}</h2>
      <p>{schedule.branchName} · {schedule.roomName} · {schedule.slotDurationMinutes} phút/lượt</p>
    </div>{schedule.workflowStatus === 'PUBLISHED' && <button type="button" className="secondary doctor-time-off-toggle"
      disabled={!nextDate && !timeOffOpen} aria-expanded={timeOffOpen}
      title={!nextDate && !timeOffOpen ? 'Ca này không còn thời gian sắp tới để báo bận' : undefined}
      onClick={() => {
        requestTimeOff.reset(); setTimeOffNotice('')
        if (!timeOffOpen) {
          setServiceDate(nextDate); setStartTime(suggestedStartTime(schedule, nextDate))
          setEndTime(schedule.localEndTime.slice(0, 5)); setTimeOffReason('')
        }
        setTimeOffOpen(!timeOffOpen)
      }}>{timeOffOpen ? 'Đóng báo bận' : 'Báo bận'}</button>}</div>
    <p>Hiệu lực {schedule.effectiveFrom}{schedule.effectiveTo ? ` → ${schedule.effectiveTo}` : ' trở đi'}</p>
    {schedule.breaks.map((item, index) => <small key={`${item.localStartTime}-${index}`}>
      Nghỉ {item.localStartTime}–{item.localEndTime} {item.breakName}</small>)}
    {schedule.decisionNote && <p>Lý do đã gửi: {schedule.decisionNote}</p>}
    {schedule.workflowStatus === 'PROPOSED' && <div className="schedule-decision">
      <button type="button" disabled={busy} onClick={() => confirm.mutate()}>
        {confirm.isPending ? 'Đang xác nhận…' : 'Xác nhận ca'}</button>
      <label>Lý do nếu không thể nhận ca
        <input maxLength={500} value={reason} onChange={(event) => setReason(event.target.value)}
          placeholder="Ví dụ: trùng lịch trực bệnh viện" /></label>
      <button type="button" disabled={busy || reason.trim().length < 3} onClick={() => reject.mutate()}>
        {reject.isPending ? 'Đang gửi…' : 'Từ chối ca'}</button>
    </div>}
    {schedule.workflowStatus === 'PUBLISHED' && timeOffOpen && <form className="doctor-time-off-form"
      onSubmit={(event) => { event.preventDefault(); if (validDate && validTime && timeOffReason.trim().length >= 3) requestTimeOff.mutate() }}>
      <strong>Báo bận cho ca này</strong>
      <p>Chọn đúng ngày và khoảng giờ trong ca. Lịch đã đặt cần được xử lý trước khi Admin duyệt.</p>
      <div className="doctor-time-off-fields">
        <label>Ngày<input type="date" required value={serviceDate} min={schedule.effectiveFrom}
          max={schedule.effectiveTo ?? undefined} onChange={(event) => setServiceDate(event.target.value)} /></label>
        <label>Bận từ<input type="time" required value={startTime} min={schedule.localStartTime.slice(0, 5)}
          max={schedule.localEndTime.slice(0, 5)} onChange={(event) => setStartTime(event.target.value)} /></label>
        <label>Đến<input type="time" required value={endTime} min={schedule.localStartTime.slice(0, 5)}
          max={schedule.localEndTime.slice(0, 5)} onChange={(event) => setEndTime(event.target.value)} /></label>
      </div>
      {serviceDate && !validDate && <p className="form-error">Ngày báo bận phải thuộc đúng thứ và thời gian hiệu lực của ca.</p>}
      <label>Lý do<input maxLength={500} required minLength={3} value={timeOffReason}
        onChange={(event) => setTimeOffReason(event.target.value)} placeholder="Ví dụ: bệnh viện đổi lịch trực" /></label>
      <button type="submit" disabled={requestTimeOff.isPending || !validDate || !validTime || timeOffReason.trim().length < 3}>
        {requestTimeOff.isPending ? 'Đang gửi…' : 'Gửi yêu cầu báo bận'}</button>
      {requestTimeOff.error && <div className="form-error" role="alert">{errorMessage(requestTimeOff.error)}</div>}
    </form>}
    {timeOffNotice && <div className="form-success" role="status">{timeOffNotice}</div>}
    {(confirm.error || reject.error) && <div className="form-error" role="alert">
      {errorMessage(confirm.error || reject.error)}</div>}
  </article>
}

export function DoctorSchedulesPage() {
  const schedules = useQuery({ queryKey: ['doctor-schedules'], queryFn: () => apiClient.scheduling.mine() })
  const timeOff = useQuery({ queryKey: ['doctor-time-off'], queryFn: () => apiClient.scheduling.timeOff() })
  const client = useQueryClient()
  const cancel = useMutation({ mutationFn: (id: string) => apiClient.scheduling.cancelTimeOff(id),
    onSuccess: () => void client.invalidateQueries({ queryKey: ['doctor-time-off'] }) })
  return <>
    <header><div><span className="eyebrow">LỊCH BÁC SĨ</span><h1>Lịch của tôi</h1>
      <p>Xác nhận ca được đề xuất hoặc báo bận ngay trên ca đã công bố.</p></div></header>
    {schedules.isLoading ? <div className="page-state">Đang tải lịch…</div>
      : schedules.error ? <div className="page-state error-state">{errorMessage(schedules.error)}</div>
        : schedules.data?.data.length ? <CollapsiblePanel title="Ca làm việc của tôi" detail={`${schedules.data.data.length} ca`} scrollable>
          {schedules.data.data.map((schedule) => <ScheduleDecision key={schedule.publicId} schedule={schedule} />)}
        </CollapsiblePanel> : <div className="page-state panel">Chưa có ca làm việc nào được đề xuất.</div>}
    <CollapsiblePanel title="Yêu cầu báo bận" detail={`${timeOff.data?.data.length ?? 0} yêu cầu`} defaultOpen={false} scrollable>
      {timeOff.isLoading ? <div className="page-state">Đang tải yêu cầu…</div>
        : timeOff.error ? <div className="page-state error-state">{errorMessage(timeOff.error)}</div>
          : timeOff.data?.data.length ? timeOff.data.data.map((item) => <article className="panel schedule-card" key={item.publicId}>
            <h3>{item.serviceDate} · {item.localStartTime}–{item.localEndTime}</h3>
            <p>{item.branchName} · {item.reason}</p><strong>{timeOffLabels[item.status]}</strong>
            {item.decisionNote && <p>Phản hồi admin: {item.decisionNote}</p>}
            {item.status === 'PENDING' && <button type="button" disabled={cancel.isPending}
              onClick={() => cancel.mutate(item.publicId)}>Hủy yêu cầu</button>}
          </article>) : <div className="page-state panel">Chưa có yêu cầu báo bận.</div>}
      {cancel.error && <div className="form-error" role="alert">{errorMessage(cancel.error)}</div>}
    </CollapsiblePanel>
  </>
}
