import { useWorkingBranch } from '../../shared/use-working-branch'
import { ApiClientError } from '@clinic/generated-api-client'
import type { CheckInCandidate, CreateWalkInRequest, ReceptionPatient, ReceptionWorkspace } from '@clinic/generated-api-types'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useMemo, useRef, useState } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { apiClient } from '../../shared/api/client'
import { openPrintDocument, receptionSlipPrintDocument, registrationSlipPrintDocument } from '../../shared/printing'
import { CollapsiblePanel } from '../../shared/ui/collapsible-panel'
import { workflowUrl } from '../../shared/workflow-url'
import { getAdminAccess } from '../auth/admin-access'
import { useAuth } from '../auth/auth-context'
import { scopedSelection } from './scoped-selection'
import { RegistrationDesk } from './registration-desk'
import { ServicePrepaymentDesk } from './service-prepayment-desk'
import { MedicinePaymentDesk } from './medicine-payment-desk'
import { arrivalQueueKey, useArrivalQueue } from './arrival-queue'

function idempotencyKey() {
  if (globalThis.crypto?.randomUUID) return globalThis.crypto.randomUUID()
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (character) => {
    const random = Math.floor(Math.random() * 16)
    return (character === 'x' ? random : (random % 4) + 8).toString(16)
  })
}
function message(error: unknown) {
  if (error instanceof Error && error.message === 'CANCELLATION_REASON_TOO_SHORT') {
    return 'Lý do thao tác phải có ít nhất 10 ký tự.'
  }
  if (!(error instanceof ApiClientError)) return 'Không thể kết nối hệ thống.'
  if (error.code === 'CHECK_IN_WINDOW_CLOSED') return 'Bệnh nhân đang ngoài cửa sổ check-in của chi nhánh.'
  if (error.code === 'WALK_IN_CAPACITY_FULL') return 'Chưa có phòng đang nhận dịch vụ hoặc bác sĩ phụ trách đã thay đổi. Hãy tải lại.'
  if (error.code === 'PATIENT_TIME_CONFLICT') return 'Bệnh nhân đang có lượt tiếp nhận chưa hoàn tất.'
  if (error.code === 'RECEPTION_STATE_CONFLICT') return 'Lịch hoặc tài nguyên tiếp nhận vừa thay đổi. Hãy tải lại.'
  if (error.code === 'QUEUE_STATE_CONFLICT') return 'Số hàng đợi đã đổi trạng thái. Hãy tải lại trước khi thao tác.'
  if (error.code === 'QUEUE_SESSION_HAS_PENDING_WORK') return 'Còn lịch hẹn hoặc số đang xử lý. Hãy hoàn tất hoặc hủy đúng quy trình trước khi kết ca.'
  if (error.code === 'QUEUE_SESSION_STATE_CONFLICT') return 'Phiên hàng đợi vừa thay đổi. Hãy tải lại.'
  if (error.code === 'ENCOUNTER_CANCELLATION_NOT_ALLOWED') return 'Chỉ có thể hủy lượt đang chờ hoặc đang khám.'
  if (error.code === 'ENCOUNTER_MEDICATION_NOT_REVERSED') return 'Cần đảo toàn bộ thuốc đã cấp trước khi hủy lượt khám.'
  if (error.code === 'ENCOUNTER_HAS_PAYMENT') return 'Lượt khám đã có thanh toán nên không thể hủy.'
  if (error.status === 403) return 'Bạn không có quyền tiếp nhận tại chi nhánh này.'
  return error.message
}

