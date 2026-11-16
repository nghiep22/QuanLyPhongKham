import { ApiClientError } from '@clinic/generated-api-client'
import type { CreateWorkingScheduleRequest, SchedulingData, UpdateWorkingScheduleRequest } from '@clinic/generated-api-types'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useState } from 'react'
import { Link } from 'react-router-dom'
import { apiClient } from '../../shared/api/client'
import { workflowUrl } from '../../shared/workflow-url'

const weekdays = ['', 'Thứ Hai', 'Thứ Ba', 'Thứ Tư', 'Thứ Năm', 'Thứ Sáu', 'Thứ Bảy', 'Chủ nhật']
const localDate = (value: Date) => `${value.getFullYear()}-${String(value.getMonth() + 1).padStart(2, '0')}-${String(value.getDate()).padStart(2, '0')}`
const today = () => localDate(new Date())
const plusDays = (days: number) => { const value = new Date(); value.setDate(value.getDate() + days); return localDate(value) }
function message(error: unknown) {
  if (!(error instanceof ApiClientError)) return error instanceof Error ? error.message : 'Không thể kết nối hệ thống.'
  if (error.code === 'SLOT_CONFLICT') return 'Ca làm việc chồng lịch bác sĩ hoặc phòng.'
  if (error.code === 'SCHEDULE_STATE_CONFLICT') return 'Trạng thái ca đã thay đổi. Vui lòng tải lại lịch.'
  if (error.code === 'SCHEDULE_HAS_SLOTS') return 'Ca đã sinh slot nên không thể sửa hoặc xóa, để giữ nguyên các lịch hẹn liên quan.'
  if (error.code === 'SCHEDULE_VALIDATION_ERROR') return 'Ngày, giờ, phòng hoặc khoảng nghỉ không hợp lệ.'
  if (error.code === 'TIME_OFF_APPOINTMENTS_CONFLICT') return 'Cần đổi hoặc hủy các lịch hẹn trùng ca trước khi duyệt nghỉ.'
  if (error.status === 403) return 'Bạn không có quyền quản lý lịch tại chi nhánh này.'
  return error.message
}

type ScheduleForm = Omit<CreateWorkingScheduleRequest, 'branchPublicId' | 'breaks'> & {
  breakStart: string; breakEnd: string; breakName: string
}
const empty: ScheduleForm = { doctorPublicId: '', roomPublicId: '', weekdayIso: 1, localStartTime: '08:00',
  localEndTime: '12:00', slotDurationMinutes: 30, effectiveFrom: today(), effectiveTo: null,
  bookingHorizonDays: null, breakStart: '', breakEnd: '', breakName: '' }

