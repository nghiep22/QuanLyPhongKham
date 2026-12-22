import { ApiClientError } from '@clinic/generated-api-client'
import type { Arrival, ReceptionPatient, ReceptionWorkspace, RegisterArrivalRequest } from '@clinic/generated-api-types'
import { useEffect, useRef, useState } from 'react'
import { apiClient } from '../../shared/api/client'
import { clearPendingOperation, executeIdempotent, hasPendingOperation } from '../../shared/api/idempotent-operation'
import { arrivalTicketPrintDocument, openPrintDocument, openPrintWindow, registrationSlipPrintDocument } from '../../shared/printing'
import { CollapsiblePanel } from '../../shared/ui/collapsible-panel'
import { useAuth } from '../auth/auth-context'
import { patientIdentityIssue, receptionIdentityConflict } from './registration-validation'
import { ReceptionServicePicker } from './service-picker'
import { usePaymentConfirmation } from '../../shared/use-payment-confirmation'
import { arrivalChannels, laneName, useArrivalQueue, type ArrivalChannel } from './arrival-queue'

type Branch = ReceptionWorkspace['branch']
type PaymentMethod = RegisterArrivalRequest['paymentMethod']
const methods: Array<[PaymentMethod, string]> = [
  ['CASH', 'Tiền mặt'], ['BANK_TRANSFER', 'Chuyển khoản'], ['CARD', 'Thẻ'], ['EWALLET', 'Ví điện tử'], ['OTHER', 'Khác'],
]
const money = (value: string | number) => `${Number(value).toLocaleString('vi-VN')} ₫`
const errorText = (error: unknown) => error instanceof ApiClientError ? error.message
  : error instanceof Error ? error.message : 'Không thể kết nối hệ thống.'

