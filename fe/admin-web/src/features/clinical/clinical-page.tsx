import { useWorkingBranch } from '../../shared/use-working-branch'
import { ClinicalServiceResultRow } from './service-result-row'
import { ClinicalCarePage } from './clinical-care-page'
import { ClinicalPrescriptionPanel } from './clinical-prescription-panel'
import { prescriptionCompletionIssues, type PrescriptionProgress } from './prescription-workflow'
import { ApiClientError } from '@clinic/generated-api-client'
import type { ClinicalEncounterDetail, ClinicalEncounterStatus, ClinicalEncounterSummary, ClinicalNotesRequest, PatientAllergyRequest, PatientConditionRequest, ReceptionBranch } from '@clinic/generated-api-types'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useCallback, useEffect, useMemo, useRef, useState, type FormEvent } from 'react'
import { useNavigate, useSearchParams } from 'react-router-dom'
import { apiClient } from '../../shared/api/client'
import { clinicalReportPrintDocument, followUpReferralPrintDocument, openPrintDocument,
  serviceOrderPrintDocument } from '../../shared/printing'
import { CollapsiblePanel } from '../../shared/ui/collapsible-panel'
import { WorkListLimit, WorkListSearch } from '../../shared/ui/work-list-search'
import { hidesOpenWork, useWorkListQuery } from '../../shared/work-list'
import { workflowUrl } from '../../shared/workflow-url'
import { getAdminAccess } from '../auth/admin-access'
import { useAuth } from '../auth/auth-context'
import { clinicalSteps, completionIssues, preferredEncounter, type ClinicalStep } from './clinical-workflow'

const labels: Record<ClinicalEncounterStatus, string> = {
  WAITING: 'Đang chờ', IN_PROGRESS: 'Đang khám', COMPLETED: 'Đã hoàn tất',
  SIGNED: 'Đã ký', CANCELLED: 'Đã hủy',
}
const queueLabels: Record<string, string> = { WAITING: 'Chờ gọi', CALLED: 'Đã gọi', SERVING: 'Đang khám',
  SKIPPED: 'Đã bỏ qua', COMPLETED: 'Hoàn tất', CANCELLED: 'Đã hủy' }
const diagnosisLabels: Record<string, string> = { PROVISIONAL: 'Sơ bộ', DIFFERENTIAL: 'Phân biệt', FINAL: 'Cuối cùng' }

const listedStatuses = 'WAITING,IN_PROGRESS,COMPLETED,SIGNED'
const encounterOrder: Record<ClinicalEncounterStatus, number> = {
  IN_PROGRESS: 0, WAITING: 1, COMPLETED: 2, SIGNED: 3, CANCELLED: 4,
}

function errorMessage(error: unknown) {
  if (!(error instanceof ApiClientError)) return 'Không thể kết nối hệ thống. Hãy thử lại.'
  if (error.status === 403) return 'Bạn không được phân công lượt khám này hoặc không có quyền tại chi nhánh.'
  if (error.code === 'CLINICAL_QUEUE_NOT_CALLED') return 'Hãy gọi bệnh nhân từ hàng chờ phòng khám trước khi bắt đầu khám.'
  if (error.code === 'CLINICAL_QUEUE_BYPASS_REASON_REQUIRED') return 'Ngoại lệ cần lý do tối thiểu 10 ký tự.'
  if (error.code === 'CLINICAL_QUEUE_ORDER_CONFLICT') return 'Còn lượt ưu tiên hoặc FIFO đứng trước. Không thể bắt đầu ngoại lệ.'
  if (error.code === 'CLINICAL_QUEUE_STATE_CONFLICT') return 'Số đã đổi trạng thái. Hãy tải lại hàng chờ.'
  if (error.code === 'CLINICAL_VERSION_CONFLICT') return 'Nội dung khám đã đổi ở phiên khác. Đối chiếu bản mới trước khi lưu.'
  if (['CLINICAL_PRIMARY_DIAGNOSIS_REQUIRED', 'CLINICAL_SERVICES_INCOMPLETE', 'CLINICAL_DRAFT_PRESCRIPTION',
    'ENCOUNTER_BILLING_BUSY', 'SERVICE_ORDER_NOT_CANCELLABLE', 'SERVICE_PAID_AT_REGISTRATION', 'SERVICE_RESULT_LOCKED', 'SERVICE_RESULT_CHANGED'].includes(error.code)) return error.message
  if (error.status === 409) return 'Trạng thái hồ sơ vừa thay đổi hoặc còn công việc chưa hoàn tất. Hãy tải lại.'
  return error.message
}

function utc(value: string | null) {
  return value ? new Date(value).toLocaleString('vi-VN') : '—'
}

type Action = (label: string, operation: () => Promise<unknown>) => Promise<boolean>
const clinicalSectionIds: Record<ClinicalStep, string> = {
  INTAKE: 'clinical-intake', EXAM: 'clinical-exam', ORDERS: 'clinical-orders', FINISH: 'clinical-finish',
}

export function ClinicalPage() {
  const { user } = useAuth()
  const doctor = user?.roles.some((role) => role.code === 'DOCTOR' && role.branchId !== null)
  return doctor ? <DoctorClinicalPage /> : <ClinicalCarePage />
}