export function SchedulingPage() {
  const client = useQueryClient()
  const references = useQuery({ queryKey: ['catalog-reference'], queryFn: () => apiClient.catalog.references() })
  const [branchId, setBranchId] = useState('')
  const [form, setForm] = useState<ScheduleForm>(empty)
  const [error, setError] = useState<unknown>(null)
  const [showSchedules, setShowSchedules] = useState(false)
  const selectedBranchId = branchId || references.data?.data.branches.find((branch) => branch.code === 'MAIN')?.publicId
    || references.data?.data.branches[0]?.publicId || ''
  const scheduling = useQuery({ queryKey: ['scheduling', selectedBranchId], queryFn: () => apiClient.scheduling.get(selectedBranchId), enabled: Boolean(selectedBranchId) })
  const schedulingData = scheduling.data?.data
  const selectedDoctorId = form.doctorPublicId || schedulingData?.doctors[0]?.publicId || ''
  const selectedRoomId = form.roomPublicId || schedulingData?.rooms[0]?.publicId || ''
  const create = useMutation({ mutationFn: (body: CreateWorkingScheduleRequest) => apiClient.scheduling.create(body),
    onSuccess: () => { setForm(empty); setError(null); void client.invalidateQueries({ queryKey: ['scheduling', selectedBranchId] }) },
    onError: setError })
  const submit = (event: React.FormEvent) => {
    event.preventDefault(); setError(null)
    if (Boolean(form.breakStart) !== Boolean(form.breakEnd)) {
      setError(new Error('Nhập đủ giờ bắt đầu và kết thúc khoảng nghỉ, hoặc để trống cả hai.')); return
    }
    if (form.breakStart && (form.breakStart >= form.breakEnd
      || form.breakStart < form.localStartTime || form.breakEnd > form.localEndTime)) {
      setError(new Error('Khoảng nghỉ phải nằm trong giờ ca và có giờ bắt đầu trước giờ kết thúc.')); return
    }
    const body: CreateWorkingScheduleRequest = { branchPublicId: selectedBranchId, doctorPublicId: selectedDoctorId,
      roomPublicId: selectedRoomId, weekdayIso: form.weekdayIso, localStartTime: form.localStartTime,
      localEndTime: form.localEndTime, slotDurationMinutes: form.slotDurationMinutes,
      effectiveFrom: form.effectiveFrom, effectiveTo: form.effectiveTo || null,
      bookingHorizonDays: form.bookingHorizonDays || null,
      breaks: form.breakStart && form.breakEnd ? [{ localStartTime: form.breakStart, localEndTime: form.breakEnd,
        breakName: form.breakName || null }] : [] }
    create.mutate(body)
  }
  if (references.isLoading) return <div className="page-state">Đang tải phạm vi lịch…</div>
  if (references.error) return <div className="page-state error-state">{message(references.error)}</div>
  const data = schedulingData
  return <>
    <header><div><span className="eyebrow">LỊCH LÀM VIỆC</span><h1>Ca làm việc & slot khám</h1>
      <p>Đề xuất ca cho bác sĩ xác nhận, sau đó công bố và sinh slot khám.</p></div></header>
    <section className="panel schedule-toolbar"><label>Chi nhánh<select value={selectedBranchId} onChange={(event) => {
      setBranchId(event.target.value); setForm(empty) }}>
      {references.data?.data.branches.map((branch) => <option value={branch.publicId} key={branch.publicId}>{branch.name}</option>)}
    </select></label></section>
    {selectedBranchId && <TimeOffAdmin branchId={selectedBranchId} />}
    {selectedBranchId && <ScheduleDaySlots key={selectedBranchId} branchId={selectedBranchId} />}
    {scheduling.isLoading ? <div className="page-state">Đang tải ca làm việc…</div>
      : scheduling.error ? <div className="page-state error-state">{message(scheduling.error)}</div>
        : data && <div className="schedule-workspace">
          <form className="panel schedule-form" onSubmit={submit}><h2>Đề xuất ca làm việc</h2>
            <label>Bác sĩ<select required value={selectedDoctorId} onChange={(event) => {
              const doctor = data.doctors.find((item) => item.publicId === event.target.value)
              setForm({ ...form, doctorPublicId: event.target.value,
                slotDurationMinutes: doctor?.defaultSlotMinutes ?? form.slotDurationMinutes }) }}>
              <option value="">Chọn bác sĩ</option>{data.doctors.map((doctor) => <option value={doctor.publicId} key={doctor.publicId}>
                {doctor.fullName}{doctor.acceptsOnlineBooking ? ' · Online' : ''}</option>)}</select></label>
            <label>Phòng<select required value={selectedRoomId} onChange={(event) => setForm({ ...form, roomPublicId: event.target.value })}>
              <option value="">Chọn phòng</option>{data.rooms.map((room) => <option value={room.publicId} key={room.publicId}>{room.name}</option>)}</select></label>
            <div className="form-grid"><label>Thứ<select value={form.weekdayIso} onChange={(event) => setForm({ ...form, weekdayIso: Number(event.target.value) })}>
              {weekdays.slice(1).map((label, index) => <option value={index + 1} key={label}>{label}</option>)}</select></label>
              <label>Thời lượng slot<input type="number" min={5} max={480} value={form.slotDurationMinutes}
                onChange={(event) => setForm({ ...form, slotDurationMinutes: Number(event.target.value) })} /></label>
              <label>Bắt đầu<input type="time" required value={form.localStartTime} onChange={(event) => setForm({ ...form, localStartTime: event.target.value })} /></label>
              <label>Kết thúc<input type="time" required value={form.localEndTime} onChange={(event) => setForm({ ...form, localEndTime: event.target.value })} /></label>
              <label>Hiệu lực từ<input type="date" required value={form.effectiveFrom} onChange={(event) => setForm({ ...form, effectiveFrom: event.target.value })} /></label>
              <label>Hiệu lực đến<input type="date" value={form.effectiveTo ?? ''} onChange={(event) => setForm({ ...form, effectiveTo: event.target.value || null })} /></label>
              <label>Nghỉ từ<input type="time" value={form.breakStart} onChange={(event) => setForm({ ...form, breakStart: event.target.value })} /></label>
              <label>Nghỉ đến<input type="time" value={form.breakEnd} onChange={(event) => setForm({ ...form, breakEnd: event.target.value })} /></label>
              <label className="wide">Tên khoảng nghỉ<input maxLength={100} value={form.breakName} onChange={(event) => setForm({ ...form, breakName: event.target.value })} /></label>
            </div>
            {Boolean(error) && <div className="form-error" role="alert">{message(error)}</div>}
            <button disabled={create.isPending || !selectedDoctorId || !selectedRoomId} type="submit">
              {create.isPending ? 'Đang gửi…' : 'Gửi đề xuất'}</button>
          </form>
          <section className="schedule-list"><div className="schedule-list-heading">
            <h2>Ca làm việc và đề xuất <small>({data.schedules.length})</small></h2>
            {data.schedules.length > 0 && <button className="secondary" type="button" aria-expanded={showSchedules}
              onClick={() => setShowSchedules((current) => !current)}>
              {showSchedules ? 'Thu gọn danh sách ca' : `Hiện ${data.schedules.length} ca`}
            </button>}
          </div>
            {showSchedules && data.schedules.map((schedule) => <ScheduleCard key={schedule.publicId}
              schedule={schedule} data={data} branchId={selectedBranchId} />)}
            {!data.schedules.length && <div className="page-state panel">Chưa có ca làm việc tại chi nhánh.</div>}
          </section>
        </div>}
    {data && <WeeklySchedule key={selectedBranchId} data={data} branchId={selectedBranchId} />}
  </>
}

