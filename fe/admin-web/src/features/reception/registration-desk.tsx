import { ApiClientError } from '@clinic/generated-api-client'
import type { Arrival, ReceptionPatient, ReceptionWorkspace, RegisterArrivalRequest } from '@clinic/generated-api-types'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useRef, useState } from 'react'
import { apiClient } from '../../shared/api/client'
import { arrivalTicketPrintDocument, openPrintDocument, registrationSlipPrintDocument } from '../../shared/printing'
import { CollapsiblePanel } from '../../shared/ui/collapsible-panel'

type Branch = ReceptionWorkspace['branch']
type PaymentMethod = RegisterArrivalRequest['paymentMethod']
type ArrivalChannel = Arrival['arrivalChannel']
const laneName: Record<ArrivalChannel, string> = { DIRECT: 'Đến trực tiếp', ONLINE: 'Đã đặt online' }
const methods: Array<[PaymentMethod, string]> = [
  ['CASH', 'Tiền mặt'], ['BANK_TRANSFER', 'Chuyển khoản'], ['CARD', 'Thẻ'], ['EWALLET', 'Ví điện tử'], ['OTHER', 'Khác'],
]
const money = (value: string | number) => `${Number(value).toLocaleString('vi-VN')} ₫`
const errorText = (error: unknown) => error instanceof ApiClientError ? error.message
  : error instanceof Error ? error.message : 'Không thể kết nối hệ thống.'
const key = () => crypto.randomUUID()