function DoctorClinicalPage() {
  const { user } = useAuth()
  const { canUseBilling, canManageReception } = getAdminAccess(user)
  const canPrescribe = Boolean(user?.permissions.includes('PRESCRIPTIONS_WRITE'))
  const [params] = useSearchParams()
  const requestedEncounterId = params.get('encounterId') ?? ''
  const queryClient = useQueryClient()
  const [encounterId, setEncounterId] = useState(requestedEncounterId)
  const [view, setView] = useState<'QUEUE' | 'ACTIVE' | 'DONE' | null>(null)
  const [hasUnsaved, setHasUnsaved] = useState(false)
  const actionInProgress = useRef(false)
  const [queueTarget, setQueueTarget] = useState<{ item: ClinicalEncounterSummary; action: 'SKIP' | 'RECALL' } | null>(null)
  const [queueReason, setQueueReason] = useState('')
  const [busy, setBusy] = useState('')
  const [error, setError] = useState<unknown>(null)
  const [notice, setNotice] = useState('')
  const [calledReceiptId, setCalledReceiptId] = useState('')
  const branches = useQuery({ queryKey: ['clinical-branches'], queryFn: () => apiClient.clinical.branches() })
  const [branchId, setBranchId] = useWorkingBranch(branches.data?.data)
  const selectedBranchId = branches.data?.data.some((branch) => branch.publicId === branchId)
    ? branchId : branches.data?.data[0]?.publicId || ''
  const encounters = useQuery({ queryKey: ['clinical-encounters', selectedBranchId],
    queryFn: () => apiClient.clinical.list(selectedBranchId, listedStatuses),
    enabled: Boolean(selectedBranchId), refetchInterval: 10_000 })
  // Tìm kiếm là danh sách riêng: hàng chờ và số đang gọi luôn tính trên danh sách đầy đủ.
  const [searchQuery, setSearchQuery] = useWorkListQuery(selectedBranchId)
  const found = useQuery({ queryKey: ['clinical-encounters', selectedBranchId, 'search', searchQuery],
    queryFn: () => apiClient.clinical.list(selectedBranchId, listedStatuses, searchQuery),
    enabled: Boolean(selectedBranchId && searchQuery) })
  const nextQueue = useQuery({ queryKey: ['clinical-next-queue', selectedBranchId],
    queryFn: () => apiClient.clinical.nextQueueTicket(selectedBranchId),
    enabled: Boolean(selectedBranchId && !canManageReception), refetchInterval: 10_000 })
  const orderedEncounters = useMemo(() => [...(encounters.data?.data ?? [])].sort((a, b) => {
    const rankDifference = encounterOrder[a.status] - encounterOrder[b.status]
    if (rankDifference) return rankDifference
    if (a.status === 'WAITING') {
      const dayA = new Date(a.arrivedAtUtc).toLocaleDateString('en-CA', { timeZone: 'Asia/Ho_Chi_Minh' })
      const dayB = new Date(b.arrivedAtUtc).toLocaleDateString('en-CA', { timeZone: 'Asia/Ho_Chi_Minh' })
      return dayB.localeCompare(dayA) || a.arrivedAtUtc.localeCompare(b.arrivedAtUtc)
    }
    return b.arrivedAtUtc.localeCompare(a.arrivedAtUtc)
  }), [encounters.data?.data])
  const called = orderedEncounters.find((item) => item.status === 'WAITING' && item.queue?.status === 'CALLED')
  const waiting = orderedEncounters.filter((item) => item.status === 'WAITING' && item.queue?.status === 'WAITING')
  const skipped = orderedEncounters.filter((item) => item.status === 'WAITING' && item.queue?.status === 'SKIPPED')
  const active = orderedEncounters.filter((item) => item.status === 'IN_PROGRESS')
  const done = orderedEncounters.filter((item) => item.status === 'COMPLETED' || item.status === 'SIGNED')
  const preferred = preferredEncounter(orderedEncounters)
  if (!encounterId && preferred?.publicId) setEncounterId(preferred.publicId)
  const selectedEncounterId = encounterId || preferred?.publicId || ''
  const currentView = view ?? (preferred?.status === 'IN_PROGRESS' ? 'ACTIVE' : 'QUEUE')
  const listing = searchQuery ? found : encounters
  const openHidden = hidesOpenWork(Boolean(encounters.data?.meta.truncated), encounters.data?.data ?? [],
    (item) => item.status !== 'SIGNED')
  const displayedEncounters = searchQuery ? found.data?.data ?? [] : currentView === 'QUEUE' ? orderedEncounters.filter((item) => item.status === 'WAITING')
    : currentView === 'ACTIVE' ? active : done
  const detail = useQuery({ queryKey: ['clinical-encounter', selectedEncounterId],
    queryFn: () => apiClient.clinical.get(selectedEncounterId), enabled: Boolean(selectedEncounterId), refetchInterval: 10_000 })

  const refresh = async () => {
    await Promise.all([
      queryClient.invalidateQueries({ queryKey: ['clinical-encounters', selectedBranchId] }),
      queryClient.invalidateQueries({ queryKey: ['clinical-next-queue', selectedBranchId] }),
      queryClient.invalidateQueries({ queryKey: ['clinical-encounter'] }),
      queryClient.invalidateQueries({ queryKey: ['clinical-prescriptions', user?.publicId, selectedBranchId] }),
      queryClient.invalidateQueries({ queryKey: ['pharmacy-prescription'] }),
    ])
  }
  const canLeaveDraft = () => !hasUnsaved || window.confirm('Hồ sơ có nội dung chưa lưu. Chuyển sang bệnh nhân khác và bỏ các mục đang nhập?')
  const chooseEncounter = (id: string) => {
    if (id !== selectedEncounterId && !canLeaveDraft()) return false
    setEncounterId(id); return true
  }
  const run: Action = async (label, operation) => {
    if (actionInProgress.current) return false
    actionInProgress.current = true
    setBusy(label); setError(null); setNotice('')
    try {
      await operation(); await refresh(); setNotice(`${label} thành công.`); return true
    } catch (cause) { setError(cause); return false }
    finally { actionInProgress.current = false; setBusy('') }
  }
  const callMyNext = async () => {
    if (!selectedBranchId || actionInProgress.current || !canLeaveDraft()) return
    actionInProgress.current = true
    setBusy('Gọi bệnh nhân kế tiếp'); setError(null); setNotice('')
    try {
      const response = await apiClient.reception.callNext({ branchPublicId: selectedBranchId })
      await refresh()
      if (response.data) {
        setEncounterId(response.data.encounterPublicId)
        setView('QUEUE')
        setNotice(`Đã gọi số ${response.data.displayNumber}. Chọn Bắt đầu khám khi bệnh nhân vào phòng.`)
      } else setNotice('Không có bệnh nhân của bạn đang chờ gọi.')
    } catch (cause) { setError(cause) }
    finally { actionInProgress.current = false; setBusy('') }
  }
  const changeQueue = async () => {
    if (!queueTarget || queueReason.trim().length < 10 || actionInProgress.current
      || (queueTarget.item.publicId !== selectedEncounterId && !canLeaveDraft())) return
    actionInProgress.current = true
    const { item, action } = queueTarget
    setBusy(action === 'SKIP' ? 'Bỏ qua số' : 'Gọi lại số'); setError(null); setNotice('')
    try {
      await apiClient.clinical.queueAction(item.publicId, { action, reason: queueReason.trim() })
      setNotice(`${action === 'SKIP' ? 'Đã bỏ qua' : 'Đã gọi lại'} số ${item.queue?.displayNumber ?? ''}.`)
      setQueueTarget(null); setQueueReason(''); setEncounterId(item.publicId); await refresh()
    } catch (cause) { setError(cause) }
    finally { actionInProgress.current = false; setBusy('') }
  }

  if (branches.isLoading) return <div className="page-state">Đang tải phạm vi khám bệnh…</div>
  if (branches.error) return <div className="page-state error-state">{errorMessage(branches.error)}</div>
  if (!branches.data?.data.length) return <div className="page-state panel">
    Tài khoản chưa có chi nhánh lâm sàng được phân công. Liên hệ quản trị để kiểm tra hồ sơ bác sĩ và phân công chi nhánh.
  </div>

  return <>
    <header><div><span className="eyebrow">HỒ SƠ KHÁM BỆNH</span><h1>Khám bệnh</h1>
      <p>Lượt khám của bác sĩ phụ trách, từ số đã gọi đến hồ sơ ký.</p></div></header>
    <section className="panel clinical-toolbar">
      <label>Chi nhánh<select value={selectedBranchId} onChange={(event) => {
        if (!canLeaveDraft()) return
        setBranchId(event.target.value); setEncounterId(''); setView(null); setQueueTarget(null); setQueueReason('')
      }} disabled={Boolean(busy)}>
        {branches.data.data.map((branch) => <option key={branch.publicId} value={branch.publicId}>{branch.name}</option>)}</select></label>
      <button type="button" className="secondary" disabled={Boolean(busy)} onClick={() => void refresh()}>Tải lại</button>
    </section>
    {notice && <div className="form-success" role="status">{notice}</div>}
    {Boolean(error) && <div className="form-error" role="alert">{errorMessage(error)}</div>}
    {!!active.length && <div className="clinical-resume-card"><div><span className="eyebrow">ĐANG KHÁM</span>
      <strong>{active[0].queue?.displayNumber} · {active[0].patient.fullName}</strong><span>{active[0].patient.code} · {active[0].room?.name ?? 'Chưa xếp phòng'}</span></div>
      <button type="button" disabled={Boolean(busy)} onClick={() => {
        if (chooseEncounter(active[0].publicId)) setView('ACTIVE')
      }}>Tiếp tục khám</button></div>}
    {!canManageReception && <CollapsiblePanel title="Gọi bệnh nhân vào phòng" detail={`${waiting.length} đang chờ · ${skipped.length} đã bỏ qua`}
      defaultOpen={!active.length} className="doctor-queue-panel">
      {encounters.isLoading ? <p>Đang tải hàng chờ…</p> : encounters.error
        ? <div className="form-error" role="alert">{errorMessage(encounters.error)}</div>
        : called ? <div className="doctor-called-card"><div><span className="status status-confirmed">ĐÃ GỌI VÀO PHÒNG</span>
            <h3>{called.queue?.displayNumber} · {called.patient.fullName}</h3>
            <p>{called.room?.name ?? 'Chưa xếp phòng'} · {called.patient.code}</p></div>
            <label className="checkbox"><input type="checkbox" checked={calledReceiptId === called.publicId} disabled={Boolean(busy)}
              onChange={(event) => setCalledReceiptId(event.target.checked ? called.publicId : '')} />
              Đã đối chiếu phiếu khám có dấu đỏ đã thanh toán tại lễ tân</label>
            <div className="action-row"><button type="button" disabled={Boolean(busy) || calledReceiptId !== called.publicId} onClick={() => {
              if (!chooseEncounter(called.publicId)) return
              void run('Bắt đầu lượt khám', () => apiClient.clinical.start(called.publicId, { paymentReceiptChecked: true }))
                .then((success) => { if (success) setView('ACTIVE') })
            }}>Bắt đầu khám</button>
              <button type="button" className="secondary" disabled={Boolean(busy)} onClick={() => chooseEncounter(called.publicId)}>Mở hồ sơ</button>
              <button type="button" className="secondary" disabled={Boolean(busy)} onClick={() => {
                setQueueTarget({ item: called, action: 'SKIP' }); setQueueReason('')
              }}>Bỏ qua số</button></div></div>
        : <div className="doctor-next-card"><div>
            {nextQueue.isLoading ? <strong>Đang xác định số kế tiếp…</strong>
              : nextQueue.error ? <span className="form-error" role="alert">{errorMessage(nextQueue.error)}</span>
                : nextQueue.data?.data ? <><span className="eyebrow">SỐ KẾ TIẾP DỰ KIẾN</span>
                  <h3>{nextQueue.data.data.displayNumber} · {nextQueue.data.data.patientName}</h3>
                  <p>{nextQueue.data.data.patientCode} · {nextQueue.data.data.roomName ?? 'Chưa xếp phòng'}</p></>
                  : <><strong>Chưa có số có thể gọi</strong><p>{waiting.length
                    ? 'Có lượt đang chờ nhưng chưa đủ điều kiện gọi. Hàng chờ sẽ tự cập nhật.'
                    : 'Hàng chờ sẽ tự cập nhật khi lễ tân hoàn tất tiếp nhận.'}</p></>}
          </div>
            <button type="button" disabled={Boolean(busy) || !nextQueue.data?.data || nextQueue.isFetching}
              onClick={() => void callMyNext()}>{busy === 'Gọi bệnh nhân kế tiếp' ? 'Đang gọi…'
                : nextQueue.data?.data ? `Gọi số ${nextQueue.data.data.displayNumber}` : 'Gọi bệnh nhân kế tiếp'}</button></div>}
      {skipped.length > 0 && <div className="doctor-skipped-list"><h3>Đã bỏ qua</h3>
        {skipped.map((item) => <div key={item.publicId}><span>{item.queue?.displayNumber} · {item.patient.fullName}</span>
          <button type="button" className="secondary" disabled={Boolean(busy) || Boolean(called)} onClick={() => {
            setQueueTarget({ item, action: 'RECALL' }); setQueueReason('')
          }}>Gọi lại</button></div>)}
        {called && <p>Hãy bắt đầu khám hoặc bỏ qua số đã gọi trước khi gọi lại số khác.</p>}</div>}
      {queueTarget && <div className="doctor-queue-reason"><label>Lý do {queueTarget.action === 'SKIP' ? 'bỏ qua' : 'gọi lại'} số {queueTarget.item.queue?.displayNumber}
        <textarea value={queueReason} maxLength={500} rows={2} onChange={(event) => setQueueReason(event.target.value)}
          placeholder="Ghi lý do, tối thiểu 10 ký tự" /></label>
        <div className="action-row"><button type="button" disabled={Boolean(busy) || queueReason.trim().length < 10}
          onClick={() => void changeQueue()}>Xác nhận</button>
          <button type="button" className="secondary" onClick={() => setQueueTarget(null)}>Hủy</button></div></div>}
    </CollapsiblePanel>}
    <div className="clinical-workspace doctor-consultation-workspace">
      <CollapsiblePanel title="Lượt khám của tôi" detail={`${displayedEncounters.length} lượt ${searchQuery ? 'khớp từ khóa' : 'trong nhóm'}`}
        scrollable className="compact-list-panel">
        <WorkListSearch key={selectedBranchId} label="Tìm bệnh nhân hoặc mã lượt khám" query={searchQuery}
          disabled={Boolean(busy)} onSearch={setSearchQuery} />
        {!searchQuery && <div className="clinical-view-tabs" role="group" aria-label="Lọc lượt khám">
          {([['QUEUE', `Chờ khám (${waiting.length + skipped.length + (called ? 1 : 0)})`],
            ['ACTIVE', `Đang khám (${active.length})`], ['DONE', `Chờ ký & đã xong (${done.length})`]] as const)
            .map(([value, label]) => <button key={value} type="button" aria-pressed={currentView === value}
              className={currentView === value ? 'selected-choice' : 'secondary'} onClick={() => setView(value)}>{label}</button>)}
        </div>}
        {(searchQuery || openHidden || currentView === 'DONE') && <WorkListLimit truncated={listing.data?.meta.truncated}
          shown={listing.data?.data.length ?? 0} noun="lượt khám" searching={Boolean(searchQuery)} openHidden={openHidden} />}
        {listing.isLoading ? <p>Đang tải lượt khám…</p> : listing.error
          ? <div className="form-error">{errorMessage(listing.error)}</div>
          : displayedEncounters.length ? displayedEncounters.map((item) => <button type="button"
              key={item.publicId} className={`clinical-list-item ${selectedEncounterId === item.publicId ? 'selected' : ''}`}
              disabled={Boolean(busy)} onClick={() => chooseEncounter(item.publicId)}>
              <span className={`status status-${item.status.toLowerCase()}`}>{labels[item.status]}</span>
              <strong>{item.patient.fullName}</strong><small>{item.patient.code} · {item.code}</small>
              <small>{item.queue?.displayNumber ?? 'Chưa cấp số'} · {utc(item.arrivedAtUtc)}</small>
            </button>) : <p className="empty-column">{searchQuery
              ? 'Không có lượt khám nào của bạn khớp từ khóa.' : 'Không có lượt khám trong nhóm này.'}</p>}
      </CollapsiblePanel>
      <div className="clinical-detail">
        {!selectedEncounterId ? <section className="panel page-state">Gọi bệnh nhân kế tiếp để bắt đầu, hoặc chọn một lượt trong danh sách.</section>
          : detail.isLoading ? <section className="panel page-state">Đang tải hồ sơ khám…</section>
            : detail.error && !detail.data ? <section className="panel error-state page-state">{errorMessage(detail.error)}</section>
              : detail.data && <>
                {detail.error && <div className="form-error" role="alert">Chưa tải được bản hồ sơ mới nhất. Nội dung đang nhập được giữ.
                  <button type="button" className="secondary" onClick={() => void detail.refetch()}>Thử tải lại</button></div>}
                <EncounterEditor key={detail.data.data.publicId} item={detail.data.data} busy={busy} run={run}
                  branch={branches.data.data.find((branch) => branch.publicId === selectedBranchId) ?? branches.data.data[0]}
                  printedBy={user?.displayName ?? null}
                  canPrescribe={canPrescribe} canUseBilling={canUseBilling}
                  onDirtyChange={setHasUnsaved} onStarted={() => setView('ACTIVE')} onCompleted={() => {
                    setEncounterId(detail.data.data.publicId); setView('DONE')
                  }}
                  failure={error ? errorMessage(error) : ''}
                  initialStep={requestedEncounterId === detail.data.data.publicId
                    ? clinicalSteps.find((entry) => entry.id === params.get('clinicalStep'))?.id : undefined}
                  canBypassQueue={Boolean(user?.permissions.includes('ENCOUNTERS_QUEUE_BYPASS'))} /></>}
      </div>
    </div>
  </>
}