export function ReceptionPage() {
  const { user } = useAuth()
  const { canCancelEncounters, canUseClinical, canManageQueueSession, canManageAppointments, canManagePatients,
    canIssueReceptionNumber } = getAdminAccess(user)
  const [params] = useSearchParams()
  const requestedBranchId = params.get('branchId') ?? ''
  const focusedAppointmentId = params.get('appointmentId') ?? ''
  const queryClient = useQueryClient()
  const focusedEncounterId = params.get('encounterId') ?? ''
  const [view, setView] = useState<'registration' | 'payments' | 'medicines' | 'queue'>(focusedEncounterId ? 'queue' : 'registration')
  const [medicineBusy, setMedicineBusy] = useState(false)
  const [medicineDirty, setMedicineDirty] = useState(false)
  const [registrationBusy, setRegistrationBusy] = useState(false)
  const [paymentBusy, setPaymentBusy] = useState(false)
  const [registrationDirty, setRegistrationDirty] = useState(false)
  const [paymentDirty, setPaymentDirty] = useState(false)
  const branches = useQuery({ queryKey: ['reception-branches'], queryFn: () => apiClient.reception.branches() })
  const [branchId, setBranchId] = useWorkingBranch(branches.data?.data)
  const selectedBranchId = branches.data?.data.some((branch) => branch.publicId === branchId)
    ? branchId : branches.data?.data[0]?.publicId || ''
  const linkedBranchMatches = !requestedBranchId || requestedBranchId === selectedBranchId
  const workspace = useQuery({ queryKey: ['reception', selectedBranchId], queryFn: () => apiClient.reception.get(selectedBranchId),
    enabled: Boolean(selectedBranchId), refetchInterval: 15_000 })
  const refresh = () => {
    void queryClient.invalidateQueries({ queryKey: ['reception', selectedBranchId] })
    void queryClient.invalidateQueries({ queryKey: arrivalQueueKey(selectedBranchId) })
  }
  const [callError, setCallError] = useState<unknown>(null); const [calling, setCalling] = useState(false)
  const [callNotice, setCallNotice] = useState('')
  const callNext = async () => { if (!selectedBranchId) return; setCalling(true); setCallError(null); setCallNotice(''); try {
    const response = await apiClient.reception.callNext({ branchPublicId: selectedBranchId }); refresh()
    setCallNotice(response.data ? `Đã gọi số ${response.data.displayNumber}. Bảng gọi số sẽ tự cập nhật.`
      : 'Chưa có lượt có thể gọi. Kiểm tra lượt đã gọi hoặc tải lại hàng đợi.')
  } catch (error) { setCallError(error) } finally { setCalling(false) } }

  if (branches.isLoading) return <div className="page-state">Đang tải phạm vi tiếp nhận…</div>
  if (branches.error) return <div className="page-state error-state">{message(branches.error)}</div>
  if (!branches.data?.data.length) return <div className="page-state error-state">Tài khoản chưa được cấp phạm vi tiếp nhận.</div>
  const data = workspace.data?.data
  const canCallNext = data?.branch.queueSessionStatus === 'OPEN'
    && data.queue.some((ticket) => ticket.status === 'WAITING' && ticket.eligibleToCall)
  const callUnavailableReason = !data ? 'Đang tải hàng đợi.'
    : data.branch.queueSessionStatus === 'CLOSED' ? 'Phiên hàng đợi đã kết ca.'
      : !data.queue.some((ticket) => ticket.status === 'WAITING') ? 'Chưa có bệnh nhân đã check-in đang chờ khám.'
        : !canCallNext ? 'Chưa có lượt sẵn sàng được gọi. Hãy tải lại hàng đợi.' : ''
  return <><header><div><h1>Tiếp nhận</h1>
    <p>Gọi số đã phát, đăng ký khám và chuyển người bệnh vào hàng chờ khám.</p></div>
    <div className="reception-call-action">
      {canManageAppointments && canManagePatients && selectedBranchId && <Link className="workflow-link" to={workflowUrl('/appointments', {
        branchId: selectedBranchId, new: '1',
      })}>Đặt lịch hẹn mới</Link>}
      </div></header>
    <section className="panel reception-toolbar"><label>Chi nhánh<select disabled={registrationBusy || paymentBusy || medicineBusy || calling} value={selectedBranchId} onChange={(event) => {
      if ((registrationDirty || paymentDirty || medicineDirty) && !window.confirm('Có nội dung tiếp nhận hoặc thu tiền đang nhập. Đổi chi nhánh và bỏ nội dung này?')) return
      setBranchId(event.target.value); setCallNotice(''); setCallError(null)
    }}>
      {branches.data.data.map((item) => <option key={item.publicId} value={item.publicId}>{item.name}</option>)}</select></label>
      {data && <div className="policy-note"><strong>Ngày nghiệp vụ {data.branch.businessDate}</strong>
        <span>Khách trực tiếp được xếp phòng theo dịch vụ và hàng chờ, không cần slot lịch hẹn. Khách có lịch được tiếp nhận từ {data.branch.checkInEarlyMinutes} phút trước giờ hẹn đến {data.branch.checkInLateMinutes} phút sau giờ kết thúc.</span></div>}
      {selectedBranchId && <Link className="secondary workflow-link" to={`/queue-display/${encodeURIComponent(selectedBranchId)}`}
        target="_blank" rel="noopener noreferrer">Mở bảng gọi số</Link>}
      <button type="button" className="secondary" onClick={refresh}>Tải lại</button></section>
    {Boolean(callError) && <div className="form-error" role="alert">{message(callError)}</div>}
    {callNotice && <div className="form-success" role="status">{callNotice}</div>}
    {workspace.isLoading ? <div className="page-state panel">Đang tải quầy tiếp nhận…</div>
      : workspace.error ? <div className="page-state error-state">{message(workspace.error)}</div>
        : data && <><QueueSessionPanel key={`session-${selectedBranchId}`} branch={data.branch}
          canManage={canManageQueueSession} refresh={refresh} />
          {focusedAppointmentId && linkedBranchMatches && <div className="panel workflow-context" role="status">
          <strong>Lịch được chuyển từ màn Lịch hẹn</strong>
          <span>{focusedEncounterId && data.queue.some((item) => item.encounterPublicId === focusedEncounterId)
            ? 'Đã check-in. Số vừa cấp được đánh dấu trong hàng đợi.'
            : data.appointments.some((item) => item.publicId === focusedAppointmentId)
            ? 'Kiểm tra số của lịch này trong hàng chờ khách đã có lịch hẹn.'
            : 'Lịch không còn trong danh sách chờ check-in. Kiểm tra hàng đợi hoặc tải lại trạng thái lịch hẹn.'}</span>
          {canIssueReceptionNumber && data.appointments.some((item) => item.publicId === focusedAppointmentId) &&
            <Link className="workflow-link" to={workflowUrl('/reception/issue', { branchId: selectedBranchId,
              appointmentId: focusedAppointmentId })}>Kiểm tra hoặc phát số cho lịch này</Link>}
        </div>}
          <nav className="reception-task-nav" aria-label="Công việc lễ tân">
            <button type="button" className="secondary" disabled={registrationBusy || paymentBusy || medicineBusy || calling} aria-pressed={view === 'registration'} onClick={() => setView('registration')}>Gọi số và đăng ký khám</button>
            <button type="button" className="secondary" disabled={registrationBusy || paymentBusy || medicineBusy || calling} aria-pressed={view === 'payments'} onClick={() => setView('payments')}>Thu tiền chỉ định</button>
            <button type="button" className="secondary" disabled={registrationBusy || paymentBusy || medicineBusy || calling} aria-pressed={view === 'medicines'} onClick={() => setView('medicines')}>Thanh toán thuốc & đóng dấu</button>
            <button type="button" className="secondary" disabled={registrationBusy || paymentBusy || medicineBusy || calling} aria-pressed={view === 'queue'} onClick={() => setView('queue')}>Hàng chờ khám · {data.queue.length}</button>
          </nav>
          <div hidden={view !== 'registration'}>
          <RegistrationDesk key={`registration-${selectedBranchId}-${focusedAppointmentId}`} branch={data.branch} data={data}
            focusedAppointmentId={linkedBranchMatches ? focusedAppointmentId : ''}
            onBusyChange={setRegistrationBusy}
            onDirtyChange={setRegistrationDirty}
            printedBy={user?.displayName ?? null} refresh={refresh} />
          </div><div hidden={view !== 'payments'}>
          <ServicePrepaymentDesk key={`service-payment-${selectedBranchId}`} branch={data.branch}
            onBusyChange={setPaymentBusy}
            onDirtyChange={setPaymentDirty}
            printedBy={user?.displayName ?? null} />
          </div><div hidden={view !== 'medicines'}>
          <MedicinePaymentDesk key={`medicine-${selectedBranchId}`} branch={data.branch} onBusyChange={setMedicineBusy} onDirtyChange={setMedicineDirty} />
          </div><div hidden={view !== 'queue'}>
          <section className="panel reception-exam-action"><div><h2>Gọi vào phòng khám</h2>
            <p>Chỉ gọi các lượt đã hoàn tất đăng ký. Theo dõi phòng và bác sĩ ở từng số bên dưới.</p>
            {callUnavailableReason && <small role="status">{callUnavailableReason}</small>}</div>
            <button type="button" disabled={calling || !canCallNext} onClick={() => void callNext()}>
              {calling ? 'Đang gọi…' : 'Gọi vào khám kế tiếp'}</button></section>
          <section className="reception-grid"><QueueBoard key={selectedBranchId} branch={data.branch} tickets={data.queue} refresh={refresh}
          printedBy={user?.displayName ?? null}
          canCancel={canCancelEncounters} canUseClinical={canUseClinical} focusedEncounterId={focusedEncounterId} />
          </section></div></>}
  </>
}

