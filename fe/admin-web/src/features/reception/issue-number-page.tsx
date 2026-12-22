import type { Arrival, IssueArrivalRequest, ReceptionWorkspace } from '@clinic/generated-api-types'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useRef, useState, type FormEvent } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { apiClient } from '../../shared/api/client'
import { executeIdempotent } from '../../shared/api/idempotent-operation'
import { arrivalTicketPrintDocument, openPrintDocument, openPrintWindow } from '../../shared/printing'
import { CollapsiblePanel } from '../../shared/ui/collapsible-panel'
import { useWorkingBranch } from '../../shared/use-working-branch'
import { workflowUrl } from '../../shared/workflow-url'
import { useAuth } from '../auth/auth-context'
import { arrivalChannels, arrivalQueueKey, laneName, useArrivalQueue, type ArrivalChannel } from './arrival-queue'

const errorText = (error: unknown) => error instanceof Error ? error.message : 'Không thể kết nối hệ thống.'
const statusName = { WAITING: 'Chờ gọi', CALLED: 'Đã gọi đến quầy', REGISTERED: 'Đã đăng ký' } as const

export function IssueNumberPage() {
  const [params] = useSearchParams()
  const branches = useQuery({ queryKey: ['reception-branches'], queryFn: () => apiClient.reception.branches() })
  const [branchId, setBranchId] = useWorkingBranch(branches.data?.data)
  const [busy, setBusy] = useState(false)
  const client = useQueryClient()
  const workspace = useQuery({ queryKey: ['reception', branchId], queryFn: () => apiClient.reception.get(branchId),
    enabled: Boolean(branchId), refetchInterval: 15_000 })
  const data = workspace.data?.data
  const appointmentId = !params.has('branchId') || params.get('branchId') === branchId ? params.get('appointmentId') ?? '' : ''
  const refresh = () => {
    void workspace.refetch()
    void client.invalidateQueries({ queryKey: arrivalQueueKey(branchId) })
  }

  return <><header><div><h1>Phát số</h1>
    <p>In phiếu để người bệnh chờ gọi đến quầy tiếp nhận.</p></div></header>
    {branches.isPending ? <div className="page-state panel">Đang tải chi nhánh…</div>
      : branches.error ? <div className="page-state error-state">{errorText(branches.error)}</div>
        : !branchId ? <div className="page-state error-state">Tài khoản chưa được cấp phạm vi tiếp nhận.</div>
          : <><section className="panel reception-toolbar">
            <label>Chi nhánh<select value={branchId} disabled={busy} onChange={(event) => setBranchId(event.target.value)}>
              {branches.data.data.map((branch) => <option key={branch.publicId} value={branch.publicId}>{branch.name}</option>)}
            </select></label>
            <div className="action-row">
              <Link className="secondary workflow-link" to={workflowUrl('/reception', { branchId, appointmentId })}>Mở màn hình tiếp nhận</Link>
              <button type="button" className="secondary" onClick={refresh}>Tải lại</button>
            </div>
          </section>
          {workspace.error && <div className="page-state error-state">{errorText(workspace.error)}</div>}
          {workspace.isLoading && <div className="page-state panel">Đang tải quầy phát số…</div>}
          {data && <IssueNumberDesk key={`${branchId}:${data.branch.businessDate}:${appointmentId}`} data={data}
            focusedAppointmentId={appointmentId} onBusyChange={setBusy} refresh={refresh} />}
          </>}
  </>
}