function PatientSafetyProfile({ patientId, branchId, busy, run, onDirtyChange, editing }: {
  patientId: string; branchId: string; busy: string; run: Action;
  onDirtyChange: (dirty: boolean) => void; editing: boolean
}) {
  const client = useQueryClient()
  const key = ['patient-clinical-summary', branchId, patientId]
  const profile = useQuery({ queryKey: key,
    queryFn: () => apiClient.patients.clinicalSummary(patientId, branchId).then((result) => result.data),
    retry: false })
  const [allergenName, setAllergenName] = useState('')
  const [allergyType, setAllergyType] = useState<PatientAllergyRequest['type']>('DRUG')
  const [severity, setSeverity] = useState<PatientAllergyRequest['severity']>('UNKNOWN')
  const [reaction, setReaction] = useState('')
  const [notedAt, setNotedAt] = useState('')
  const [conditionName, setConditionName] = useState('')
  const [conditionCode, setConditionCode] = useState('')
  const [conditionStatus, setConditionStatus] = useState<PatientConditionRequest['status']>('ACTIVE')
  const [diagnosedDate, setDiagnosedDate] = useState('')
  const [conditionNotes, setConditionNotes] = useState('')
  const [reasonError, setReasonError] = useState('')
  const dirty = Boolean(allergenName || reaction || notedAt || conditionName || conditionCode || diagnosedDate || conditionNotes)
  useEffect(() => { onDirtyChange(dirty) }, [dirty, onDirtyChange])
  useEffect(() => () => onDirtyChange(false), [onDirtyChange])
  const addAllergy = async (event: FormEvent) => {
    event.preventDefault()
    if (await run('Ghi dị ứng', () => apiClient.patients.addAllergy(patientId, branchId, {
      allergenName: allergenName.trim(), type: allergyType, severity,
      reaction: reaction.trim() || null, notedAt: notedAt || null,
    }))) {
      setAllergenName(''); setReaction(''); setNotedAt('')
      void client.invalidateQueries({ queryKey: key })
    }
  }
  const addCondition = async (event: FormEvent) => {
    event.preventDefault()
    if (await run('Ghi bệnh nền', () => apiClient.patients.addCondition(patientId, branchId, {
      code: conditionCode.trim() || null, name: conditionName.trim(), status: conditionStatus,
      diagnosedDate: diagnosedDate || null, notes: conditionNotes.trim() || null,
    }))) {
      setConditionName(''); setConditionCode(''); setDiagnosedDate(''); setConditionNotes('')
      void client.invalidateQueries({ queryKey: key })
    }
  }
  const closeRecord = async (kind: 'allergy' | 'condition', id: string) => {
    const reason = window.prompt(kind === 'allergy'
      ? 'Lý do ngừng hiệu lực dị ứng (tối thiểu 10 ký tự):'
      : 'Lý do đánh dấu bệnh nền đã giải quyết (tối thiểu 10 ký tự):')
    if (reason == null) return
    if (reason.trim().length < 10) { setReasonError('Cần nhập lý do tối thiểu 10 ký tự.'); return }
    setReasonError('')
    const action = kind === 'allergy'
      ? () => apiClient.patients.deactivateAllergy(patientId, branchId, id, reason.trim())
      : () => apiClient.patients.resolveCondition(patientId, branchId, id, reason.trim())
    if (await run(kind === 'allergy' ? 'Ngừng hiệu lực dị ứng' : 'Giải quyết bệnh nền', action))
      void client.invalidateQueries({ queryKey: key })
  }
  return <section className="panel clinical-safety-profile"><h2>Dị ứng và bệnh nền</h2>
    {profile.isLoading && <p>Đang tải thông tin sức khỏe…</p>}
    {profile.error && <div className="form-error" role="alert">{errorMessage(profile.error)}
      {' '}<button type="button" className="secondary" onClick={() => void profile.refetch()}>Thử lại</button></div>}
    {reasonError && <div className="form-error" role="alert">{reasonError}</div>}
    {profile.data && <>
      <h3>Dị ứng đang hiệu lực</h3>
      {!profile.data.allergies.length && <p>Chưa ghi nhận dị ứng.</p>}
      {profile.data.allergies.map((allergy) => <p className="clinical-record" key={allergy.publicId}>
        <strong>{allergy.allergenName}</strong> · {allergy.type} · {allergy.severity}
        {allergy.reaction && <> · {allergy.reaction}</>}
        {' '}<button type="button" className="secondary" hidden={!editing} disabled={Boolean(busy)}
          onClick={() => void closeRecord('allergy', allergy.publicId)}>Ngừng hiệu lực</button>
      </p>)}
      <div hidden={!editing}><CollapsiblePanel title="Ghi thêm dị ứng" defaultOpen={false}>
      <form className="clinical-form-grid" onSubmit={(event) => void addAllergy(event)}>
        <label>Dị nguyên<input required minLength={2} maxLength={200} value={allergenName}
          onChange={(event) => setAllergenName(event.target.value)} /></label>
        <label>Loại<select value={allergyType} onChange={(event) => setAllergyType(event.target.value as PatientAllergyRequest['type'])}>
          <option value="DRUG">Thuốc</option><option value="FOOD">Thức ăn</option>
          <option value="ENVIRONMENT">Môi trường</option><option value="OTHER">Khác</option></select></label>
        <label>Mức độ<select value={severity} onChange={(event) => setSeverity(event.target.value as PatientAllergyRequest['severity'])}>
          <option value="UNKNOWN">Chưa rõ</option><option value="MILD">Nhẹ</option>
          <option value="MODERATE">Vừa</option><option value="SEVERE">Nặng</option></select></label>
        <label>Phản ứng<input maxLength={500} value={reaction} onChange={(event) => setReaction(event.target.value)} /></label>
        <label>Ngày ghi nhận<input type="date" value={notedAt} onChange={(event) => setNotedAt(event.target.value)} /></label>
        <button type="submit" disabled={Boolean(busy)}>Ghi dị ứng</button>
      </form></CollapsiblePanel></div>
      <CollapsiblePanel title="Bệnh nền và theo dõi" detail={`${profile.data.conditions.length} mục`} defaultOpen={false}>
      {!profile.data.conditions.length && <p>Chưa ghi nhận bệnh nền.</p>}
      {profile.data.conditions.map((condition) => <p className="clinical-record" key={condition.publicId}>
        <strong>{condition.name}</strong> · {condition.status}
        {condition.notes && <> · {condition.notes}</>}
        {' '}<button type="button" className="secondary" hidden={!editing} disabled={Boolean(busy)}
          onClick={() => void closeRecord('condition', condition.publicId)}>Đã giải quyết</button>
      </p>)}
      <div hidden={!editing}><CollapsiblePanel title="Ghi thêm bệnh nền" defaultOpen={false}>
      <form className="clinical-form-grid" onSubmit={(event) => void addCondition(event)}>
        <label>Tên bệnh nền<input required minLength={2} maxLength={200} value={conditionName}
          onChange={(event) => setConditionName(event.target.value)} /></label>
        <label>Mã bệnh<input maxLength={30} value={conditionCode} onChange={(event) => setConditionCode(event.target.value)} /></label>
        <label>Trạng thái<select value={conditionStatus}
          onChange={(event) => setConditionStatus(event.target.value as PatientConditionRequest['status'])}>
          <option value="ACTIVE">Đang mắc</option><option value="CONTROLLED">Đã kiểm soát</option></select></label>
        <label>Ngày chẩn đoán<input type="date" value={diagnosedDate}
          onChange={(event) => setDiagnosedDate(event.target.value)} /></label>
        <label>Ghi chú<input maxLength={1000} value={conditionNotes}
          onChange={(event) => setConditionNotes(event.target.value)} /></label>
        <button type="submit" disabled={Boolean(busy)}>Ghi bệnh nền</button>
      </form></CollapsiblePanel></div></CollapsiblePanel>
    </>}
  </section>
}