function ScheduleDaySlots({ branchId }: { branchId: string }) {
  const [serviceDate, setServiceDate] = useState(today())
  const [doctorId, setDoctorId] = useState('')
  const slots = useQuery({ queryKey: ['schedule-day-slots', branchId, serviceDate],
    queryFn: () => apiClient.scheduling.slots(branchId, serviceDate), enabled: Boolean(serviceDate) })
  const allItems = slots.data?.data ?? []
  const doctors = [...new Map(allItems.map((item) => [item.doctorPublicId, item.doctorName])).entries()]
    .sort((left, right) => left[1].localeCompare(right[1], 'vi'))
  const items = doctorId ? allItems.filter((item) => item.doctorPublicId === doctorId) : allItems
  const statusLabels = { OPEN: 'Trống', BOOKED: 'Đã đặt', BLOCKED: 'Đã chặn', CANCELLED: 'Đã hủy' } as const
  const counts = { OPEN: 0, BOOKED: 0, BLOCKED: 0, CANCELLED: 0 }
  items.forEach((item) => { counts[item.status] += 1 })
  return <section className="panel schedule-day-slots">
    <div className="schedule-day-slots-heading"><div><span className="eyebrow">SLOT ĐÃ SINH</span>
      <h2>Slot khám theo ngày</h2></div>
      <div className="schedule-day-slots-filters">
        <label>Chọn ngày cần hiện slot<input type="date" value={serviceDate}
          onChange={(event) => { setServiceDate(event.target.value || today()); setDoctorId('') }} /></label>
        <label>Bác sĩ<select value={doctorId} onChange={(event) => setDoctorId(event.target.value)}>
          <option value="">Tất cả bác sĩ</option>
          {doctors.map(([id, name]) => <option key={id} value={id}>{name}</option>)}
        </select></label>
      </div>
    </div>
    {slots.isLoading ? <div className="page-state">Đang tải slot…</div>
      : slots.error ? <div className="form-error" role="alert">{message(slots.error)}</div>
        : items.length ? <>
          <p className="schedule-day-slots-summary">{items.length} slot · {counts.OPEN} trống · {counts.BOOKED} đã đặt
            {counts.BLOCKED > 0 ? ` · ${counts.BLOCKED} đã chặn` : ''}
            {counts.CANCELLED > 0 ? ` · ${counts.CANCELLED} đã hủy` : ''}</p>
          <div className="schedule-day-slots-scroll"><table className="schedule-day-slots-table">
            <thead><tr><th>Giờ</th><th>Bác sĩ</th><th>Phòng</th><th>Trạng thái</th></tr></thead>
            <tbody>{items.map((item) => <tr key={item.publicId}>
              <td><strong>{item.startTimeLocal}–{item.endTimeLocal}</strong></td>
              <td>{item.doctorName}</td><td>{item.roomName}</td>
              <td><span className={`schedule-slot-status schedule-slot-status-${item.status.toLowerCase()}`}
                title={item.blockedReason ?? undefined}>{statusLabels[item.status]}</span>
                {item.blockedReason && <small>{item.blockedReason}</small>}</td>
            </tr>)}</tbody>
          </table></div>
        </> : <p className="page-state">{allItems.length ? 'Bác sĩ này chưa có slot trong ngày.' : 'Ngày này chưa có slot được sinh.'}</p>}
  </section>
}