function QueueSessionPanel({ branch, canManage, refresh }: { branch: ReceptionWorkspace['branch'];
  canManage: boolean; refresh: () => void }) {
  const [reason, setReason] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const [notice, setNotice] = useState('')
  const closing = branch.queueSessionStatus !== 'CLOSED'
  const blockers = branch.openTicketCount + branch.activeAppointmentCount
  const change = async () => {
    if (reason.trim().length < 10 || reason.trim().length > 500) return
    if (closing && !window.confirm(`Xác nhận kết ca hàng đợi của ${branch.name} ngày ${branch.businessDate}?`)) return
    setBusy(true); setError(null); setNotice('')
    try {
      const response = await apiClient.reception.changeSession({ branchPublicId: branch.publicId,
        action: closing ? 'CLOSE' : 'REOPEN', reason: reason.trim() })
      setNotice(response.data.status === 'CLOSED' ? 'Đã kết ca hàng đợi.' : 'Đã mở lại phiên hàng đợi.')
      setReason(''); refresh()
    } catch (cause) { setError(cause) }
    finally { setBusy(false) }
  }
  return <CollapsiblePanel title="Phiên hàng đợi" detail={`${branch.businessDate} · ${branch.queueSessionStatus === 'CLOSED' ? 'Đã kết ca' : branch.queueSessionStatus === 'OPEN' ? 'Đang mở' : 'Chưa phát số'}`} defaultOpen={false}>
    <div className="queue-session-panel"><div><span className="eyebrow">PHIÊN HÀNG ĐỢI · {branch.businessDate}</span>
    <h2>{branch.queueSessionStatus === 'CLOSED' ? 'Đã kết ca' : branch.queueSessionStatus === 'OPEN' ? 'Đang mở' : 'Chưa phát số'}</h2>
    <p>Đã cấp {branch.queueLastNumber} số. Còn {branch.openTicketCount} số chưa xử lý và {branch.activeAppointmentCount} lịch đang hoạt động.</p>
    {branch.queueSessionStatus === 'CLOSED' && <p>Lượt tiếp nhận hợp lệ mới sẽ tự mở lại phiên khi cấp số tiếp theo.</p>}
    {closing && blockers > 0 && <p className="queue-session-blockers">Cần hoàn tất hoặc xử lý các số và lịch đang hoạt động trước khi kết ca.</p>}
  </div>
    {canManage && <div className="queue-session-action"><label>Lý do {closing ? 'kết ca' : 'mở lại'}
      <textarea rows={2} maxLength={500} value={reason} onChange={(event) => setReason(event.target.value)}
        placeholder="Ghi rõ lý do, tối thiểu 10 ký tự" /></label>
      <button type="button" className={closing ? 'secondary' : ''}
        disabled={busy || reason.trim().length < 10 || (closing && blockers > 0)} onClick={() => void change()}>
        {busy ? 'Đang xử lý…' : closing ? 'Kết ca hàng đợi' : 'Mở lại phiên'}</button>
    </div>}
    {notice && <div className="form-success" role="status">{notice}</div>}
    {Boolean(error) && <div className="form-error" role="alert">{message(error)}</div>}
    </div></CollapsiblePanel>
}