function IssueNumberDesk({ data, focusedAppointmentId, onBusyChange, refresh }: {
  data: ReceptionWorkspace; focusedAppointmentId: string; onBusyChange: (busy: boolean) => void; refresh: () => void
}) {
  const { branch } = data
  const { user } = useAuth()
  const arrivals = useArrivalQueue(branch.publicId)
  const items = arrivals.data?.data ?? []
  const [lane, setLane] = useState<ArrivalChannel>(focusedAppointmentId ? 'ONLINE' : 'DIRECT')
  const [appointmentQuery, setAppointmentQuery] = useState('')
  const [appointmentId, setAppointmentId] = useState(focusedAppointmentId)
  const [last4, setLast4] = useState('')
  const [busy, setBusy] = useState(false)
  const issuing = useRef(false)
  const [error, setError] = useState<unknown>(null)
  const [notice, setNotice] = useState('')
  const term = appointmentQuery.trim().toLocaleLowerCase('vi-VN')
  const onlineAppointments = data.appointments.filter((item) => !term || item.code.toLowerCase().includes(term)
    || item.patient.fullName.toLocaleLowerCase('vi-VN').includes(term))
  const chosenAppointment = onlineAppointments.find((item) => item.publicId === appointmentId)
  const issuedAppointment = items.find((item) => item.appointmentPublicId === appointmentId)
  const issued = items.filter((item) => item.arrivalChannel === lane)
    .sort((left, right) => right.arrivedAtUtc.localeCompare(left.arrivedAtUtc))
  const closed = branch.queueSessionStatus === 'CLOSED'

  const print = (item: Arrival, target?: Window | null) =>
    openPrintDocument(arrivalTicketPrintDocument(branch, item, user?.displayName), target)
  const reprint = (item: Arrival) => {
    setError(print(item) ? null : new Error('Hãy cho phép cửa sổ in rồi bấm In lại phiếu.'))
  }

  const issue = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault()
    if (issuing.current || closed || (lane === 'ONLINE' && (!chosenAppointment || issuedAppointment))) return
    if (lane === 'ONLINE' && last4 && !/^\d{4}$/.test(last4)) return
    const body: IssueArrivalRequest = { branchPublicId: branch.publicId }
    if (lane === 'ONLINE' && chosenAppointment) {
      body.appointmentPublicId = chosenAppointment.publicId
      if (last4) body.identityLast4 = last4
    }
    const scope = `${user?.publicId}:reception:issue:${branch.publicId}:${branch.businessDate}:${body.appointmentPublicId ?? 'direct'}`
    issuing.current = true
    setBusy(true); onBusyChange(true); setNotice(''); setError(null)
    const target = openPrintWindow()
    let printed = false
    try {
      const { data: result } = await executeIdempotent(scope, body, (key) => apiClient.registration.issue(body, key),
        undefined, (cause) => cause.code === 'REGISTRATION_STATE_CONFLICT')
      setAppointmentId(''); setAppointmentQuery(''); setLast4('')
      try {
        const latest = (await apiClient.registration.list(branch.publicId)).data
          .find((item) => item.publicId === result.publicId)
        if (latest) printed = print(latest, target)
      } catch { /* The number was already issued. Refresh the list to recover the print. */ }
      setNotice(printed ? `Đã phát số ${result.displayNumber}.` : `Đã phát số ${result.displayNumber}. Chọn In lại phiếu trong danh sách số đã phát.`)
    } catch (cause) { setError(cause) }
    finally {
      if (!printed) target?.close()
      refresh()
      issuing.current = false
      setBusy(false); onBusyChange(false)
    }
  }

  return <><section className="panel">
    <div className="registration-toolbar"><h2>Chọn nhóm tiếp nhận</h2>
      <div className="registration-mode" role="group" aria-label="Nhóm tiếp nhận">
        {arrivalChannels.map((value) => <button key={value} type="button" className={lane === value ? 'active' : ''}
          aria-pressed={lane === value} disabled={busy} onClick={() => { setLane(value); setNotice(''); setError(null) }}>
          {laneName[value]}</button>)}
      </div>
    </div>
    <form className={lane === 'ONLINE' ? 'registration-issue' : 'action-row'} onSubmit={(event) => void issue(event)}>
      {lane === 'ONLINE' && <>
        <div className="registration-appointment-picker">
          <label>Tìm mã lịch hoặc tên người bệnh<input disabled={busy} value={appointmentQuery} maxLength={100}
            onChange={(event) => { setAppointmentQuery(event.target.value); setAppointmentId(''); setLast4('') }} /></label>
          <label>Lịch đã xác nhận<select disabled={busy} value={chosenAppointment?.publicId ?? ''}
            onChange={(event) => { setAppointmentId(event.target.value); setLast4('') }}>
            <option value="">Chọn lịch của người đang có mặt</option>
            {onlineAppointments.map((item) => <option key={item.publicId} value={item.publicId}>
              {item.startTimeLocal} · {item.patient.fullName} · {item.code}
            </option>)}
          </select></label>
          {chosenAppointment && <p className="registration-hint">{chosenAppointment.service.name} · {chosenAppointment.doctor.fullName} · {chosenAppointment.room.name}</p>}
          {!chosenAppointment && !issuedAppointment && (appointmentId || !onlineAppointments.length) &&
            <p className="registration-hint">Không có lịch phù hợp để phát số. Kiểm tra ngày hẹn và trạng thái xác nhận.</p>}
        </div>
        <label>4 số cuối giấy tờ (nếu có)<input disabled={busy || Boolean(issuedAppointment)} value={last4}
          inputMode="numeric" maxLength={4} pattern="[0-9]{4}"
          onChange={(event) => setLast4(event.target.value.replace(/\D/g, ''))} /></label>
      </>}
      {lane === 'ONLINE' && issuedAppointment
        ? <button type="button" className="secondary" onClick={() => reprint(issuedAppointment)}>In lại số {issuedAppointment.displayNumber}</button>
        : <button type="submit" disabled={busy || closed || (lane === 'ONLINE' && (!chosenAppointment || arrivals.isPending || arrivals.isError))}>
          {busy ? 'Đang phát số…' : 'Phát số và in phiếu'}</button>}
    </form>
    {closed && <p className="registration-hint" role="status">Phiên ngày {branch.businessDate} đã kết ca.</p>}
    {notice && <div className="form-success" role="status">{notice}</div>}
    {Boolean(error) && <div className="form-error" role="alert">{errorText(error)}</div>}
  </section>
  <CollapsiblePanel title="Số đã phát" detail={`${issued.length} số · ${branch.businessDate}`} scrollable>
    {arrivals.isPending && <p>Đang tải số đã phát…</p>}
    {arrivals.error && <div className="form-error" role="alert">{errorText(arrivals.error)}</div>}
    {arrivals.isSuccess && issued.length === 0 && <p>Chưa phát số cho nhóm này.</p>}
    <div className="registration-list">{issued.map((item) => <article key={item.publicId} className="registration-list-item">
      <strong>{item.displayNumber}</strong><div><b>{statusName[item.status]}</b>
        {item.appointmentCode && <small>Lịch {item.appointmentCode}</small>}</div>
      <div className="registration-row-actions"><button type="button" className="secondary" disabled={busy}
        onClick={() => reprint(item)}>In lại phiếu</button></div>
    </article>)}</div>
  </CollapsiblePanel></>
}