function WeeklySchedule({ data, branchId }: { data: SchedulingData; branchId: string }) {
  const [selectedDate, setSelectedDate] = useState(today())
  const [doctorId, setDoctorId] = useState('')
  const [roomId, setRoomId] = useState('')
  const timeOff = useQuery({ queryKey: ['schedule-time-off', branchId],
    queryFn: () => apiClient.scheduling.timeOff(branchId) })
  const firstDay = new Date(`${selectedDate}T12:00:00`)
  const days = Array.from({ length: 7 }, (_, index) => {
    const date = new Date(firstDay)
    date.setDate(firstDay.getDate() + index)
    return { iso: ((date.getDay() + 6) % 7) + 1, date: localDate(date) }
  })
  const visibleDoctorName = data.doctors.find((doctor) => doctor.publicId === doctorId)?.fullName
  return <section className="panel weekly-schedule">
    <div className="detail-heading"><div><span className="eyebrow">ĐIỀU PHỐI THEO TUẦN</span>
      <h2>Lịch trực đã công bố</h2>
      <p>Mặc định xem 7 ngày từ hôm nay. Hiển thị ca đã công bố và báo bận đã duyệt; mở Lịch hẹn để xem slot và lịch đặt thực tế.</p>
    </div></div>
    <div className="weekly-schedule-filters">
      <label>Từ ngày<input type="date" value={selectedDate}
        onChange={(event) => setSelectedDate(event.target.value || today())} /></label>
      <label>Bác sĩ<select value={doctorId} onChange={(event) => setDoctorId(event.target.value)}>
        <option value="">Tất cả bác sĩ</option>
        {data.doctors.map((doctor) => <option key={doctor.publicId} value={doctor.publicId}>{doctor.fullName}</option>)}
      </select></label>
      <label>Phòng<select value={roomId} onChange={(event) => setRoomId(event.target.value)}>
        <option value="">Tất cả phòng</option>
        {data.rooms.map((room) => <option key={room.publicId} value={room.publicId}>{room.name}</option>)}
      </select></label>
    </div>
    {timeOff.error && <div className="form-error" role="alert">Không tải được báo bận đã duyệt: {message(timeOff.error)}</div>}
    <div className="weekly-schedule-grid">{days.map((day) => {
      const shifts = data.schedules.filter((schedule) => schedule.isActive && schedule.workflowStatus === 'PUBLISHED'
        && schedule.weekdayIso === day.iso && schedule.effectiveFrom <= day.date
        && (!schedule.effectiveTo || schedule.effectiveTo >= day.date)
        && (!doctorId || schedule.doctorPublicId === doctorId)
        && (!roomId || schedule.roomPublicId === roomId))
        .sort((left, right) => left.localStartTime.localeCompare(right.localStartTime))
      const absences = timeOff.data?.data.filter((item) => item.status === 'APPROVED'
        && item.serviceDate === day.date && (!visibleDoctorName || item.doctorName === visibleDoctorName)) ?? []
      return <article className="weekly-schedule-day" key={day.date}>
        <div className="weekly-schedule-day-head"><strong>{weekdays[day.iso]}</strong><span>{day.date}</span></div>
        {shifts.map((shift) => <div className="weekly-shift" key={shift.publicId}>
          <strong>{shift.localStartTime}–{shift.localEndTime}</strong>
          <span>{shift.doctorName}</span><small>{shift.roomName} · {shift.slotDurationMinutes} phút/slot</small>
        </div>)}
        {!shifts.length && <p className="empty-column">Không có ca đã công bố.</p>}
        {absences.map((item) => <p className="weekly-time-off" key={item.publicId}>
          Báo bận: {item.doctorName} · {item.localStartTime}–{item.localEndTime}</p>)}
        <Link className="workflow-link" to={workflowUrl('/appointments', {
          branchId, serviceDate: day.date,
        })}>Xem lịch hẹn</Link>
      </article>
    })}</div>
  </section>
}