export function RegistrationDesk({ branch, data, printedBy, refresh }: {
  branch: Branch; data: ReceptionWorkspace; printedBy: string | null; refresh: () => void
}) {
  const client = useQueryClient()
  const arrivals = useQuery({ queryKey: ['reception-arrivals', branch.publicId],
    queryFn: () => apiClient.registration.list(branch.publicId), refetchInterval: 10_000 })
  const items = arrivals.data?.data ?? []
  const [selectedId, setSelectedId] = useState('')
  const [lane, setLane] = useState<ArrivalChannel>(() =>
    window.localStorage.getItem(`reception-lane:${branch.publicId}`) === 'ONLINE' ? 'ONLINE' : 'DIRECT')
  const [appointmentQuery, setAppointmentQuery] = useState('')
  const laneItems = items.filter((item) => item.arrivalChannel === lane)
  const selected = laneItems.find((item) => item.publicId === selectedId && item.status === 'CALLED')
    ?? laneItems.find((item) => item.status === 'CALLED')
  const waiting = laneItems.filter((item) => item.status === 'WAITING')
  const pending = laneItems.filter((item) => item.status !== 'REGISTERED')
  const completed = laneItems.filter((item) => item.status === 'REGISTERED')
  const appointmentTerm = appointmentQuery.trim().toLowerCase()
  const onlineAppointments = data.appointments.filter((item) => !appointmentTerm
    || item.code.toLowerCase().includes(appointmentTerm)
    || item.patient.fullName.toLowerCase().includes(appointmentTerm))
  const [busy, setBusy] = useState('')
  const [error, setError] = useState<unknown>(null)
  const [notice, setNotice] = useState('')
  const [appointmentId, setAppointmentId] = useState('')
  const [name, setName] = useState('')
  const [last4, setLast4] = useState('')
  const issueRetry = useRef<{ payload: string; key: string } | null>(null)
  const registrationFormRef = useRef<HTMLDivElement>(null)
  const openRegistration = (publicId: string) => {
    setSelectedId(publicId)
    window.requestAnimationFrame(() => registrationFormRef.current?.scrollIntoView({ behavior: 'smooth', block: 'start' }))
  }
  const chooseLane = (value: ArrivalChannel) => {
    setLane(value); setSelectedId(''); setError(null); setNotice('')
    window.localStorage.setItem(`reception-lane:${branch.publicId}`, value)
  }
  const refreshAll = () => {
    void client.invalidateQueries({ queryKey: ['reception-arrivals', branch.publicId] })
    refresh()
  }
  const printArrival = (item: Pick<Arrival, 'displayNumber' | 'displayName' | 'arrivedAtUtc' | 'appointmentCode'>) =>
    openPrintDocument(arrivalTicketPrintDocument(branch, item, printedBy))
  const issue = async () => {
    const online = data.appointments.find((item) => item.publicId === appointmentId)
    if (lane === 'ONLINE' && !online) { setError(new Error('Chọn lịch online đã xác nhận trong hôm nay.')); return }
    if (lane === 'DIRECT' && name.trim().length < 2) { setError(new Error('Nhập tên người đến khám.')); return }
    if (last4 && !/^\d{4}$/.test(last4)) { setError(new Error('Nhập đúng 4 số cuối CCCD.')); return }
    const body = { branchPublicId: branch.publicId, ...(lane === 'ONLINE'
      ? { appointmentPublicId: online!.publicId } : { displayName: name.trim() }),
    ...(last4 ? { identityLast4: last4 } : {}) }
    const payload = JSON.stringify(body)
    if (!issueRetry.current || issueRetry.current.payload !== payload) issueRetry.current = { payload, key: key() }
    setBusy('issue'); setError(null); setNotice('')
    try {
      const result = (await apiClient.registration.issue(body, issueRetry.current.key)).data
      issueRetry.current = null
      setName(''); setLast4(''); setAppointmentId(''); setAppointmentQuery('')
      setNotice(`Đã phát số ${result.displayNumber}. In phiếu và giao cho người đến khám.`)
      const latest = (await apiClient.registration.list(branch.publicId)).data.find((item) => item.publicId === result.publicId)
      if (latest) printArrival(latest)
      refreshAll()
    } catch (cause) { setError(cause) }
    finally { setBusy('') }
  }
  const callNext = async () => {
    setBusy('call'); setError(null); setNotice('')
    try {
      const result = (await apiClient.registration.callNext(branch.publicId, lane)).data
      if (result) { setSelectedId(result.publicId); setNotice(`Đã gọi ${result.displayNumber} đến quầy đăng ký.`) }
      else setNotice('Không còn số đang chờ quầy.')
      refreshAll()
    } catch (cause) { setError(cause) }
    finally { setBusy('') }
  }
  const recall = async (item: Arrival) => {
    setBusy(item.publicId); setError(null); setNotice('')
    try { await apiClient.registration.recall(item.publicId)
      setNotice(`Đã gọi lại ${item.displayNumber}.`); refreshAll()
    } catch (cause) { setError(cause) } finally { setBusy('') }
  }
  const defer = async (item: Arrival) => {
    setBusy(item.publicId); setError(null); setNotice('')
    try { await apiClient.registration.defer(item.publicId)
      setSelectedId(''); setNotice(`Đã chuyển ${item.displayNumber} xuống cuối hàng ${laneName[item.arrivalChannel]}.`)
      refreshAll()
    } catch (cause) { setError(cause) } finally { setBusy('') }
  }
  const cancel = async (item: Arrival) => {
    const reason = window.prompt(`Lý do hủy số ${item.displayNumber} (ít nhất 10 ký tự):`)?.trim()
    if (!reason) return
    setBusy(item.publicId); setError(null)
    try { await apiClient.registration.cancel(item.publicId, reason)
      if (selectedId === item.publicId) setSelectedId('')
      refreshAll()
    } catch (cause) { setError(cause) } finally { setBusy('') }
  }

  return <section className="registration-workspace" aria-label="Đăng ký khám tại quầy">
    <div className="registration-toolbar">
      <div><span className="eyebrow">QUẦY TIẾP NHẬN</span><h2>{laneName[lane]}</h2>
        <p>Mỗi quầy có dãy số và hàng chờ riêng. Số đã cấp được giữ đến khi bệnh nhân vào phòng khám.</p></div>
      <div className="registration-mode" role="group" aria-label="Chọn quầy tiếp nhận">
        {(['DIRECT', 'ONLINE'] as const).map((value) => <button key={value} type="button"
          className={lane === value ? 'active' : ''} aria-pressed={lane === value} disabled={Boolean(busy)}
          onClick={() => chooseLane(value)}>{laneName[value]} · {items.filter((item) => item.arrivalChannel === value && item.status === 'WAITING').length} chờ</button>)}
      </div>
    </div>
    <div className="registration-toolbar registration-queue-heading">
      <div><span className="eyebrow">BƯỚC 1 · PHÁT SỐ</span><h2>{lane === 'DIRECT' ? 'Nhận CCCD và phát số' : 'Xác nhận lịch và phát số'}</h2></div>
    </div>
    <div className="registration-issue">
      {lane === 'ONLINE' ? <div className="registration-appointment-picker">
        <label>Tìm mã lịch hoặc tên người bệnh<input value={appointmentQuery} maxLength={100}
          onChange={(event) => { setAppointmentQuery(event.target.value); setAppointmentId(''); issueRetry.current = null }}
          placeholder="Nhập mã lịch hoặc họ tên" /></label>
        <label>Lịch đã xác nhận<select value={appointmentId}
        onChange={(event) => { setAppointmentId(event.target.value); issueRetry.current = null }}>
        <option value="">Chọn lịch của người đang có mặt</option>
        {onlineAppointments.map((item) => <option key={item.publicId} value={item.publicId}>
          {item.startTimeLocal} · {item.patient.fullName} · {item.code}</option>)}
      </select></label></div> : <label>Tên trên giấy tờ<input value={name} maxLength={200}
        onChange={(event) => { setName(event.target.value); issueRetry.current = null }} placeholder="Họ và tên người đến khám" /></label>}
      <label>4 số cuối CCCD<input value={last4} inputMode="numeric" maxLength={4} pattern="[0-9]{4}"
        onChange={(event) => { setLast4(event.target.value.replace(/\D/g, '')); issueRetry.current = null }}
        placeholder="Đối chiếu trên giấy tờ" /></label>
      <button type="button" disabled={Boolean(busy) || (lane === 'ONLINE' ? !appointmentId : name.trim().length < 2)}
        onClick={() => void issue()}>{busy === 'issue' ? 'Đang phát…' : 'Phát số & in phiếu'}</button>
    </div>
    {lane === 'ONLINE' && <p className="registration-hint">Mã đặt lịch chỉ giữ chỗ; số thứ tự được cấp khi bệnh nhân đến quầy online.</p>}
    {notice && <div className="form-success" role="status">{notice}</div>}
    {Boolean(error) && <div className="form-error" role="alert">{errorText(error)}</div>}
    <div className="registration-toolbar registration-queue-heading">
      <div><span className="eyebrow">BƯỚC 2 · GỌI QUẦY</span><h2>{waiting.length} người đang chờ · {laneName[lane]}</h2></div>
      <button type="button" disabled={Boolean(busy) || !waiting.length || Boolean(selected)}
        onClick={() => void callNext()}>{busy === 'call' ? 'Đang gọi…' : 'Gọi số kế tiếp'}</button>
    </div>
    {selected && <div className="registration-current" role="status"><div>
      <span className="eyebrow">ĐANG GỌI ĐẾN QUẦY</span><strong>{selected.displayNumber}</strong>
      <span>{selected.displayName}{selected.identityLast4 ? ` · CCCD ••••${selected.identityLast4}` : ''}</span>
      <small>Đã gọi {selected.callCount} lần</small></div><div className="registration-current-actions">
      <button type="button" className="secondary" disabled={Boolean(busy)} onClick={() => void recall(selected)}>Gọi lại</button>
      <button type="button" className="secondary" disabled={Boolean(busy)} onClick={() => void defer(selected)}>Vắng mặt · đưa xuống cuối</button>
      <button type="button" disabled={Boolean(busy)} onClick={() => openRegistration(selected.publicId)}>Làm hồ sơ</button>
    </div></div>}
    {arrivals.isLoading && <p>Đang tải số đã phát…</p>}
    {arrivals.error && <div className="form-error" role="alert">{errorText(arrivals.error)}</div>}
    <div className="registration-desk-grid"><div className="registration-desk-lists">
    <CollapsiblePanel title={`Hàng chờ · ${laneName[lane]}`} detail={`${pending.length} số`}>
    <div className="registration-list">
      {pending.map((item) => <article key={item.publicId}
        className={`registration-list-item${selected?.publicId === item.publicId ? ' selected' : ''}`}>
        <strong>{item.displayNumber}</strong><div><b>{item.displayName}</b>
          <small>{item.appointmentCode ? `Lịch ${item.appointmentCode}` : 'Nộp CCCD'} ·
            {item.status === 'WAITING' ? ' Chờ gọi' : item.status === 'CALLED' ? ' Đã gọi đến quầy' : ' Đã đăng ký'}</small></div>
        <div className="registration-row-actions">
          <button type="button" className="secondary" onClick={() => printArrival(item)}>In số</button>
          {item.status === 'CALLED' && <button type="button" className="secondary"
            onClick={() => openRegistration(item.publicId)}>Làm hồ sơ</button>}
          <button type="button" className="danger-link"
            disabled={Boolean(busy)} onClick={() => void cancel(item)}>Hủy</button>
        </div>
      </article>)}
      {!arrivals.isLoading && !pending.length && <p>Không còn số chờ tại quầy này.</p>}
    </div></CollapsiblePanel>
    <CollapsiblePanel title="Đã đăng ký" detail={`${completed.length} số`} defaultOpen={false}>
      <div className="registration-list">{completed.map((item) => <article key={item.publicId} className="registration-list-item">
        <strong>{item.displayNumber}</strong><div><b>{item.displayName}</b><small>Đã chuyển sang hàng chờ khám</small></div>
        <div className="registration-row-actions"><button type="button" className="secondary"
          onClick={() => printArrival(item)}>In lại số</button></div>
      </article>)}{!completed.length && <p>Chưa có lượt hoàn tất.</p>}</div>
    </CollapsiblePanel></div>
    {selected?.status === 'CALLED' && <div ref={registrationFormRef} className="registration-form-anchor">
      <RegistrationForm key={selected.publicId} arrival={selected}
        branch={branch} data={data} printedBy={printedBy} refresh={refreshAll} />
    </div>}
    {!selected && <div className="registration-empty-form">Gọi số kế tiếp để mở hồ sơ và hoàn tất tiếp nhận.</div>}
    </div>
  </section>
}