export function RegistrationDesk({ branch, data, printedBy, refresh, focusedAppointmentId = '', onBusyChange, onDirtyChange }: {
  branch: Branch; data: ReceptionWorkspace; printedBy: string | null; refresh: () => void
  focusedAppointmentId?: string; onBusyChange?: (busy: boolean) => void
  onDirtyChange?: (dirty: boolean) => void
}) {
  const arrivals = useArrivalQueue(branch.publicId)
  const items = arrivals.data?.data ?? []
  const [selectedId, setSelectedId] = useState('')
  const [lane, setLane] = useState<ArrivalChannel>(() =>
    focusedAppointmentId || window.localStorage.getItem(`reception-lane:${branch.publicId}`) === 'ONLINE' ? 'ONLINE' : 'DIRECT')
  const laneItems = items.filter((item) => item.arrivalChannel === lane)
  const selected = laneItems.find((item) => item.publicId === selectedId && item.status === 'CALLED')
    ?? laneItems.find((item) => item.status === 'CALLED')
  const waiting = laneItems.filter((item) => item.status === 'WAITING')
  const pending = laneItems.filter((item) => item.status !== 'REGISTERED')
  const completed = laneItems.filter((item) => item.status === 'REGISTERED')
  const [busy, setBusy] = useState('')
  const [formBusy, setFormBusy] = useState(false)
  const [formDirty, setFormDirty] = useState(false)
  const working = Boolean(busy) || formBusy
  useEffect(() => { onBusyChange?.(working) }, [working, onBusyChange])
  useEffect(() => () => onBusyChange?.(false), [onBusyChange])
  const [error, setError] = useState<unknown>(null)
  const [notice, setNotice] = useState('')
  useEffect(() => { onDirtyChange?.(formDirty) }, [formDirty, onDirtyChange])
  useEffect(() => () => onDirtyChange?.(false), [onDirtyChange])
  const registrationFormRef = useRef<HTMLDivElement>(null)
  const activeId = selected?.publicId
  useEffect(() => {
    if (selectedId && activeId === selectedId) registrationFormRef.current?.scrollIntoView({ block: 'start' })
  }, [activeId, selectedId])
  const openRegistration = (publicId: string) => {
    setSelectedId(publicId)
    window.requestAnimationFrame(() => registrationFormRef.current?.scrollIntoView({ behavior: 'smooth', block: 'start' }))
  }
  const chooseLane = (value: ArrivalChannel) => {
    if (working || value === lane) return
    if (formDirty && !window.confirm('Hồ sơ đang nhập chưa được hoàn tất. Đổi quầy và bỏ nội dung làm hồ sơ này?')) return
    setLane(value); setSelectedId(''); setError(null); setNotice('')
    window.localStorage.setItem(`reception-lane:${branch.publicId}`, value)
  }
  const printArrival = (item: Pick<Arrival, 'displayNumber' | 'displayName' | 'arrivedAtUtc' | 'appointmentCode'>) =>
    openPrintDocument(arrivalTicketPrintDocument(branch, item, printedBy))
  const callNext = async () => {
    setBusy('call'); setError(null); setNotice('')
    try {
      const result = (await apiClient.registration.callNext(branch.publicId, lane)).data
      if (result) { setSelectedId(result.publicId); setNotice(`Đã gọi ${result.displayNumber} đến quầy đăng ký.`) }
      else setNotice('Không còn số đang chờ quầy.')
      refresh()
    } catch (cause) { setError(cause) }
    finally { setBusy('') }
  }
  const recall = async (item: Arrival) => {
    setBusy(item.publicId); setError(null); setNotice('')
    try { await apiClient.registration.recall(item.publicId)
      setNotice(`Đã gọi lại ${item.displayNumber}.`); refresh()
    } catch (cause) { setError(cause) } finally { setBusy('') }
  }
  const defer = async (item: Arrival) => {
    if (formDirty && !window.confirm('Chuyển lượt vắng xuống cuối hàng sẽ đóng hồ sơ đang nhập. Bạn muốn tiếp tục?')) return
    setBusy(item.publicId); setError(null); setNotice('')
    try { await apiClient.registration.defer(item.publicId)
      setSelectedId(''); setNotice(`Đã chuyển ${item.displayNumber} xuống cuối hàng ${laneName[item.arrivalChannel]}.`)
      refresh()
    } catch (cause) { setError(cause) } finally { setBusy('') }
  }
  const cancel = async (item: Arrival) => {
    const reason = window.prompt(`Lý do hủy số ${item.displayNumber} (ít nhất 10 ký tự):`)?.trim()
    if (!reason) return
    if (reason.length < 10) { setError(new Error('Lý do hủy phải có ít nhất 10 ký tự.')); return }
    setBusy(item.publicId); setError(null)
    try { await apiClient.registration.cancel(item.publicId, reason)
      if (selectedId === item.publicId) setSelectedId('')
      refresh()
    } catch (cause) { setError(cause) } finally { setBusy('') }
  }

  return <section className="registration-workspace" aria-label="Gọi số và đăng ký khám">
    <div className="registration-toolbar">
      <h2>{laneName[lane]}</h2>
      <div className="registration-mode" role="group" aria-label="Chọn quầy tiếp nhận">
        {arrivalChannels.map((value) => <button key={value} type="button"
          className={lane === value ? 'active' : ''} aria-pressed={lane === value} disabled={working}
          onClick={() => chooseLane(value)}>{laneName[value]} · {items.filter((item) => item.arrivalChannel === value && item.status === 'WAITING').length} chờ</button>)}
      </div>
    </div>
    {notice && <div className="form-success" role="status">{notice}</div>}
    {Boolean(error) && <div className="form-error" role="alert">{errorText(error)}</div>}
    <div className="registration-toolbar registration-queue-heading">
      <h2>{waiting.length} người đang chờ</h2>
      <button type="button" disabled={working || arrivals.isError || !waiting.length || Boolean(selected)}
        onClick={() => void callNext()}>{busy === 'call' ? 'Đang gọi…' : 'Gọi số tiếp theo'}</button>
    </div>
    {selected && <div className="registration-current" role="status"><div>
      <span className="eyebrow">ĐANG GỌI ĐẾN QUẦY</span><strong>{selected.displayNumber}</strong>
      {selected.displayName && <span>{selected.displayName}</span>}
      {selected.identityLast4 && <span>CCCD ••••{selected.identityLast4}</span>}
      <small>Đã gọi {selected.callCount} lần</small></div><div className="registration-current-actions">
      <button type="button" className="secondary" disabled={working} onClick={() => void recall(selected)}>Gọi lại</button>
      <button type="button" className="secondary" disabled={working} onClick={() => void defer(selected)}>Vắng mặt · đưa xuống cuối</button>
      <button type="button" disabled={working} onClick={() => openRegistration(selected.publicId)}>Làm hồ sơ</button>
    </div></div>}
    {arrivals.isLoading && <p>Đang tải số đã phát…</p>}
    {arrivals.error && <div className="form-error" role="alert">{errorText(arrivals.error)}</div>}
    <div className="registration-desk-grid"><div className="registration-desk-lists">
    <CollapsiblePanel title={`Hàng chờ · ${laneName[lane]}`} detail={`${pending.length} số`} scrollable>
    <div className="registration-list">
      {pending.map((item) => <article key={item.publicId}
        className={`registration-list-item${selected?.publicId === item.publicId ? ' selected' : ''}`}>
        <strong>{item.displayNumber}</strong><div>{item.displayName && <b>{item.displayName}</b>}
          <small>{item.appointmentCode ? `Lịch ${item.appointmentCode}` : 'Khách đến trực tiếp'} ·
            {item.status === 'WAITING' ? ' Chờ gọi' : item.status === 'CALLED' ? ' Đã gọi đến quầy' : ' Đã đăng ký'}</small></div>
        <div className="registration-row-actions">
          <button type="button" className="secondary" onClick={() => printArrival(item)}>In số</button>
          {item.status === 'CALLED' && <button type="button" className="secondary"
            onClick={() => openRegistration(item.publicId)}>Làm hồ sơ</button>}
          <button type="button" className="danger-link"
            disabled={working} onClick={() => void cancel(item)}>Hủy</button>
        </div>
      </article>)}
      {!arrivals.isLoading && !pending.length && <p>Không còn số chờ tại quầy này.</p>}
    </div></CollapsiblePanel>
    <CollapsiblePanel title="Đã đăng ký" detail={`${completed.length} số`} defaultOpen={false} scrollable>
      <div className="registration-list">{completed.map((item) => <article key={item.publicId} className="registration-list-item">
        <strong>{item.displayNumber}</strong><div><b>{item.displayName}</b><small>Đã chuyển sang hàng chờ khám</small></div>
        <div className="registration-row-actions"><button type="button" className="secondary"
          onClick={() => printArrival(item)}>In lại số</button></div>
      </article>)}{!completed.length && <p>Chưa có lượt hoàn tất.</p>}</div>
    </CollapsiblePanel></div>
    {selected?.status === 'CALLED' && <div ref={registrationFormRef} className="registration-form-anchor">
      <RegistrationForm key={selected.publicId} arrival={selected}
        branch={branch} data={data} printedBy={printedBy} refresh={refresh} onBusyChange={setFormBusy} onDirtyChange={setFormDirty}
        onRegistered={setNotice} />
    </div>}
    {!selected && <div className="registration-empty-form">Gọi số kế tiếp để mở hồ sơ và hoàn tất tiếp nhận.</div>}
    </div>
  </section>
}