function TimeOffAdmin({ branchId }: { branchId: string }) {
  const client = useQueryClient()
  const requests = useQuery({ queryKey: ['schedule-time-off', branchId],
    queryFn: () => apiClient.scheduling.timeOff(branchId) })
  const [rejectionReasons, setRejectionReasons] = useState<Record<string, string>>({})
  const [actionMessages, setActionMessages] = useState<Record<string, string>>({})
  const approve = useMutation({ mutationFn: (id: string) => apiClient.scheduling.approveTimeOff(id),
    onSuccess: () => {
      void client.invalidateQueries({ queryKey: ['schedule-time-off', branchId] })
      void client.invalidateQueries({ queryKey: ['schedule-day-slots', branchId] })
    } })
  const reject = useMutation({ mutationFn: ({ id, reason }: { id: string; reason: string }) =>
    apiClient.scheduling.rejectTimeOff(id, reason),
  onSuccess: () => void client.invalidateQueries({ queryKey: ['schedule-time-off', branchId] }) })
  const showMessage = (id: string, value: string) => setActionMessages((current) => ({ ...current, [id]: value }))
  const statusLabels = { PENDING: 'Chờ duyệt', APPROVED: 'Đã duyệt',
    REJECTED: 'Đã từ chối', CANCELLED: 'Bác sĩ đã hủy' } as const
  return <section className="schedule-list"><h2>Yêu cầu báo bận của bác sĩ</h2>
    {requests.isLoading ? <div className="page-state">Đang tải yêu cầu…</div>
      : requests.error ? <div className="page-state error-state">{message(requests.error)}</div>
        : requests.data?.data.length ? [...requests.data.data]
          .sort((left, right) => {
            if (left.status !== right.status && (left.status === 'PENDING' || right.status === 'PENDING')) {
              return left.status === 'PENDING' ? -1 : 1
            }
            return left.status === 'PENDING'
              ? left.serviceDate.localeCompare(right.serviceDate)
              : right.serviceDate.localeCompare(left.serviceDate)
          })
          .map((item) => <article className="panel schedule-card" key={item.publicId}>
          <h3>{item.doctorName} · {item.serviceDate} · {item.localStartTime}–{item.localEndTime}</h3>
          <p>{item.reason}</p><strong>{statusLabels[item.status]}</strong>
          {item.decisionNote && <p>Phản hồi: {item.decisionNote}</p>}
          {item.status === 'PENDING' && <>
            {item.appointmentConflictCount > 0 && <div className="form-error schedule-time-off-conflict">
              <span>Có {item.appointmentConflictCount} lịch hẹn cần đổi hoặc hủy trước khi duyệt nghỉ.</span>
              <Link className="workflow-link" to={workflowUrl('/appointments', { branchId, serviceDate: item.serviceDate })}>
                Xử lý lịch hẹn ngày này
              </Link>
            </div>}
            <button type="button" disabled={approve.isPending || reject.isPending}
              onClick={() => {
                if (item.appointmentConflictCount > 0) {
                  showMessage(item.publicId, `Chưa thể duyệt: cần đổi hoặc hủy ${item.appointmentConflictCount} lịch hẹn trùng ca.`)
                  return
                }
                showMessage(item.publicId, '')
                approve.mutate(item.publicId)
              }}>Duyệt nghỉ</button>
            <label>Lý do từ chối (ít nhất 3 ký tự)<input minLength={3} maxLength={500}
              placeholder="Nhập lý do để thông báo cho bác sĩ" value={rejectionReasons[item.publicId] ?? ''}
              onChange={(event) => {
                setRejectionReasons((current) => ({ ...current, [item.publicId]: event.target.value }))
                showMessage(item.publicId, '')
              }} /></label>
            <button className="danger-button" type="button" disabled={approve.isPending || reject.isPending}
              onClick={() => {
                const reason = (rejectionReasons[item.publicId] ?? '').trim()
                if (reason.length < 3) { showMessage(item.publicId, 'Nhập lý do từ chối ít nhất 3 ký tự.'); return }
                showMessage(item.publicId, '')
                reject.mutate({ id: item.publicId, reason })
              }}>
              Từ chối yêu cầu</button>
            {actionMessages[item.publicId] && <div className="form-error" role="alert">{actionMessages[item.publicId]}</div>}
            {approve.isError && approve.variables === item.publicId && <div className="form-error" role="alert">{message(approve.error)}</div>}
            {reject.isError && reject.variables?.id === item.publicId && <div className="form-error" role="alert">{message(reject.error)}</div>}
          </>}
        </article>) : <div className="page-state panel">Chưa có yêu cầu báo bận.</div>}
  </section>
}