function QueueBoard({ branch, tickets, printedBy, refresh, canCancel, canUseClinical, focusedEncounterId }: {
  branch: ReceptionWorkspace['branch']; tickets: ReceptionWorkspace['queue']; printedBy: string | null;
  refresh: () => void; canCancel: boolean; canUseClinical: boolean; focusedEncounterId: string
}) {
  const arrivals = useArrivalQueue(branch.publicId)
  const groups = [['SERVING', 'Đang phục vụ'], ['CALLED', 'Đã gọi'], ['WAITING', 'Đang chờ'],
    ['SKIPPED', 'Đã bỏ qua']] as const
  const [busy, setBusy] = useState(''); const [error, setError] = useState<unknown>(null); const [notice, setNotice] = useState('')
  const changeStatus = async (ticket: ReceptionWorkspace['queue'][number], action: 'SKIP' | 'RECALL') => {
    const label = action === 'SKIP' ? 'bỏ qua' : 'gọi lại'
    const entered = window.prompt(`Lý do ${label} số ${ticket.displayNumber} (tối thiểu 10 ký tự):`)
    if (entered == null) return
    const reason = entered.trim()
    if (reason.length < 10) { setError(new Error('CANCELLATION_REASON_TOO_SHORT')); return }
    setBusy(ticket.publicId); setError(null); setNotice('')
    try {
      if (action === 'SKIP') await apiClient.reception.skip(ticket.publicId, { reason })
      else await apiClient.reception.recall(ticket.publicId, { reason })
      setNotice(`Đã ${label} số ${ticket.displayNumber}.`); refresh()
    } catch (cause) { setError(cause) }
    finally { setBusy('') }
  }
  const cancel = async (ticket: ReceptionWorkspace['queue'][number]) => {
    const entered = window.prompt(`Lý do hủy lượt ${ticket.encounterCode} (tối thiểu 10 ký tự):`)
    if (entered == null) return
    const reason = entered.trim()
    if (reason.length < 10) { setError(new Error('CANCELLATION_REASON_TOO_SHORT')); return }
    if (!window.confirm(`Xác nhận hủy lượt ${ticket.encounterCode} của ${ticket.patient.fullName}?`)) return
    setBusy(ticket.publicId); setError(null); setNotice('')
    try {
      await apiClient.reception.cancelEncounter(ticket.encounterPublicId, { reason })
      setNotice(`Đã hủy lượt ${ticket.encounterCode} và đóng số ${ticket.displayNumber}.`); refresh()
    } catch (cause) { setError(cause) }
    finally { setBusy('') }
  }
  return <CollapsiblePanel title="Hàng đợi hiện tại" detail={`${tickets.length} bệnh nhân đang chờ hoặc xử lý`} scrollable>
    {notice && <div className="form-success" role="status">{notice}</div>}
    {Boolean(error) && <div className="form-error" role="alert">{message(error)}</div>}
    <div className="queue-columns">{groups.map(([status, label]) => <div key={status}><h3>{label}</h3>
      {tickets.filter((ticket) => ticket.status === status).map((ticket) => <article className={`queue-ticket queue-${status.toLowerCase()}${ticket.encounterPublicId === focusedEncounterId ? ' workflow-focused' : ''}`} key={ticket.publicId}>
        <strong>{ticket.displayNumber}</strong><div><b>{ticket.patient.fullName}</b><span>{ticket.patient.code} · {ticket.doctor.fullName}</span>
          <small>{ticket.room?.name ?? 'Chưa xếp phòng'}{ticket.priorityLevel ? ` · Ưu tiên ${ticket.priorityLevel}` : ''}
            {ticket.plannedStartTimeLocal ? ` · Giờ dự kiến ${ticket.plannedStartTimeLocal}` : ''}
            {ticket.status === 'WAITING' && ticket.estimatedWaitMinutes !== null ? ` · Còn ${ticket.estimatedWaitMinutes} phút đến giờ dự kiến` : ''}</small></div>
        <div className="queue-ticket-actions"><button type="button" className="secondary"
          onClick={() => { const arrival = arrivals.data?.data.find((item) => item.encounterPublicId === ticket.encounterPublicId)
            openPrintDocument(arrival ? registrationSlipPrintDocument(branch, ticket,
              arrival.paymentNumber && arrival.paymentAmount
                ? { number: arrival.paymentNumber, amount: arrival.paymentAmount } : null, printedBy)
              : receptionSlipPrintDocument(branch, ticket, printedBy)) }}>In phiếu</button>
          {canUseClinical && <Link className="secondary workflow-link" to={workflowUrl('/clinical', {
            branchId: branch.publicId, encounterId: ticket.encounterPublicId,
          })}>Mở lượt khám</Link>}
          {status === 'CALLED' && <button type="button" className="secondary" disabled={Boolean(busy)}
            onClick={() => void changeStatus(ticket, 'SKIP')}>Bỏ qua</button>}
          {status === 'SKIPPED' && <button type="button" className="secondary" disabled={Boolean(busy)}
            onClick={() => void changeStatus(ticket, 'RECALL')}>Gọi lại</button>}
          {canCancel && <button type="button" className="danger-link" disabled={Boolean(busy)} onClick={() => void cancel(ticket)}>
            {busy === ticket.publicId ? 'Đang hủy…' : 'Hủy lượt'}
          </button>}</div></article>)}
      {!tickets.some((ticket) => ticket.status === status) && <div className="empty-column">Trống</div>}</div>)}</div>
  </CollapsiblePanel>
}