function RegistrationForm({ arrival, branch, data, printedBy, refresh, onBusyChange, onDirtyChange, onRegistered }: {
  arrival: Arrival; branch: Branch; data: ReceptionWorkspace; printedBy: string | null; refresh: () => void
  onBusyChange: (busy: boolean) => void
  onDirtyChange: (dirty: boolean) => void
  onRegistered: (message: string) => void
}) {
  const { user } = useAuth()
  const [query, setQuery] = useState('')
  const [matches, setMatches] = useState<ReceptionPatient[]>([])
  const [searching, setSearching] = useState(false)
  const searchVersion = useRef(0)
  const [patientId, setPatientId] = useState(arrival.patientPublicId ?? '')
  const [chosenPatient, setChosenPatient] = useState<ReceptionPatient | null>(null)
  const [identityConfirmed, setIdentityConfirmed] = useState(false)
  const identityConflict = receptionIdentityConflict(arrival.identityLast4, chosenPatient?.nationalIdLast4)
  const [newPatient, setNewPatient] = useState(false)
  const [fullName, setFullName] = useState(arrival.displayName)
  const [dateOfBirth, setDateOfBirth] = useState('')
  const [gender, setGender] = useState<'MALE' | 'FEMALE' | 'OTHER'>('OTHER')
  const [nationalId, setNationalId] = useState('')
  const [phone, setPhone] = useState('')
  const [serviceId, setServiceId] = useState('')
  const [complaint, setComplaint] = useState('')
  const [priority, setPriority] = useState(0)
  const [paymentMethod, setPaymentMethod] = useState<PaymentMethod>('CASH')
  const [transactionId, setTransactionId] = useState('')
  const dirty = Boolean(query || chosenPatient || newPatient || dateOfBirth || nationalId || phone || serviceId || complaint || transactionId || identityConfirmed)
  useEffect(() => { onDirtyChange(dirty) }, [dirty, onDirtyChange])
  useEffect(() => () => onDirtyChange(false), [onDirtyChange])
  const [busy, setBusy] = useState(false)
  useEffect(() => { onBusyChange(busy) }, [busy, onBusyChange])
  useEffect(() => () => onBusyChange(false), [onBusyChange])
  const [error, setError] = useState<unknown>(null)
  const [notice, setNotice] = useState('')
  const [reconciled, setReconciled] = useState(false)
  const scope = `${user?.publicId}:reception:register:${arrival.publicId}`
  const pendingPayment = hasPendingOperation(scope)
  const appointment = data.appointments.find((item) => item.publicId === arrival.appointmentPublicId)
  const walkIn = !arrival.appointmentPublicId
  const selectedServiceId = walkIn ? serviceId : appointment?.service.publicId ?? ''
  const assignedRoom = data.walkInRooms?.find((room) => room.servicePublicId === selectedServiceId)
  const fee = data.services.find((item) => item.publicId === selectedServiceId)?.priceAmount
  const hasFee = fee != null && fee !== '' && Number.isFinite(Number(fee)) && Number(fee) >= 0
  const paymentRequired = hasFee && Number(fee) > 0
  const [paid, setPaid] = usePaymentConfirmation(hasFee ? {
    branchId: branch.publicId, subjectId: arrival.publicId, patientId, serviceId: selectedServiceId,
    amount: fee!, method: paymentMethod, externalTransactionId: transactionId,
  } : null)
  const search = async () => {
    if (query.trim().length < 2) return
    const version = ++searchVersion.current
    setSearching(true)
    setError(null)
    try { const result = await apiClient.reception.searchPatients(branch.publicId, query.trim())
      if (version === searchVersion.current) setMatches(result.data)
    } catch (cause) { if (version === searchVersion.current) setError(cause) }
    finally { if (version === searchVersion.current) setSearching(false) }
  }
  const createPatient = async () => {
    const issue = patientIdentityIssue(dateOfBirth, nationalId, arrival.identityLast4, branch.businessDate)
    if (issue) { setError(new Error(issue)); return }
    setBusy(true); setError(null)
    try {
      const body = { branchPublicId: branch.publicId, fullName: fullName.trim(), dateOfBirth,
        gender, ...(nationalId.trim() ? { nationalId: nationalId.trim() } : {}), ...(phone.trim() ? { phone: phone.trim() } : {}) }
      const duplicates = (await apiClient.patients.duplicates(body)).data
      if (duplicates.length) {
        setError(new Error('Đã có hồ sơ giống thông tin vừa nhập. Hãy tìm và chọn hồ sơ cũ.'))
        setMatches(duplicates.map((item) => ({ publicId: item.publicId, code: item.code,
          fullName: item.fullName, dateOfBirth: item.dateOfBirth, gender: item.gender, phone: item.phone,
          nationalIdLast4: item.nationalIdLast4 })))
        return
      }
      const created = (await apiClient.patients.create(body)).data
      setPatientId(created.publicId); setNewPatient(false); setPaid(false)
      setChosenPatient(created); setIdentityConfirmed(false)
      setNotice(`Đã tạo hồ sơ ${created.code} cho ${created.fullName}.`)
    } catch (cause) { setError(cause) } finally { setBusy(false) }
  }
  const register = async () => {
    if (busy || !patientId || identityConflict || !identityConfirmed || !selectedServiceId || !hasFee || (walkIn && !assignedRoom)
      || (paymentRequired && (!paid || (paymentMethod !== 'CASH' && !transactionId.trim())))) return
    const body: RegisterArrivalRequest = {
      expectedAmount: Number(fee), patientPublicId: patientId, priorityLevel: priority, paymentMethod: paymentRequired ? paymentMethod : 'CASH',
      ...(walkIn && assignedRoom ? {
        servicePublicId: selectedServiceId, ...(complaint.trim() ? { chiefComplaint: complaint.trim() } : {}) } : {}),
      ...(paymentRequired && paymentMethod !== 'CASH' ? { externalTransactionId: transactionId.trim() } : {}),
    }
    setBusy(true); setError(null); setNotice(''); setReconciled(false)
    const target = openPrintWindow()
    let printed = false
    try {
      const result = (await executeIdempotent(scope, body,
        (key) => apiClient.registration.register(arrival.publicId, body, key))).data
      const completed = `Đã đăng ký số ${result.displayNumber} và thu ${money(result.paymentAmount)}.`
      try {
        const [workspace, arrivals] = await Promise.all([
          apiClient.reception.get(branch.publicId), apiClient.registration.list(branch.publicId),
        ])
        const ticket = workspace.data.queue.find((item) => item.publicId === result.queueTicketPublicId)
        const updated = arrivals.data.find((item) => item.publicId === arrival.publicId)
        if (ticket) printed = openPrintDocument(registrationSlipPrintDocument(branch, ticket,
          updated?.paymentNumber ? { number: updated.paymentNumber, amount: result.paymentAmount } : null, printedBy), target)
        onRegistered(printed ? completed : `${completed} In lại phiếu tại hàng chờ khám.`)
      } catch {
        onRegistered(`${completed} Chưa tải được phiếu in. In lại tại hàng chờ khám.`)
      } finally { refresh() }
    } catch (cause) {
      setError(cause)
      if (cause instanceof ApiClientError && cause.code === 'REGISTRATION_PRICE_CHANGED') { setPaid(false); refresh() }
    } finally { if (!printed) target?.close(); setBusy(false) }
  }
  const reconcilePayment = async () => {
    if (busy || !pendingPayment) return
    setBusy(true); setError(null); setReconciled(false)
    try {
      const latest = (await apiClient.registration.list(branch.publicId)).data
        .find((item) => item.publicId === arrival.publicId)
      if (latest?.status === 'REGISTERED') {
        clearPendingOperation(scope)
        onRegistered(`Số ${latest.displayNumber} đã đăng ký. In lại phiếu tại hàng chờ khám.`)
        refresh()
      } else if (latest?.status === 'CALLED') setReconciled(true)
      else setError(new Error('Số tiếp nhận đã thay đổi. Tải lại hàng chờ và đối chiếu khoản thu trước khi tiếp tục.'))
    } catch (cause) { setError(cause) } finally { setBusy(false) }
  }
  return <section className="registration-form" aria-label={`Làm hồ sơ số ${arrival.displayNumber}`}>
    <div className="registration-toolbar"><div><span className="eyebrow">LÀM HỒ SƠ VÀ ĐĂNG KÝ KHÁM</span>
      <h2>{arrival.displayNumber}{arrival.displayName ? ` · ${arrival.displayName}` : ''}</h2></div>
      <span className="status">{walkIn ? 'Đến trực tiếp' : `Lịch ${arrival.appointmentCode}`}</span></div>
    {!walkIn && appointment && <p>{appointment.service.name} · {appointment.doctor.fullName} ·
      {appointment.room.name} · {appointment.startTimeLocal}</p>}
    {!walkIn && !appointment && <div className="form-error" role="alert">Lịch hẹn đã thay đổi. Tải lại trước khi đăng ký.</div>}
    <fieldset className="registration-inputs" disabled={busy}>
    {walkIn && <div className="registration-patient">
      <div className="inline-search"><label>Tìm hồ sơ theo CCCD, mã, tên hoặc điện thoại
        <input value={query} onChange={(event) => { searchVersion.current++; setQuery(event.target.value)
          setMatches([]); setPatientId(''); setChosenPatient(null); setIdentityConfirmed(false); setSearching(false); setPaid(false) }}
          onKeyDown={(event) => { if (event.key === 'Enter') { event.preventDefault(); void search() } }} /></label>
        <button type="button" className="secondary" disabled={searching || query.trim().length < 2}
          onClick={() => void search()}>{searching ? 'Đang tìm…' : 'Tìm'}</button></div>
      {matches.length > 0 && <div className="choice-list">{matches.map((item) => <button type="button"
        key={item.publicId} className={patientId === item.publicId ? 'selected-choice' : 'secondary'}
        onClick={() => { setPatientId(item.publicId); setChosenPatient(item); setIdentityConfirmed(false); setNewPatient(false); setPaid(false); setError(null) }}>
        {item.fullName} · {item.code} · {item.dateOfBirth}</button>)}</div>}
      <button type="button" className="secondary" onClick={() => {
        if (!newPatient && !fullName && matches.length === 0 && /^[\p{L} .'-]+$/u.test(query.trim())) setFullName(query.trim())
        setNewPatient(!newPatient)
      }}>
        {newPatient ? 'Đóng tạo hồ sơ' : 'Tạo hồ sơ mới'}</button>
      {newPatient && <div className="registration-fields"><label>Họ và tên<input value={fullName} maxLength={200}
        onChange={(event) => setFullName(event.target.value)} /></label><label>Ngày sinh<input type="date" max={branch.businessDate} value={dateOfBirth}
        onChange={(event) => setDateOfBirth(event.target.value)} /></label>
        <label>Giới tính<select value={gender} onChange={(event) => setGender(event.target.value as typeof gender)}>
          <option value="MALE">Nam</option><option value="FEMALE">Nữ</option><option value="OTHER">Khác / chưa khai báo</option>
        </select></label>
        <label>Số định danh (nếu có)<input value={nationalId} maxLength={30}
          onChange={(event) => setNationalId(event.target.value)} /></label>
        <label>Điện thoại<input value={phone} maxLength={20} onChange={(event) => setPhone(event.target.value)} /></label>
        <button type="button" disabled={fullName.trim().length < 2} onClick={() => void createPatient()}>Lưu hồ sơ</button></div>}
    </div>}
    {patientId && <div className="registration-identity-review">
      <h3>Đối chiếu người bệnh</h3>
      <strong>{chosenPatient?.fullName ?? appointment?.patient.fullName ?? arrival.displayName}</strong>
      <p>Mã hồ sơ: {chosenPatient?.code ?? appointment?.patient.code ?? 'Hồ sơ theo lịch hẹn'}
        {chosenPatient && ` · Ngày sinh: ${chosenPatient.dateOfBirth} · Điện thoại: ${chosenPatient.phone ?? 'Chưa khai báo'}`}</p>
      {identityConflict && <div className="form-error" role="alert">{identityConflict}</div>}
      <label className="checkbox"><input type="checkbox" disabled={Boolean(identityConflict)} checked={identityConfirmed && !identityConflict} onChange={(event) => {
        setIdentityConfirmed(event.target.checked); setPaid(false)
      }} />Đã đối chiếu đúng người bệnh và thông tin hồ sơ</label>
    </div>}
    {patientId && <div className="registration-fields">
      {walkIn && <><ReceptionServicePicker data={data} value={selectedServiceId}
        onChange={(id) => { setServiceId(id); setPaid(false) }} />
        <div className="registration-assigned-room"><span>Phòng được xếp</span>
          <strong>{assignedRoom?.roomName ?? (selectedServiceId ? 'Chưa có phòng đang nhận dịch vụ' : 'Chọn dịch vụ để tự xếp phòng')}</strong>
          {assignedRoom && <p>Vị trí: {assignedRoom.roomLocation ?? 'Liên hệ quầy tiếp nhận để được hướng dẫn'}</p>}
          <small>{assignedRoom ? `${assignedRoom.doctorName} · ${assignedRoom.pendingCount} lượt đang chờ hoặc khám` :
            'Phòng phải được cấu hình đúng dịch vụ và có bác sĩ phụ trách.'}</small>
          {assignedRoom && <small>Tiếp nhận theo hàng chờ, không phụ thuộc lịch hẹn. Phòng được xác nhận lại khi hoàn tất.</small>}</div>
        <label>Lý do khám<input value={complaint} maxLength={1000} onChange={(event) => setComplaint(event.target.value)} /></label></>}
      <label>Ưu tiên<select value={priority} onChange={(event) => setPriority(Number(event.target.value))}>
        {Array.from({ length: 10 }, (_, index) => <option key={index} value={index}>
          {index === 0 ? 'Thường' : `Ưu tiên ${index}`}</option>)}</select></label>
      {paymentRequired && <label>Thu tiền bằng<select value={paymentMethod} onChange={(event) => { setPaymentMethod(event.target.value as PaymentMethod); setPaid(false) }}>
        {methods.map(([value, label]) => <option key={value} value={value}>{label}</option>)}</select></label>}
      {paymentRequired && paymentMethod !== 'CASH' && <label>Mã giao dịch<input value={transactionId} maxLength={150}
        onChange={(event) => { setTransactionId(event.target.value); setPaid(false) }} /></label>}
    </div>}
    {patientId && selectedServiceId && <div className="registration-payment"><strong>Phí dịch vụ tiếp nhận: {hasFee ? money(fee!) : 'Chưa có giá — tải lại trước khi tiếp nhận'}</strong>
      {paymentRequired ? <label><input type="checkbox" disabled={!identityConfirmed || Boolean(identityConflict)} checked={paid && !identityConflict} onChange={(event) => setPaid(event.target.checked)} />
        Đã nhận tiền dịch vụ và đối chiếu phương thức thanh toán</label> : hasFee && <p>Dịch vụ không thu phí. Xác minh hồ sơ rồi hoàn tất đăng ký.</p>}
      <button type="button" disabled={busy || Boolean(identityConflict) || !identityConfirmed || (paymentRequired && !paid) || !hasFee || (!walkIn && !appointment)
        || (walkIn && !assignedRoom)
        || (paymentRequired && paymentMethod !== 'CASH' && !transactionId.trim())}
        onClick={() => void register()}>{busy ? 'Đang đăng ký…' : 'Hoàn tất & in phiếu khám'}</button></div>}
    </fieldset>
    {pendingPayment && <div className="panel" role="status"><p>Giao dịch đăng ký trước chưa rõ kết quả. Thử lại đúng thông tin cũ hoặc tải lại để đối chiếu.</p>
      <div className="action-row"><button type="button" className="secondary" disabled={busy} onClick={() => void reconcilePayment()}>
        Tải lại để đối chiếu</button>
      {reconciled && <button type="button" className="secondary" disabled={busy} onClick={() => {
        if (!window.confirm('Số vẫn đang chờ đăng ký. Bạn đã đối chiếu khoản thu thực tế và muốn nhập lại giao dịch?')) return
        clearPendingOperation(scope); setReconciled(false); setPaid(false); setError(null)
      }}>Đã đối chiếu, nhập lại giao dịch</button>}</div></div>}
    {notice && <div className="form-success" role="status">{notice}</div>}
    {Boolean(error) && <div className="form-error" role="alert">{errorText(error)}</div>}
  </section>
}