function EncounterEditor({ item, branch, printedBy, busy, run, canBypassQueue, canPrescribe, canUseBilling,
  onDirtyChange, onStarted, onCompleted, failure, initialStep }: {
  item: ClinicalEncounterDetail; branch: ReceptionBranch; printedBy: string | null;
  busy: string; run: Action; canBypassQueue: boolean; canPrescribe: boolean; canUseBilling: boolean
  onDirtyChange: (dirty: boolean) => void; onStarted: () => void; onCompleted: () => void
  failure: string
  initialStep?: ClinicalStep
}) {
  const queryClient = useQueryClient()
  const navigate = useNavigate()
  const open = item.status === 'IN_PROGRESS'
  const [receiptChecked, setReceiptChecked] = useState(false)
  const [stage, setStage] = useState<ClinicalStep>(initialStep ?? (open ? 'EXAM' : item.status === 'WAITING' ? 'INTAKE' : 'FINISH'))
  const stepNavRef = useRef<HTMLElement>(null)
  const goToStage = (next: ClinicalStep, focusId?: string) => {
    setStage(next); setWorkflowError('')
    window.requestAnimationFrame(() => {
      const target = document.getElementById(focusId ?? clinicalSectionIds[next]) ?? stepNavRef.current
      if (target instanceof HTMLDetailsElement) target.open = true
      let ancestor = target?.parentElement
      while (ancestor) {
        if (ancestor instanceof HTMLDetailsElement) ancestor.open = true
        ancestor = ancestor.parentElement
      }
      target?.scrollIntoView({ behavior: 'smooth', block: 'start' })
      target?.focus({ preventScroll: true })
    })
  }
  useEffect(() => {
    if (!initialStep) return
    const frame = window.requestAnimationFrame(() => document.getElementById(clinicalSectionIds[initialStep])?.scrollIntoView({ block: 'start' }))
    return () => window.cancelAnimationFrame(frame)
  }, [initialStep])
  const [lastStatus, setLastStatus] = useState(item.status)
  if (lastStatus !== item.status) {
    setLastStatus(item.status)
    setStage(item.status === 'IN_PROGRESS' ? 'EXAM' : item.status === 'WAITING' ? 'INTAKE' : 'FINISH')
  }
  const [workflowError, setWorkflowError] = useState('')
  const [safetyDirty, setSafetyDirty] = useState(false)
  const [prescriptionProgress, setPrescriptionProgress] = useState<PrescriptionProgress>({ dirty: false, draftCount: 0, checking: true, unavailable: false })
  const [resultDrafts, setResultDrafts] = useState<Record<string, boolean>>({})
  const trackResultDraft = useCallback((id: string, dirty: boolean) => {
    setResultDrafts((current) => current[id] === dirty ? current : { ...current, [id]: dirty })
  }, [])
  const serverNotes: ClinicalNotesRequest = useMemo(() => ({
    historyOfPresentIllness: item.historyOfPresentIllness ?? '',
    physicalExamination: item.physicalExamination ?? '', clinicalAssessment: item.clinicalAssessment ?? '',
    treatmentPlan: item.treatmentPlan ?? '', followUpInstructions: item.followUpInstructions ?? '',
    followUpDate: item.followUpDate ?? null,
  }), [item.historyOfPresentIllness, item.physicalExamination, item.clinicalAssessment,
    item.treatmentPlan, item.followUpInstructions, item.followUpDate])
  const [notesDraft, setNotesDraft] = useState({ notes: serverNotes, originalNotes: serverNotes,
    notesVersion: item.rowVersion, lastSeenVersion: item.rowVersion, notesConflict: false })
  if (item.rowVersion !== notesDraft.lastSeenVersion) {
    const dirty = JSON.stringify(notesDraft.notes) !== JSON.stringify(notesDraft.originalNotes)
    setNotesDraft(dirty && JSON.stringify(serverNotes) !== JSON.stringify(notesDraft.originalNotes)
      ? { ...notesDraft, lastSeenVersion: item.rowVersion, notesConflict: true }
      : { notes: dirty ? notesDraft.notes : serverNotes, originalNotes: serverNotes,
        notesVersion: item.rowVersion, lastSeenVersion: item.rowVersion, notesConflict: false })
  }
  const { notes, originalNotes, notesVersion, notesConflict } = notesDraft
  const notesDirty = JSON.stringify(notes) !== JSON.stringify(originalNotes)
  const [temperature, setTemperature] = useState(''); const [pulse, setPulse] = useState('')
  const [systolic, setSystolic] = useState(''); const [diastolic, setDiastolic] = useState('')
  const [spo2, setSpo2] = useState(''); const [height, setHeight] = useState(''); const [weight, setWeight] = useState('')
  const [diagnosisCode, setDiagnosisCode] = useState(''); const [diagnosisName, setDiagnosisName] = useState('')
  const [diagnosisType, setDiagnosisType] = useState<'PROVISIONAL' | 'DIFFERENTIAL' | 'FINAL'>('FINAL')
  const [isPrimary, setIsPrimary] = useState(!item.diagnoses.some((diagnosis) => diagnosis.isPrimary))
  const [editingDiagnosis, setEditingDiagnosis] = useState<{ id: string; version: string; notes: string | null } | null>(null)
  const [diagnosisReason, setDiagnosisReason] = useState('')
  const resetDiagnosis = () => {
    setEditingDiagnosis(null); setDiagnosisCode(''); setDiagnosisName(''); setDiagnosisReason(''); setIsPrimary(false)
  }
  const [serviceId, setServiceId] = useState(''); const [quantity, setQuantity] = useState('1')
  const [nextCare, setNextCare] = useState<'FINISH' | 'SAME' | 'NEW'>(() => item.services.some(
    (service) => service.requiresPrepayment && service.status !== 'COMPLETED' && service.status !== 'CANCELLED',
  ) ? 'SAME' : 'FINISH')
  const [followUpServiceId, setFollowUpServiceId] = useState('')
  const followUpService = item.availableServices.find((service) => service.publicId === followUpServiceId)
  const [amendReason, setAmendReason] = useState(''); const [amendContent, setAmendContent] = useState('')
  const vitalsDirty = [temperature, pulse, systolic, diastolic, spo2, height, weight].some(Boolean)
  const diagnosisDirty = Boolean(editingDiagnosis || diagnosisReason.trim() || diagnosisCode.trim() || diagnosisName.trim())
  const ordersDirty = Boolean(serviceId) || Object.values(resultDrafts).some(Boolean)
  const otherDrafts = safetyDirty || vitalsDirty || diagnosisDirty || ordersDirty || (canPrescribe && prescriptionProgress.dirty) || Boolean(amendReason || amendContent)
  const unsaved = notesDirty || otherDrafts
  const issues: Array<{ step: ClinicalStep; message: string; focusId?: string }> = completionIssues(item)
  if (canPrescribe) issues.push(...prescriptionCompletionIssues(prescriptionProgress))
  if (safetyDirty) issues.push({ step: 'INTAKE', message: 'Thông tin dị ứng hoặc bệnh nền đang nhập chưa được ghi.' })
  if (vitalsDirty) issues.push({ step: 'INTAKE', message: 'Lần đo sinh hiệu đang nhập chưa được ghi.' })
  if (diagnosisDirty) issues.push({ step: 'EXAM', message: 'Chẩn đoán đang nhập chưa được ghi.' })
  if (ordersDirty) issues.push({ step: 'ORDERS', message: 'Chỉ định hoặc kết quả đang nhập chưa được lưu.' })
  useEffect(() => { onDirtyChange(unsaved) }, [onDirtyChange, unsaved])
  useEffect(() => () => onDirtyChange(false), [onDirtyChange])
  useEffect(() => {
    if (!unsaved) return
    const warn = (event: BeforeUnloadEvent) => { event.preventDefault(); event.returnValue = '' }
    window.addEventListener('beforeunload', warn)
    return () => window.removeEventListener('beforeunload', warn)
  }, [unsaved])
  const saveNotesDraft = async () => {
    if (notesConflict) { goToStage('EXAM'); setWorkflowError('Đối chiếu nội dung khám bị xung đột trước khi tiếp tục.'); return false }
    if (!notesDirty) return true
    let saved: ClinicalEncounterDetail | null = null
    if (await run('Lưu nội dung khám', async () => {
      saved = (await apiClient.clinical.updateNotes(item.publicId, notes, notesVersion)).data
    })) {
      setNotesDraft((current) => ({ ...current, originalNotes: notes,
        notesVersion: (saved as ClinicalEncounterDetail | null)?.rowVersion ?? notesVersion, notesConflict: false }))
      return true
    }
    await queryClient.invalidateQueries({ queryKey: ['clinical-encounter', item.publicId] })
    return false
  }
  const saveNotes = async (event: FormEvent) => {
    event.preventDefault(); await saveNotesDraft()
  }
  const finishEncounter = async () => {
    setWorkflowError('')
    if (issues.length || !await saveNotesDraft()) return
    if (await run('Hoàn tất lượt khám', () => apiClient.clinical.complete(item.publicId))) {
      setStage('FINISH'); onCompleted()
    }
  }
  const openRelatedPage = async (path: string) => {
    if (otherDrafts) { goToStage('FINISH'); setWorkflowError('Hãy ghi hoặc xóa các mục đang nhập trước khi chuyển màn hình.'); return }
    if (await saveNotesDraft()) navigate(path)
  }
  const startEncounter = async () => {
    if (!receiptChecked) return
    if (await run('Bắt đầu lượt khám', () => apiClient.clinical.start(item.publicId, { paymentReceiptChecked: true }))) { goToStage('EXAM'); onStarted() }
  }
  const addVitals = async (event: FormEvent) => {
    event.preventDefault()
    const values = { temperatureC: temperature ? Number(temperature) : undefined, pulseBpm: pulse ? Number(pulse) : undefined,
      systolicBpMmhg: systolic ? Number(systolic) : undefined, diastolicBpMmhg: diastolic ? Number(diastolic) : undefined,
      spo2Percent: spo2 ? Number(spo2) : undefined, heightCm: height ? Number(height) : undefined,
      weightKg: weight ? Number(weight) : undefined }
    if (await run('Ghi sinh hiệu', () => apiClient.clinical.addVitalSigns(item.publicId, values))) {
      setTemperature(''); setPulse(''); setSystolic(''); setDiastolic(''); setSpo2(''); setHeight(''); setWeight('')
    }
  }
  const addDiagnosis = async (event: FormEvent) => {
    event.preventDefault()
    const body = { code: diagnosisCode.trim(), name: diagnosisName.trim(), type: diagnosisType, isPrimary }
    if (editingDiagnosis) {
      if (diagnosisReason.trim().length < 10) return
      if (await run('Sửa chẩn đoán', () => apiClient.clinical.updateDiagnosis(item.publicId, editingDiagnosis.id,
        { ...body, notes: editingDiagnosis.notes, reason: diagnosisReason.trim() }, editingDiagnosis.version))) resetDiagnosis()
    } else if (await run('Ghi chẩn đoán', () => apiClient.clinical.addDiagnosis(item.publicId, body))) resetDiagnosis()
  }
  const orderService = async (event: FormEvent) => {
    event.preventDefault(); if (!serviceId) return
    if (await run('Chỉ định dịch vụ', () => apiClient.clinical.orderService(item.publicId, {
      servicePublicId: serviceId, quantity: Number(quantity), requiresPrepayment: true,
    }))) { setServiceId(''); setQuantity('1') }
  }
  const printCurrentRecord = () => {
    if (unsaved || !item.diagnoses.some((diagnosis) => diagnosis.isPrimary)) {
      goToStage('EXAM', 'clinical-diagnoses')
      setWorkflowError('Lưu nội dung và ghi chẩn đoán chính trước khi in bệnh án.')
      return
    }
    openPrintDocument(clinicalReportPrintDocument(branch, item, printedBy))
  }
  const printFollowUp = () => {
    if (!followUpService || unsaved || !item.diagnoses.some((diagnosis) => diagnosis.isPrimary)) {
      setWorkflowError('Chọn dịch vụ khám tiếp, lưu nội dung và ghi chẩn đoán chính trước khi in phiếu.')
      return
    }
    openPrintDocument(followUpReferralPrintDocument(branch, item, followUpService, printedBy))
  }
  const pendingServices = item.services.filter((service) => service.requiresPrepayment
    && service.type !== 'CONSULTATION'
    && service.status !== 'COMPLETED' && service.status !== 'CANCELLED')
  const amend = async (event: FormEvent) => {
    event.preventDefault()
    if (await run('Thêm phụ lục', () => apiClient.clinical.amend(item.publicId, {
      reason: amendReason.trim(), content: amendContent.trim(),
    }))) { setAmendReason(''); setAmendContent('') }
  }
  const bypassQueueCall = () => {
    if (!receiptChecked) return
    const reason = window.prompt('Lý do bắt đầu khi chưa gọi số (tối thiểu 10 ký tự):')
    if (reason == null) return
    void run('Bắt đầu lượt khám theo ngoại lệ', () => apiClient.clinical.start(item.publicId, {
      queueBypassReason: reason.trim(), paymentReceiptChecked: true,
    })).then((success) => { if (success) { setStage('EXAM'); onStarted() } })
  }
  const setNote = (field: keyof ClinicalNotesRequest, value: string | null) =>
    setNotesDraft((current) => ({ ...current, notes: { ...current.notes, [field]: value } }))
  const latestVital = [...item.vitalSigns].sort((a, b) => b.measuredAtUtc.localeCompare(a.measuredAtUtc))[0]

  return <fieldset className="clinical-editor-fields" disabled={Boolean(busy)} aria-label={`Hồ sơ khám của ${item.patient.fullName}`} aria-busy={Boolean(busy)}>
    <section className="panel"><div className="detail-heading"><div><span className={`status status-${item.status.toLowerCase()}`}>
      {labels[item.status]}</span><h2>{item.patient.fullName}</h2><p>{item.patient.code} · {item.code}</p></div>
      <div className="clinical-actions">
        {canUseBilling && ['COMPLETED', 'SIGNED'].includes(item.status) && <button type="button" className="secondary"
          disabled={Boolean(busy)} onClick={() => void openRelatedPage(workflowUrl('/billing', { branchId: branch.publicId, encounterId: item.publicId }))}>
          Chuyển thu ngân</button>}
        {item.status === 'WAITING' && item.queue?.status === 'CALLED' && <button type="button" disabled={Boolean(busy) || !receiptChecked}
        onClick={() => void startEncounter()}>Bắt đầu khám</button>}
        {item.status === 'WAITING' && item.queue?.status === 'WAITING' && canBypassQueue && <button type="button"
          className="secondary" disabled={Boolean(busy) || !receiptChecked} onClick={bypassQueueCall}>Bắt đầu ngoại lệ</button>}
        {open && <button type="button" className="secondary" disabled={Boolean(busy) || unsaved}
          onClick={printCurrentRecord}>In bản ghi khám tạm</button>}
        {item.status === 'COMPLETED' && <button type="button" className="secondary"
          onClick={() => openPrintDocument(clinicalReportPrintDocument(branch, item, printedBy))}>In bản chờ ký</button>}
        {item.status === 'SIGNED' && <button type="button" className="secondary"
          disabled={!item.signature?.isVerified} title={!item.signature?.isVerified ? 'Không thể in bản chính thức khi dấu ký không hợp lệ.' : undefined}
          onClick={() => openPrintDocument(clinicalReportPrintDocument(branch, item, printedBy))}>In kết quả khám</button>}</div></div>
      <div className="clinical-facts"><span><b>Số:</b> {item.queue?.displayNumber ?? '—'} ({queueLabels[item.queue?.status ?? ''] ?? 'Chưa cấp số'})</span>
        <span><b>Bác sĩ:</b> {item.doctor.fullName}</span><span><b>Phòng:</b> {item.room?.name ?? 'Chưa xếp'}</span>
        <span><b>Đến lúc:</b> {utc(item.arrivedAtUtc)}</span><span><b>Lý do:</b> {item.chiefComplaint ?? 'Chưa ghi'}</span></div>
      {latestVital && <div className="clinical-vitals-summary"><strong>Sinh hiệu gần nhất · {utc(latestVital.measuredAtUtc)}</strong>
        <span>Huyết áp {latestVital.systolicBpMmhg ?? '—'}/{latestVital.diastolicBpMmhg ?? '—'} mmHg</span>
        <span>Mạch {latestVital.pulseBpm ?? '—'}</span><span>Nhiệt độ {latestVital.temperatureC ?? '—'} °C</span>
        <span>SpO₂ {latestVital.spo2Percent ?? '—'}%</span><span>Cân nặng {latestVital.weightKg ?? '—'} kg</span></div>}
      {item.status === 'WAITING' && item.queue?.status === 'WAITING' && !canBypassQueue &&
        <p className="appointment-warning">Gọi bệnh nhân ở hàng chờ phía trên trước khi bắt đầu khám.</p>}
      {item.status === 'WAITING' && <label className="checkbox"><input type="checkbox" checked={receiptChecked} disabled={Boolean(busy)}
        onChange={(event) => setReceiptChecked(event.target.checked)} />Đã đối chiếu phiếu khám có dấu đỏ đã thanh toán tại lễ tân</label>}
      {unsaved && <p className="workflow-hint" role="status">Có nội dung đang nhập chưa lưu.</p>}
      {item.signature && <div className={`clinical-signature ${item.signature.isVerified ? '' : 'clinical-signature-failed'}`}>
        <strong>{item.signature.isVerified ? 'Toàn vẹn đã xác minh' : 'Cảnh báo: hồ sơ không khớp dấu đã ký'} · {utc(item.signature.signedAtUtc)}</strong>
        <span>{item.signature.schemaVersion}</span>
        <code>{item.signature.sha256}</code></div>}
      {item.patientRelease && <p className="form-success">Đã công bố cho bệnh nhân lúc {utc(item.patientRelease.releasedAtUtc)}
        {' '}bởi {item.patientRelease.releasedBy}.</p>}
    </section>
    <nav ref={stepNavRef} className="clinical-section-nav" aria-label="Đi đến mục trong hồ sơ khám">
      {clinicalSteps.map((entry) => <button type="button" key={entry.id} disabled={Boolean(busy)}
        aria-current={stage === entry.id ? 'location' : undefined} className={stage === entry.id ? 'selected-choice' : 'secondary'}
        onClick={() => goToStage(entry.id)}>{entry.label}</button>)}
    </nav>
    <div id="clinical-intake" className="clinical-intake-section" tabIndex={-1}>
    {(item.status === 'WAITING' || item.status === 'IN_PROGRESS') &&
      <PatientSafetyProfile patientId={item.patient.publicId} branchId={branch.publicId} busy={busy} run={run}
        onDirtyChange={setSafetyDirty} editing={item.status === 'WAITING' || open} />}
    {workflowError && <p className="form-error" role="alert">{workflowError}</p>}
    <CollapsiblePanel title="Xem và bổ sung sinh hiệu" detail={`${item.vitalSigns.length} lần đo`} defaultOpen={false}>
      {item.vitalSigns.map((vital) => <p className="clinical-record" key={vital.publicId}>
        {utc(vital.measuredAtUtc)} · {vital.measuredBy}: {vital.temperatureC ?? '—'} °C,
        mạch {vital.pulseBpm ?? '—'}, huyết áp {vital.systolicBpMmhg ?? '—'}/{vital.diastolicBpMmhg ?? '—'},
        SpO₂ {vital.spo2Percent ?? '—'}%, BMI {vital.bmi ?? '—'}
      </p>)}
      {!item.vitalSigns.length && <p>Chưa có lần đo sinh hiệu.</p>}
      {(open || item.status === 'WAITING') && <form className="clinical-form-grid" onSubmit={(event) => void addVitals(event)}>
        <label>Nhiệt độ (°C)<input type="number" step="0.1" min="25" max="45" value={temperature} onChange={(event) => setTemperature(event.target.value)} /></label>
        <label>Mạch (lần/phút)<input type="number" min="10" max="300" value={pulse} onChange={(event) => setPulse(event.target.value)} /></label>
        <label>Huyết áp tâm thu<input type="number" min="30" max="300" value={systolic} onChange={(event) => setSystolic(event.target.value)} /></label>
        <label>Huyết áp tâm trương<input type="number" min="20" max="200" value={diastolic} onChange={(event) => setDiastolic(event.target.value)} /></label>
        <label>SpO₂ (%)<input type="number" step="0.01" min="0" max="100" value={spo2} onChange={(event) => setSpo2(event.target.value)} /></label>
        <label>Chiều cao (cm)<input type="number" step="0.01" min="20" max="300" value={height} onChange={(event) => setHeight(event.target.value)} /></label>
        <label>Cân nặng (kg)<input type="number" step="0.01" min="0.2" max="500" value={weight} onChange={(event) => setWeight(event.target.value)} /></label>
        <button type="submit" disabled={Boolean(busy) || ![temperature, pulse, systolic, diastolic, spo2, height, weight].some(Boolean)}>
          Ghi lần đo</button></form>}
    </CollapsiblePanel>
    </div>
    <div className="clinical-consultation-grid">
    <div id="clinical-exam" className="clinical-exam-column" tabIndex={-1}>
    <CollapsiblePanel title="Nội dung khám" className="clinical-notes-panel">
      {notesConflict && <div className="form-error" role="alert"><p>Nội dung trên máy chủ đã thay đổi. Bản bạn đang nhập vẫn được giữ để đối chiếu.</p>
        <dl>{([
          ['historyOfPresentIllness', 'Bệnh sử'], ['physicalExamination', 'Khám thực thể'],
          ['clinicalAssessment', 'Nhận định'], ['treatmentPlan', 'Kế hoạch điều trị'],
          ['followUpInstructions', 'Dặn dò tái khám'], ['followUpDate', 'Ngày tái khám'],
        ] as const).map(([field, label]) => <div key={field}><dt>{label} trên máy chủ</dt>
          <dd>{serverNotes[field] || '—'}</dd></div>)}</dl>
        <button type="button" className="secondary" onClick={() => {
          setNotesDraft({ notes: serverNotes, originalNotes: serverNotes, notesVersion: item.rowVersion,
            lastSeenVersion: item.rowVersion, notesConflict: false })
        }}>Dùng bản trên máy chủ</button></div>}
      <form className="clinical-notes" onSubmit={(event) => void saveNotes(event)}>
        {([
          ['historyOfPresentIllness', 'Bệnh sử'], ['physicalExamination', 'Khám thực thể'],
          ['clinicalAssessment', 'Nhận định'], ['treatmentPlan', 'Kế hoạch điều trị'],
          ['followUpInstructions', 'Dặn dò tái khám'],
        ] as const).map(([field, label]) => <label key={field}>{label}<textarea maxLength={10000} rows={3}
          disabled={!open || Boolean(busy)} value={notes[field] ?? ''} onChange={(event) => setNote(field, event.target.value)} /></label>)}
        <label>Ngày tái khám<input type="date" disabled={!open || Boolean(busy)} value={notes.followUpDate ?? ''}
          onChange={(event) => setNote('followUpDate', event.target.value || null)} /></label>
        {open && <button type="submit" disabled={Boolean(busy) || !notesDirty || notesConflict}>Lưu nội dung khám</button>}
      </form></CollapsiblePanel>
    <CollapsiblePanel id="clinical-diagnoses" title="Chẩn đoán" detail={`${item.diagnoses.length} mục`}>
      {item.diagnoses.map((diagnosis) => <p className="clinical-record" key={diagnosis.publicId}>
        <strong>{diagnosis.isPrimary ? 'Chính · ' : ''}{diagnosis.code}</strong> — {diagnosis.name} ({diagnosisLabels[diagnosis.type ?? 'FINAL']})
        {open && <button type="button" className="secondary" disabled={Boolean(busy) || diagnosisDirty} onClick={() => {
          setEditingDiagnosis({ id: diagnosis.publicId, version: item.rowVersion, notes: diagnosis.notes ?? null })
          setDiagnosisCode(diagnosis.code); setDiagnosisName(diagnosis.name); setDiagnosisType(diagnosis.type ?? 'FINAL')
          setIsPrimary(Boolean(diagnosis.isPrimary)); setDiagnosisReason('')
        }}>Sửa chẩn đoán</button>}</p>)}
      {!item.diagnoses.length && <p>Chưa có chẩn đoán.</p>}
      {open && <form className="clinical-form-grid" onSubmit={(event) => void addDiagnosis(event)}>
        <label>Mã chẩn đoán<input required maxLength={30} value={diagnosisCode} onChange={(event) => setDiagnosisCode(event.target.value)} /></label>
        <label>Tên chẩn đoán<input required minLength={2} maxLength={500} value={diagnosisName} onChange={(event) => setDiagnosisName(event.target.value)} /></label>
        <label>Loại<select value={diagnosisType} onChange={(event) => setDiagnosisType(event.target.value as typeof diagnosisType)}>
          <option value="PROVISIONAL">Sơ bộ</option><option value="DIFFERENTIAL">Phân biệt</option><option value="FINAL">Cuối cùng</option>
        </select></label><label className="checkbox"><input type="checkbox" checked={isPrimary}
          disabled={!editingDiagnosis && item.diagnoses.some((diagnosis) => diagnosis.isPrimary)} onChange={(event) => setIsPrimary(event.target.checked)} />
          Chẩn đoán chính</label>
        {editingDiagnosis && <label>Lý do sửa chẩn đoán<textarea required minLength={10} maxLength={500}
          value={diagnosisReason} onChange={(event) => setDiagnosisReason(event.target.value)} /></label>}
        <button type="submit" disabled={Boolean(busy) || Boolean(editingDiagnosis && diagnosisReason.trim().length < 10)}>
          {editingDiagnosis ? 'Lưu sửa chẩn đoán' : 'Ghi chẩn đoán'}</button>
        {editingDiagnosis && <button type="button" className="secondary" disabled={Boolean(busy)} onClick={resetDiagnosis}>Hủy sửa</button>}</form>}
      {open && !item.diagnoses.some((diagnosis) => diagnosis.isPrimary) && <p className="workflow-hint">Chẩn đoán đầu tiên được chọn làm chẩn đoán chính. Cần có chẩn đoán chính để hoàn tất lượt khám.</p>}
    </CollapsiblePanel>
    {open && <section className="panel clinical-next-care"><h2>Hướng xử trí tiếp theo</h2>
      <p>Chọn theo bệnh án hiện tại. Có thể thay đổi trước khi hoàn tất lượt khám.</p>
      <div className="clinical-care-choices" role="group" aria-label="Hướng xử trí tiếp theo">
        <button type="button" className={nextCare === 'FINISH' ? 'selected-choice' : 'secondary'}
          aria-pressed={nextCare === 'FINISH'} onClick={() => setNextCare('FINISH')}>
          Khám và kê đơn</button>
        <button type="button" className={nextCare === 'SAME' ? 'selected-choice' : 'secondary'}
          aria-pressed={nextCare === 'SAME'} onClick={() => setNextCare('SAME')}>
          Thêm dịch vụ trong lượt khám</button>
        <button type="button" className={nextCare === 'NEW' ? 'selected-choice' : 'secondary'}
          aria-pressed={nextCare === 'NEW'} onClick={() => setNextCare('NEW')}>
          Chuyển phòng khám tiếp</button>
      </div></section>}
    </div>
    <div id="clinical-orders" className="clinical-orders-column" tabIndex={-1}>
    {open && nextCare === 'NEW' && <section className="panel clinical-next-care"><h2>Phiếu khám tiếp</h2>
      <p>Chọn dịch vụ để quầy xếp phòng, thu phí và phát số cho lượt mới. Bản ghi khám hiện tại cần được lưu trước khi in.</p>
      <label>Dịch vụ khám tiếp<select value={followUpServiceId} onChange={(event) => setFollowUpServiceId(event.target.value)}>
        <option value="">Chọn dịch vụ</option>{item.availableServices.map((service) => <option key={service.publicId} value={service.publicId}>
          {service.name} · {Number(service.priceAmount).toLocaleString('vi-VN')} ₫</option>)}</select></label>
      {followUpService && <p role="status">Phòng khám tiếp: {followUpService.defaultRoom?.name ?? 'Chưa cấu hình phòng mặc định'}
        {followUpService.defaultRoom?.location ? ` · ${followUpService.defaultRoom.location}` : ''}</p>}
      {followUpService && <p>Phí dự kiến {Number(followUpService.priceAmount).toLocaleString('vi-VN')} ₫. Quầy xác nhận lại phòng và giờ còn chỗ.</p>}
      <div className="action-row"><button type="button" className="secondary" disabled={Boolean(busy) || unsaved}
        onClick={printCurrentRecord}>In bản ghi khám tạm</button>
        <button type="button" disabled={Boolean(busy) || unsaved || !followUpService} onClick={printFollowUp}>
          In phiếu khám tiếp & yêu cầu thu tiền</button></div>
      <p className="workflow-hint">Tại quầy, lễ tân đối chiếu phiếu, tạo lượt đến trực tiếp, chọn đúng dịch vụ và tích đã nhận tiền. Sau khi thu, in biên lai và đóng dấu lên phiếu giấy.</p>
    </section>}
    {canPrescribe && <ClinicalPrescriptionPanel key={`${branch.publicId}:${item.publicId}`} encounterId={item.publicId}
      branchId={branch.publicId} editable={open} busy={busy} run={run} onProgressChange={setPrescriptionProgress} />}
    <CollapsiblePanel id="clinical-services" title="Chỉ định & kết quả" detail={`${item.services.length} dịch vụ`}>
      {item.services.map((service) => <ClinicalServiceResultRow key={service.publicId} service={service} open={open} busy={busy} run={run} onDirtyChange={trackResultDraft}
        onCancel={(reason) => run('Hủy chỉ định', () => apiClient.clinical.cancelServiceOrder(item.publicId, service.publicId, { reason }, item.rowVersion))} />)}
      {!item.services.length && <p>Chưa có dịch vụ.</p>}
      {open && nextCare === 'SAME' && <form className="clinical-form-grid" onSubmit={(event) => void orderService(event)}>
        <label>Dịch vụ<select required value={serviceId} onChange={(event) => setServiceId(event.target.value)}>
          <option value="">Chọn dịch vụ</option>{item.availableServices.map((service) => <option key={service.publicId} value={service.publicId}>
            {service.name} · {Number(service.priceAmount).toLocaleString('vi-VN')} ₫</option>)}</select></label>
        {serviceId && <p className="workflow-hint" role="status">Phòng thực hiện: {
        item.availableServices.find((service) => service.publicId === serviceId)?.defaultRoom?.name ?? 'Chưa cấu hình phòng mặc định'}
        {' · '}{item.availableServices.find((service) => service.publicId === serviceId)?.defaultRoom?.location ?? 'Hỏi quầy tiếp nhận vị trí phòng'}</p>}
      <label>Số lượng<input required type="number" min="0.001" max="1000" step="0.001" value={quantity}
          onChange={(event) => setQuantity(event.target.value)} /></label><button type="submit" disabled={Boolean(busy) || !serviceId}>
          Thêm chỉ định</button></form>}
    </CollapsiblePanel>
    {open && pendingServices.length > 0 && <section className="panel clinical-next-care">
      <h2>Phiếu chỉ định đang chờ</h2><p>Quầy thu tiền và xác nhận trên hệ thống trước khi dịch vụ được thực hiện. Kết quả cần hoàn tất trước khi đóng bệnh án.</p>
      <button type="button" className="secondary" disabled={Boolean(busy) || unsaved}
        onClick={() => openPrintDocument(serviceOrderPrintDocument(branch, item, printedBy))}>
        In phiếu chỉ định & tạm tính</button></section>}
    </div>
    </div>
    <div id="clinical-finish" tabIndex={-1}>
    <section className="panel clinical-completion"><h2>{open ? 'Kiểm tra trước khi hoàn tất' : item.status === 'COMPLETED' ? 'Ký hồ sơ khám' : 'Trạng thái hồ sơ'}</h2>
      {failure && <p className="form-error" role="alert">{failure}</p>}
      {open ? <>
        <div className="clinical-review-list">
          <p><strong>Bệnh nhân:</strong> {item.patient.fullName} · {item.patient.code}</p>
          <p><strong>Chẩn đoán chính:</strong> {item.diagnoses.find((diagnosis) => diagnosis.isPrimary)?.name ?? 'Chưa ghi'}</p>
          <p><strong>Nội dung khám:</strong> {notesConflict ? 'Cần đối chiếu bản cập nhật' : notesDirty ? 'Sẽ lưu khi hoàn tất' : 'Đã lưu'}</p>
          <p><strong>Dịch vụ:</strong> {item.services.filter((service) => service.status !== 'CANCELLED').length} chỉ định đang hiệu lực</p>
        </div>
        {!!issues.length && <div className="clinical-pending-items" role="status"><h3>Cần xử lý trước</h3>
          {issues.map((issue, index) => <div key={`${issue.step}-${index}`}><span>{issue.message}</span>
            <button type="button" className="secondary" onClick={() => goToStage(issue.step,
              issue.focusId ?? (issue.step === 'EXAM' ? 'clinical-diagnoses' : issue.step === 'ORDERS' ? 'clinical-services' : undefined))}>Mở mục cần xử lý</button></div>)}</div>}
        <p>Hoàn tất sẽ kết thúc lượt đang khám. Bác sĩ ký hồ sơ ở bước tiếp theo.</p>
        <button type="button" disabled={Boolean(busy) || Boolean(issues.length) || notesConflict} onClick={() => void finishEncounter()}>
          {busy ? busy + '…' : notesDirty ? 'Lưu nội dung & hoàn tất khám' : 'Hoàn tất lượt khám'}</button>
      </> : item.status === 'COMPLETED' ? <><p>Lượt khám đã hoàn tất. Kiểm tra nội dung trước khi ký; nội dung đã ký chỉ được bổ sung bằng phụ lục.</p>
        <button type="button" disabled={Boolean(busy)} onClick={() => void run('Ký hồ sơ', () => apiClient.clinical.sign(item.publicId))}>Ký hồ sơ</button></>
        : item.status === 'SIGNED' ? <><p>Hồ sơ đã ký. Có thể in kết quả hoặc công bố để bệnh nhân xem.</p>
          {!item.patientRelease && <button type="button" disabled={Boolean(busy)}
            onClick={() => void run('Công bố cho bệnh nhân', () => apiClient.clinical.releaseToPatient(item.publicId))}>Công bố cho bệnh nhân</button>}</>
          : <p>Bắt đầu khám sau khi bệnh nhân được gọi vào phòng để nhập nội dung và hoàn tất.</p>}
    </section>
    {item.status === 'SIGNED' && <CollapsiblePanel title="Phụ lục sau ký" detail={`${item.amendments.length} phụ lục`} defaultOpen={false}>
      {item.amendments.map((amendment) => <article className="clinical-record" key={amendment.publicId}>
        <strong>#{amendment.number} · {amendment.reason}</strong><p>{amendment.content}</p>
        <small>{amendment.amendedBy} · {utc(amendment.amendedAtUtc)}</small></article>)}
      {!item.amendments.length && <p>Chưa có phụ lục.</p>}
      <form className="clinical-notes" onSubmit={(event) => void amend(event)}>
        <label>Lý do bổ sung<input required minLength={10} maxLength={1000} value={amendReason}
          onChange={(event) => setAmendReason(event.target.value)} /></label>
        <label>Nội dung phụ lục<textarea required maxLength={20000} rows={4} value={amendContent}
          onChange={(event) => setAmendContent(event.target.value)} /></label>
        <button type="submit" disabled={Boolean(busy)}>Thêm phụ lục</button></form></CollapsiblePanel>}
    </div>
    <div className="clinical-action-bar" role="region" aria-label="Thao tác với lượt khám">
      <div><strong>{item.patient.fullName}</strong><span role="status">{busy ? `${busy}…` : unsaved ? 'Có nội dung chưa lưu'
        : open && issues.length ? `${issues.length} mục cần xử lý trước khi hoàn tất` : labels[item.status]}</span></div>
      <div className="action-row">
        {open && <button type="button" className="secondary" disabled={Boolean(busy) || !notesDirty || notesConflict}
          onClick={() => void saveNotesDraft()}>Lưu nội dung khám</button>}
        {open && canPrescribe && <button type="button" className="secondary" disabled={Boolean(busy)}
          onClick={() => goToStage('ORDERS', 'clinical-prescriptions')}>Đơn thuốc</button>}
        {open && <button type="button" disabled={Boolean(busy)} onClick={() => goToStage('FINISH')}>Kiểm tra & hoàn tất</button>}
        {item.status === 'COMPLETED' && <button type="button" disabled={Boolean(busy)} onClick={() => goToStage('FINISH')}>Kiểm tra & ký hồ sơ</button>}
        {item.status === 'SIGNED' && <button type="button" className="secondary" disabled={Boolean(busy)}
          onClick={() => goToStage('FINISH')}>Kết quả & công bố</button>}
        {item.status === 'WAITING' && item.queue?.status === 'CALLED' && <button type="button" disabled={Boolean(busy) || !receiptChecked}
          onClick={() => void startEncounter()}>Bắt đầu khám</button>}
      </div>
    </div>
  </fieldset>
}