export function AppointmentArrivals({ items, refresh, focusedAppointmentId, onCheckedIn }: {
  items: CheckInCandidate[]; refresh: () => void; focusedAppointmentId: string;
  onCheckedIn: (encounterId: string) => void
}) {
  const [busy, setBusy] = useState(''); const [error, setError] = useState<unknown>(null)
  const [notice, setNotice] = useState('')
  const checkIn = async (item: CheckInCandidate) => { const entered = window.prompt('Mức ưu tiên 0–9:', '0')
    if (entered == null) return; const priority = Number(entered)
    if (!Number.isInteger(priority) || priority < 0 || priority > 9) { setError(new Error('priority')); return }
    setBusy(item.publicId); setError(null); setNotice(''); try {
      const response = await apiClient.reception.checkIn(item.publicId, { priorityLevel: priority }, idempotencyKey())
      setNotice(`Đã cấp số ${response.data.displayNumber}. Dùng “In phiếu” tại hàng đợi để giao bệnh nhân.`)
      onCheckedIn(response.data.encounterPublicId); refresh()
    }
    catch (cause) { setError(cause) } finally { setBusy('') } }
  return <section className="panel arrival-list"><h2>Lịch chờ check-in</h2><p>{items.length} lịch CONFIRMED trong ngày nghiệp vụ.</p>
    {items.map((item) => <article key={item.publicId}
      className={`arrival-card${item.publicId === focusedAppointmentId ? ' workflow-focused' : ''}`}>
      <div><strong>{item.startTimeLocal} · {item.patient.fullName}</strong>
      <span>{item.code} · {item.service.name}</span><small>{item.doctor.fullName} · {item.room.name}</small></div>
      <button type="button" disabled={Boolean(busy)} onClick={() => void checkIn(item)}>{busy === item.publicId ? 'Đang cấp số…' : 'Check-in'}</button></article>)}
    {!items.length && <div className="empty-column">Không có lịch chờ check-in.</div>}
    {notice && <div className="form-success" role="status">{notice}</div>}
    {Boolean(error) && <div className="form-error" role="alert">{error instanceof ApiClientError ? message(error) : 'Mức ưu tiên phải từ 0 đến 9.'}</div>}
  </section>
}