function ScheduleCard({ schedule, data, branchId }: {
  schedule: SchedulingData['schedules'][number]; data: SchedulingData; branchId: string
}) {
  const client = useQueryClient()
  const [fromDate, setFromDate] = useState(today())
  const [toDate, setToDate] = useState(plusDays(30))
  const [showDetails, setShowDetails] = useState(false)
  const [editing, setEditing] = useState(false)
  const [confirmDelete, setConfirmDelete] = useState(false)
  const refresh = () => {
    void client.invalidateQueries({ queryKey: ['scheduling', branchId] })
    void client.invalidateQueries({ queryKey: ['schedule-day-slots', branchId] })
  }
  const generate = useMutation({ mutationFn: () => apiClient.scheduling.generateSlots(schedule.publicId, { fromDate, toDate }),
    onSuccess: refresh })
  const publish = useMutation({ mutationFn: () => apiClient.scheduling.publish(schedule.publicId), onSuccess: refresh })
  const remove = useMutation({ mutationFn: () => apiClient.scheduling.delete(schedule.publicId, schedule.rowVersion),
    onSuccess: refresh })
  const workflowLabel = { PROPOSED: 'Chờ bác sĩ xác nhận', DOCTOR_CONFIRMED: 'Bác sĩ đã xác nhận',
    REJECTED: 'Bác sĩ từ chối', PUBLISHED: 'Đã công bố' }[schedule.workflowStatus]
  const canChange = schedule.slotCount === 0
  return <article className="schedule-card"><div className="catalog-card-heading"><div>
    <span className="status status-active">{weekdays[schedule.weekdayIso]}</span>
    <h3>{schedule.doctorName}</h3>
    <p>{schedule.localStartTime}–{schedule.localEndTime} · {schedule.roomName} · {schedule.slotDurationMinutes} phút</p>
  </div><strong>{workflowLabel}</strong></div>
    <div className="schedule-card-actions">
      <button className="secondary" type="button" aria-expanded={showDetails}
        onClick={() => setShowDetails(!showDetails)}>{showDetails ? 'Ẩn chi tiết' : 'Xem chi tiết'}</button>
      <button className="secondary" type="button" disabled={!canChange}
        title={canChange ? 'Sửa ca làm việc' : 'Ca đã sinh slot nên không thể sửa'} onClick={() => {
        setEditing(!editing); setConfirmDelete(false); setShowDetails(true)
      }}>{editing ? 'Đóng sửa' : 'Sửa ca'}</button>
      <button className="secondary danger-action" type="button" disabled={!canChange}
        title={canChange ? 'Xóa ca làm việc' : 'Ca đã sinh slot nên không thể xóa'} onClick={() => {
        setConfirmDelete(!confirmDelete); setEditing(false)
      }}>{confirmDelete ? 'Đóng xóa' : 'Xóa ca'}</button>
    </div>
    {showDetails && <div className="schedule-details">
      <dl>
        <div><dt>Chi nhánh</dt><dd>{data.branch.name}</dd></div>
        <div><dt>Bác sĩ</dt><dd>{schedule.doctorName}</dd></div>
        <div><dt>Phòng</dt><dd>{schedule.roomName}</dd></div>
        <div><dt>Ngày làm</dt><dd>{weekdays[schedule.weekdayIso]}</dd></div>
        <div><dt>Giờ làm</dt><dd>{schedule.localStartTime}–{schedule.localEndTime}</dd></div>
        <div><dt>Thời lượng slot</dt><dd>{schedule.slotDurationMinutes} phút</dd></div>
        <div><dt>Hiệu lực</dt><dd>{schedule.effectiveFrom}{schedule.effectiveTo ? ` → ${schedule.effectiveTo}` : ' trở đi'}</dd></div>
        <div><dt>Đặt trước tối đa</dt><dd>{schedule.bookingHorizonDays ?? data.branch.bookingHorizonDays} ngày</dd></div>
        <div><dt>Trạng thái</dt><dd>{workflowLabel}</dd></div>
        <div><dt>Slot đã tạo</dt><dd>{schedule.slotCount}</dd></div>
      </dl>
      {schedule.breaks.length > 0 && <div><strong>Giờ nghỉ</strong>{schedule.breaks.map((item, index) =>
        <p key={`${item.localStartTime}-${index}`}>{item.localStartTime}–{item.localEndTime}{item.breakName ? ` · ${item.breakName}` : ''}</p>)}</div>}
      {schedule.decisionNote && <p>Lý do từ chối: {schedule.decisionNote}</p>}
    </div>}
    {!canChange && <p className="schedule-locked-note">Ca đã sinh slot nên không thể sửa hoặc xóa, để giữ nguyên lịch hẹn đã đặt.</p>}
    {editing && canChange && <ScheduleEditor schedule={schedule} data={data} branchId={branchId}
      onDone={() => setEditing(false)} />}
    {confirmDelete && canChange && <div className="schedule-delete-confirm">
      <p>Xóa ca của {schedule.doctorName} vào {weekdays[schedule.weekdayIso]}? Thao tác này không thể hoàn tác.</p>
      <button className="danger-button" type="button" disabled={remove.isPending}
        onClick={() => remove.mutate()}>{remove.isPending ? 'Đang xóa…' : 'Xác nhận xóa'}</button>
      <button className="secondary" type="button" onClick={() => setConfirmDelete(false)}>Hủy</button>
      {remove.error && <div className="form-error" role="alert">{message(remove.error)}</div>}
    </div>}
    {schedule.workflowStatus === 'DOCTOR_CONFIRMED' && <button type="button" disabled={publish.isPending}
      onClick={() => publish.mutate()}>{publish.isPending ? 'Đang công bố…' : 'Công bố ca'}</button>}
    {publish.error && <div className="form-error" role="alert">{message(publish.error)}</div>}
    {schedule.workflowStatus === 'PUBLISHED' && <div className="generate-row"><label>Từ<input type="date" max={toDate} value={fromDate} onChange={(event) => setFromDate(event.target.value)} /></label>
      <label>Đến<input type="date" min={fromDate} value={toDate} onChange={(event) => setToDate(event.target.value)} /></label>
      <button type="button" disabled={generate.isPending || !fromDate || !toDate || fromDate > toDate}
        onClick={() => generate.mutate()}>{generate.isPending ? 'Đang sinh…' : 'Sinh slot'}</button></div>}
    {schedule.workflowStatus === 'PUBLISHED' && <p>{schedule.slotCount} slot đã tạo</p>}
    {generate.data && <div className="form-success">Đã tạo thêm {generate.data.data.createdCount} slot.</div>}
    {generate.error && <div className="form-error" role="alert">{message(generate.error)}</div>}
  </article>
}