function RegistrationForm({ arrival, branch, data, printedBy, refresh }: {
  arrival: Arrival; branch: Branch; data: ReceptionWorkspace; printedBy: string | null; refresh: () => void
}) {
  const [query, setQuery] = useState('')
  const [matches, setMatches] = useState<ReceptionPatient[]>([])
  const [searching, setSearching] = useState(false)
  const searchVersion = useRef(0)
  const [patientId, setPatientId] = useState(arrival.patientPublicId ?? '')
  const [newPatient, setNewPatient] = useState(false)
  const [dateOfBirth, setDateOfBirth] = useState('')
  const [gender, setGender] = useState<'MALE' | 'FEMALE' | 'OTHER'>('MALE')
  const [nationalId, setNationalId] = useState('')
  const [phone, setPhone] = useState('')
  const [serviceId, setServiceId] = useState('')
  const [complaint, setComplaint] = useState('')
  const [priority, setPriority] = useState(0)
  const [paymentMethod, setPaymentMethod] = useState<PaymentMethod>('CASH')
  const [transactionId, setTransactionId] = useState('')
  const [paid, setPaid] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const [notice, setNotice] = useState('')
  const retry = useRef<{ payload: string; key: string } | null>(null)
  const appointment = data.appointments.find((item) => item.publicId === arrival.appointmentPublicId)
  const walkIn = !arrival.appointmentPublicId
  const selectedServiceId = walkIn ? serviceId : appointment?.service.publicId ?? ''
  const nextSlot = data.walkInSlots.find((slot) => slot.servicePublicId === selectedServiceId)
  const assignedRoom = data.rooms.find((room) => room.publicId === nextSlot?.roomPublicId)
  const fee = data.services.find((item) => item.publicId === selectedServiceId)?.priceAmount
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
    if (!dateOfBirth || nationalId.length < 9 || (arrival.identityLast4 && !nationalId.endsWith(arrival.identityLast4))) {
      setError(new Error('Nhập ngày sinh và CCCD khớp 4 số cuối đã đối chiếu.')); return
    }
    setBusy(true); setError(null)
    try {
      const body = { branchPublicId: branch.publicId, fullName: arrival.displayName, dateOfBirth,
        gender, nationalId, ...(phone.trim() ? { phone: phone.trim() } : {}) }
      const duplicates = (await apiClient.patients.duplicates(body)).data
      if (duplicates.length) {
        setError(new Error('Đã có hồ sơ giống thông tin vừa nhập. Hãy tìm và chọn hồ sơ cũ.'))
        setMatches(duplicates.map((item) => ({ publicId: item.publicId, code: item.code,
          fullName: item.fullName, dateOfBirth: item.dateOfBirth, gender: item.gender, phone: item.phone })))
        return
      }
      const created = (await apiClient.patients.create(body)).data
      setPatientId(created.publicId); setNewPatient(false)
      setNotice(`Đã tạo hồ sơ ${created.code} cho ${created.fullName}.`)
    } catch (cause) { setError(cause) } finally { setBusy(false) }
  }
  const register = async () => {
    if (!patientId || !selectedServiceId || (walkIn && !nextSlot) || !paid) return
    const body: RegisterArrivalRequest = {
      patientPublicId: patientId, priorityLevel: priority, paymentMethod,
      ...(walkIn && nextSlot ? { doctorPublicId: nextSlot.doctorPublicId, roomPublicId: nextSlot.roomPublicId,
        servicePublicId: selectedServiceId, ...(complaint.trim() ? { chiefComplaint: complaint.trim() } : {}) } : {}),
      ...(paymentMethod !== 'CASH' ? { externalTransactionId: transactionId.trim() } : {}),
    }
    const payload = JSON.stringify(body)
    if (!retry.current || retry.current.payload !== payload) retry.current = { payload, key: key() }
    setBusy(true); setError(null); setNotice('')
    try {
      const result = (await apiClient.registration.register(arrival.publicId, body, retry.current.key)).data
      retry.current = null
      setNotice(`Đã đăng ký số ${result.displayNumber} và thu ${money(result.paymentAmount)}.`)
      const [workspace, arrivals] = await Promise.all([
        apiClient.reception.get(branch.publicId), apiClient.registration.list(branch.publicId),
      ])
      const ticket = workspace.data.queue.find((item) => item.publicId === result.queueTicketPublicId)
      const updated = arrivals.data.find((item) => item.publicId === arrival.publicId)
      if (ticket) openPrintDocument(registrationSlipPrintDocument(branch, ticket,
        updated?.paymentNumber ? { number: updated.paymentNumber, amount: result.paymentAmount } : null, printedBy))
      refresh()
    } catch (cause) { setError(cause) } finally { setBusy(false) }
  }
  return <section className="registration-form" aria-label={`Làm hồ sơ số ${arrival.displayNumber}`}>
    <div className="registration-toolbar"><div><span className="eyebrow">BƯỚC 3 · LÀM HỒ SƠ & THU TIỀN</span>
      <h2>{arrival.displayNumber} · {arrival.displayName}</h2></div>
      <span className="status">{walkIn ? 'Đến trực tiếp' : `Lịch ${arrival.appointmentCode}`}</span></div>
    {!walkIn && appointment && <p>{appointment.service.name} · {appointment.doctor.fullName} ·
      {appointment.room.name} · {appointment.startTimeLocal}</p>}
    {!walkIn && !appointment && <div className="form-error" role="alert">Lịch hẹn đã thay đổi. Tải lại trước khi đăng ký.</div>}
    {walkIn && <div className="registration-patient">
      <div className="inline-search"><label>Tìm hồ sơ theo CCCD, mã, tên hoặc điện thoại
        <input value={query} onChange={(event) => { searchVersion.current++; setQuery(event.target.value)
          setMatches([]); setPatientId(''); setSearching(false) }}
          onKeyDown={(event) => { if (event.key === 'Enter') { event.preventDefault(); void search() } }} /></label>
        <button type="button" className="secondary" disabled={searching || query.trim().length < 2}
          onClick={() => void search()}>{searching ? 'Đang tìm…' : 'Tìm'}</button></div>
      {matches.length > 0 && <div className="choice-list">{matches.map((item) => <button type="button"
        key={item.publicId} className={patientId === item.publicId ? 'selected-choice' : 'secondary'}
        onClick={() => { setPatientId(item.publicId); setNewPatient(false) }}>
        {item.fullName} · {item.code} · {item.dateOfBirth}</button>)}</div>}
      <button type="button" className="secondary" onClick={() => setNewPatient(!newPatient)}>
        {newPatient ? 'Đóng tạo hồ sơ' : 'Tạo hồ sơ mới'}</button>
      {newPatient && <div className="registration-fields"><label>Ngày sinh<input type="date" value={dateOfBirth}
        onChange={(event) => setDateOfBirth(event.target.value)} /></label>
        <label>Giới tính<select value={gender} onChange={(event) => setGender(event.target.value as typeof gender)}>
          <option value="MALE">Nam</option><option value="FEMALE">Nữ</option><option value="OTHER">Khác</option>
        </select></label>
        <label>Số CCCD<input value={nationalId} maxLength={30}
          onChange={(event) => setNationalId(event.target.value)} /></label>
        <label>Điện thoại<input value={phone} maxLength={20} onChange={(event) => setPhone(event.target.value)} /></label>
        <button type="button" disabled={busy} onClick={() => void createPatient()}>Lưu hồ sơ</button></div>}
    </div>}
    {patientId && <div className="registration-fields">
      {walkIn && <><label>Dịch vụ<select value={selectedServiceId} onChange={(event) => { setServiceId(event.target.value); setPaid(false) }}>
        <option value="">Chọn dịch vụ</option>{data.services.map((item) => <option key={item.publicId} value={item.publicId}>
          {item.name} · {money(item.priceAmount)}</option>)}</select></label>
        <div className="registration-assigned-room"><span>Phòng được xếp</span>
          <strong>{assignedRoom?.name ?? 'Chưa có phòng phù hợp'}</strong>
          <small>{nextSlot ? `Giờ dự kiến ${nextSlot.startTimeLocal} · hệ thống tự xếp nhân sự` :
            'Dịch vụ này chưa có giờ trống trong thời gian tiếp nhận. Hãy chọn dịch vụ khác hoặc đặt lịch sau.'}</small></div>
        <label>Lý do khám<input value={complaint} maxLength={1000} onChange={(event) => setComplaint(event.target.value)} /></label></>}
      <label>Ưu tiên<select value={priority} onChange={(event) => setPriority(Number(event.target.value))}>
        {Array.from({ length: 10 }, (_, index) => <option key={index} value={index}>
          {index === 0 ? 'Thường' : `Ưu tiên ${index}`}</option>)}</select></label>
      <label>Thu tiền bằng<select value={paymentMethod} onChange={(event) => setPaymentMethod(event.target.value as PaymentMethod)}>
        {methods.map(([value, label]) => <option key={value} value={value}>{label}</option>)}</select></label>
      {paymentMethod !== 'CASH' && <label>Mã giao dịch<input value={transactionId} maxLength={150}
        onChange={(event) => setTransactionId(event.target.value)} /></label>}
    </div>}
    {patientId && selectedServiceId && <div className="registration-payment"><strong>Phí khám ban đầu: {fee ? money(fee) : 'Xác nhận tại quầy'}</strong>
      <label><input type="checkbox" checked={paid} onChange={(event) => setPaid(event.target.checked)} />
        Đã nhận tiền khám và đối chiếu phương thức thanh toán</label>
      <button type="button" disabled={busy || !paid || !fee || (!walkIn && !appointment)
        || (walkIn && !nextSlot)
        || (paymentMethod !== 'CASH' && !transactionId.trim())}
        onClick={() => void register()}>{busy ? 'Đang đăng ký…' : 'Hoàn tất & in phiếu khám'}</button></div>}
    {notice && <div className="form-success" role="status">{notice}</div>}
    {Boolean(error) && <div className="form-error" role="alert">{errorText(error)}</div>}
  </section>
}