export function WalkInPanel({ branchId, data, refresh }: { branchId: string; data: ReceptionWorkspace; refresh: () => void }) {
  const [patientQuery, setPatientQuery] = useState(''); const [patients, setPatients] = useState<ReceptionPatient[]>([])
  const [patient, setPatient] = useState<ReceptionPatient | null>(null)
  const [serviceId, setServiceId] = useState(() => data.services.find((service) => data.walkInSlots.some((slot) =>
    slot.servicePublicId === service.publicId))?.publicId ?? data.services[0]?.publicId ?? '')
  const selectedServiceId = scopedSelection(serviceId, data.services)
  const eligibleDoctors = useMemo(() => data.doctors.filter((doctor) => data.walkInSlots.some((item) =>
    item.doctorPublicId === doctor.publicId && item.servicePublicId === selectedServiceId)), [data, selectedServiceId])
  const [doctorId, setDoctorId] = useState(''); const [roomId, setRoomId] = useState(data.rooms[0]?.publicId ?? '')
  const [complaint, setComplaint] = useState(''); const [priority, setPriority] = useState(0); const [error, setError] = useState<unknown>(null)
  const [busy, setBusy] = useState(false); const [notice, setNotice] = useState('')
  const retry = useRef<{ payload: string; key: string } | null>(null)
  const selectedDoctorId = eligibleDoctors.some((item) => item.publicId === doctorId) ? doctorId : eligibleDoctors[0]?.publicId ?? ''
  const eligibleRooms = data.rooms.filter((room) => data.walkInSlots.some((slot) =>
    slot.servicePublicId === selectedServiceId && slot.doctorPublicId === selectedDoctorId && slot.roomPublicId === room.publicId))
  const selectedRoomId = scopedSelection(roomId, eligibleRooms)
  const nextSlot = data.walkInSlots.find((slot) => slot.servicePublicId === selectedServiceId
    && slot.doctorPublicId === selectedDoctorId && slot.roomPublicId === selectedRoomId)
  const search = async () => { if (patientQuery.trim().length < 2) return; setError(null); try {
    setPatients((await apiClient.reception.searchPatients(branchId, patientQuery.trim())).data)
  } catch (cause) { setError(cause) } }
  const create = async () => { if (!patient || !selectedServiceId || !selectedDoctorId || !selectedRoomId) return
    const body: CreateWalkInRequest = { branchPublicId: branchId, patientPublicId: patient.publicId,
      doctorPublicId: selectedDoctorId, roomPublicId: selectedRoomId, servicePublicId: selectedServiceId, priorityLevel: priority,
      ...(complaint.trim() ? { chiefComplaint: complaint.trim() } : {}) }
    const payload = JSON.stringify(body); if (!retry.current || retry.current.payload !== payload) retry.current = { payload, key: idempotencyKey() }
    setBusy(true); setError(null); setNotice(''); try { const response = await apiClient.reception.createWalkIn(body, retry.current.key)
      retry.current = null; setPatient(null); setPatients([]); setComplaint(''); refresh()
      setNotice(`Đã cấp số ${response.data.displayNumber}. Dùng “In phiếu” tại hàng đợi để giao bệnh nhân.`)
    } catch (cause) { setError(cause) } finally { setBusy(false) } }
  return <section className="panel walk-in-panel"><div className="detail-heading"><div><h2>Tiếp nhận walk-in</h2>
    <p>Chỉ tiếp nhận khi còn ô giờ của bác sĩ và phòng trong {data.branch.walkInMaxWaitMinutes} phút tới. Nếu đã kín, hẹn giờ khác để tránh chờ lâu.</p></div></div>
    <div className="inline-search"><label>Tìm bệnh nhân<input value={patientQuery} onChange={(event) => setPatientQuery(event.target.value)}
      placeholder="Mã BN, họ tên hoặc số điện thoại" /></label><button type="button" className="secondary"
        disabled={patientQuery.trim().length < 2} onClick={() => void search()}>Tìm</button></div>
    {patients.length > 0 && <div className="choice-list">{patients.map((item) => <button type="button" key={item.publicId}
      className={patient?.publicId === item.publicId ? 'selected-choice' : 'secondary'} onClick={() => setPatient(item)}>{item.fullName} · {item.code}</button>)}</div>}
    {patient && <div className="walk-in-fields"><label>Dịch vụ<select value={selectedServiceId} onChange={(event) => { setServiceId(event.target.value); setDoctorId('') }}>
      {data.services.map((item) => <option value={item.publicId} key={item.publicId}>{item.name} · {Number(item.priceAmount).toLocaleString('vi-VN')} ₫</option>)}</select></label>
      <label>Bác sĩ<select value={selectedDoctorId} onChange={(event) => setDoctorId(event.target.value)}>
        {!eligibleDoctors.length && <option value="">Chưa có bác sĩ có ô giờ trống</option>}{eligibleDoctors.map((item) =>
        <option value={item.publicId} key={item.publicId}>{item.fullName}</option>)}</select></label>
      <label>Phòng<select value={selectedRoomId} onChange={(event) => setRoomId(event.target.value)}>
        {!eligibleRooms.length && <option value="">Chưa có phòng có ô giờ trống</option>}{eligibleRooms.map((item) =>
        <option value={item.publicId} key={item.publicId}>{item.name}</option>)}</select></label>
      {nextSlot ? <p className="wide policy-note">Giờ khám gần nhất: {nextSlot.startTimeLocal}. Slot có thể thay đổi trước khi xác nhận.</p>
        : <p className="wide policy-note">{eligibleDoctors.length
          ? 'Bác sĩ và phòng này chưa có ô giờ trống trong giới hạn chờ.'
          : `Dịch vụ này chưa có bác sĩ với ô giờ trống trong ${data.branch.walkInMaxWaitMinutes} phút tới. Hãy chọn dịch vụ khác.`}</p>}
      <label>Ưu tiên<select value={priority} onChange={(event) => setPriority(Number(event.target.value))}>{Array.from({ length: 10 }, (_, value) =>
        <option value={value} key={value}>{value === 0 ? '0 · Thường' : value}</option>)}</select></label>
      <label className="wide">Lý do khám<input maxLength={1000} value={complaint} onChange={(event) => setComplaint(event.target.value)} /></label>
      <button type="button" disabled={busy || !selectedServiceId || !selectedDoctorId || !selectedRoomId} onClick={() => void create()}>{busy ? 'Đang cấp số…' : 'Tiếp nhận & cấp số'}</button></div>}
    {notice && <div className="form-success" role="status">{notice}</div>}
    {Boolean(error) && <div className="form-error" role="alert">{message(error)}</div>}
  </section>
}