function ScheduleEditor({ schedule, data, branchId, onDone }: {
  schedule: SchedulingData['schedules'][number]; data: SchedulingData; branchId: string; onDone: () => void
}) {
  const client = useQueryClient()
  const [form, setForm] = useState<UpdateWorkingScheduleRequest>({
    rowVersion: schedule.rowVersion, doctorPublicId: schedule.doctorPublicId,
    roomPublicId: schedule.roomPublicId, weekdayIso: schedule.weekdayIso,
    localStartTime: schedule.localStartTime, localEndTime: schedule.localEndTime,
    slotDurationMinutes: schedule.slotDurationMinutes, effectiveFrom: schedule.effectiveFrom,
    effectiveTo: schedule.effectiveTo, bookingHorizonDays: schedule.bookingHorizonDays,
    breaks: schedule.breaks.map((item) => ({ ...item })),
  })
  const [validation, setValidation] = useState('')
  const save = useMutation({ mutationFn: () => apiClient.scheduling.update(schedule.publicId, form),
    onSuccess: () => { onDone(); void client.invalidateQueries({ queryKey: ['scheduling', branchId] }) } })
  const submit = (event: React.FormEvent) => {
    event.preventDefault()
    if (form.localStartTime >= form.localEndTime || (form.effectiveTo && form.effectiveTo < form.effectiveFrom)) {
      setValidation('Giờ kết thúc và ngày hết hiệu lực phải sau thời điểm bắt đầu.'); return
    }
    if (form.breaks.some((item) => !item.localStartTime || !item.localEndTime
      || item.localStartTime >= item.localEndTime || item.localStartTime < form.localStartTime
      || item.localEndTime > form.localEndTime)) {
      setValidation('Khoảng nghỉ phải nằm trong giờ làm của ca.'); return
    }
    setValidation(''); save.mutate()
  }
  return <form className="schedule-edit-form" onSubmit={submit}><h4>Sửa ca làm việc</h4>
    <p>Sau khi lưu, bác sĩ cần xác nhận lại ca trước khi công bố.</p>
    <div className="form-grid">
      <label>Bác sĩ<select value={form.doctorPublicId} required onChange={(event) => setForm({ ...form, doctorPublicId: event.target.value })}>
        {data.doctors.map((doctor) => <option value={doctor.publicId} key={doctor.publicId}>{doctor.fullName}</option>)}</select></label>
      <label>Phòng<select value={form.roomPublicId} required onChange={(event) => setForm({ ...form, roomPublicId: event.target.value })}>
        {data.rooms.map((room) => <option value={room.publicId} key={room.publicId}>{room.name}</option>)}</select></label>
      <label>Thứ<select value={form.weekdayIso} onChange={(event) => setForm({ ...form, weekdayIso: Number(event.target.value) })}>
        {weekdays.slice(1).map((day, index) => <option value={index + 1} key={day}>{day}</option>)}</select></label>
      <label>Phút/slot<input type="number" min={5} max={480} required value={form.slotDurationMinutes}
        onChange={(event) => setForm({ ...form, slotDurationMinutes: Number(event.target.value) })} /></label>
      <label>Bắt đầu<input type="time" required value={form.localStartTime}
        onChange={(event) => setForm({ ...form, localStartTime: event.target.value })} /></label>
      <label>Kết thúc<input type="time" required value={form.localEndTime}
        onChange={(event) => setForm({ ...form, localEndTime: event.target.value })} /></label>
      <label>Hiệu lực từ<input type="date" required value={form.effectiveFrom}
        onChange={(event) => setForm({ ...form, effectiveFrom: event.target.value })} /></label>
      <label>Hiệu lực đến<input type="date" value={form.effectiveTo ?? ''}
        onChange={(event) => setForm({ ...form, effectiveTo: event.target.value || null })} /></label>
      <label>Đặt trước tối đa (ngày)<input type="number" min={1} max={365}
        value={form.bookingHorizonDays ?? ''} placeholder={String(data.branch.bookingHorizonDays)}
        onChange={(event) => setForm({ ...form, bookingHorizonDays: event.target.value ? Number(event.target.value) : null })} /></label>
    </div>
    <div className="schedule-edit-breaks"><strong>Khoảng nghỉ</strong>
      {form.breaks.map((item, index) => <div className="schedule-edit-break" key={index}>
        <label>Từ<input type="time" required value={item.localStartTime} onChange={(event) => setForm({ ...form,
          breaks: form.breaks.map((part, i) => i === index ? { ...part, localStartTime: event.target.value } : part) })} /></label>
        <label>Đến<input type="time" required value={item.localEndTime} onChange={(event) => setForm({ ...form,
          breaks: form.breaks.map((part, i) => i === index ? { ...part, localEndTime: event.target.value } : part) })} /></label>
        <label>Tên<input maxLength={100} value={item.breakName ?? ''} onChange={(event) => setForm({ ...form,
          breaks: form.breaks.map((part, i) => i === index ? { ...part, breakName: event.target.value || null } : part) })} /></label>
        <button type="button" className="secondary" onClick={() => setForm({ ...form,
          breaks: form.breaks.filter((_, i) => i !== index) })}>Bỏ</button>
      </div>)}
      {form.breaks.length < 10 && <button type="button" className="secondary" onClick={() => setForm({ ...form,
        breaks: [...form.breaks, { localStartTime: '', localEndTime: '', breakName: null }] })}>Thêm khoảng nghỉ</button>}
    </div>
    {(validation || save.error) && <div className="form-error" role="alert">{validation || message(save.error)}</div>}
    <div className="schedule-card-actions"><button type="submit" disabled={save.isPending}>{save.isPending ? 'Đang lưu…' : 'Lưu thay đổi'}</button>
      <button type="button" className="secondary" onClick={onDone}>Hủy</button></div>
  </form>
}
