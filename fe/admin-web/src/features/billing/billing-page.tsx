import { usePendingOperations } from '../../shared/api/use-pending-operations'
import { PendingOperationPanel } from '../../shared/ui/pending-operation-panel'
import { useWorkingBranch } from '../../shared/use-working-branch'
import { ApiClientError } from '@clinic/generated-api-client'
import type { InvoiceDetailResponse } from '@clinic/generated-api-types'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useLayoutEffect, useRef, useState, type FormEvent } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { apiClient } from '../../shared/api/client'
import { clearPendingOperation, executeIdempotent, verifyPendingOperation, type PendingOperation } from '../../shared/api/idempotent-operation'
import { invoicePrintDocument, openPrintDocument, paymentReceiptPrintDocument, refundReceiptPrintDocument } from '../../shared/printing'
import { CollapsiblePanel } from '../../shared/ui/collapsible-panel'
import { useAuth } from '../auth/auth-context'
import { getAdminAccess } from '../auth/admin-access'
import { MedicineRefundPanel } from './medicine-refund-panel'
import { ServiceRefundPanel } from './service-refund-panel'
import { WorkListLimit, WorkListSearch } from '../../shared/ui/work-list-search'
import { hidesOpenWork, useWorkListQuery } from '../../shared/work-list'
import { workflowUrl } from '../../shared/workflow-url'

function message(error: unknown) {
  if (!(error instanceof ApiClientError)) return error instanceof Error ? error.message : 'Không thể kết nối hệ thống. Hãy thử lại.'
  if (error.status === 403) return 'Bạn không có quyền thu ngân tại chi nhánh này.'
  if (error.status === 409) return `${error.message} Tải lại hóa đơn trước khi thử tiếp.`
  return error.message
}
const money = (value: string | number) => `${Number(value).toLocaleString('vi-VN')} ₫`
const methodName: Record<string, string> = {
  CASH: 'Tiền mặt', CARD: 'Thẻ', BANK_TRANSFER: 'Chuyển khoản', EWALLET: 'Ví điện tử', OTHER: 'Khác',
}
const issueBlockerCodes = ['BILLING_ENCOUNTER_NOT_COMPLETE', 'BILLING_SERVICES_NOT_COMPLETE',
  'BILLING_DRAFT_PRESCRIPTION', 'BILLING_OPEN_DISPENSATION',
  'BILLING_PREPAYMENT_EXCEEDS_PAYABLE', 'BILLING_INSURANCE_EXCEEDS_TOTAL']
const isUnsettled = (status: string | null) => status === null || ['DRAFT', 'ISSUED', 'PARTIALLY_PAID'].includes(status)
const isIssueBlocker = (error: ApiClientError) => error.status === 409 && issueBlockerCodes.includes(error.code)

function InsuranceEditor({ serverAmount, busy, onSave }: {
  serverAmount: string; busy: boolean; onSave: (amount: number) => Promise<boolean>
}) {
  const [draft, setDraft] = useState({ amount: serverAmount, original: serverAmount,
    lastSeenServerAmount: serverAmount, conflict: false })
  if (serverAmount !== draft.lastSeenServerAmount) {
    setDraft(draft.amount !== draft.original
      ? { ...draft, lastSeenServerAmount: serverAmount, conflict: true }
      : { amount: serverAmount, original: serverAmount, lastSeenServerAmount: serverAmount, conflict: false })
  }
  const { amount, original, conflict } = draft
  const dirty = amount !== original

  const save = async (event: FormEvent) => {
    event.preventDefault()
    if (!dirty || conflict) return
    if (await onSave(Number(amount))) setDraft((current) => ({ ...current, original: amount, conflict: false }))
  }

  return <form className="clinical-form-grid" onSubmit={(event) => void save(event)}>
    <label>Số tiền bảo hiểm<input required type="number" min="0" step="0.01" value={amount}
      onChange={(event) => setDraft((current) => ({ ...current, amount: event.target.value }))} /></label>
    {conflict && <div className="form-error" role="alert">Hóa đơn đã thay đổi khi bạn đang sửa. Tải giá trị mới rồi nhập lại.</div>}
    {conflict && <button type="button" className="secondary" onClick={() => {
      setDraft({ amount: serverAmount, original: serverAmount, lastSeenServerAmount: serverAmount, conflict: false })
    }}>Tải giá trị mới</button>}
    <button type="submit" disabled={busy || !dirty || conflict}>Lưu bảo hiểm</button>
  </form>
}

export function BillingPage() {
  const { user } = useAuth()
  const { canUseClinical, canUsePharmacy } = getAdminAccess(user)
  const [params] = useSearchParams()
  const requestedBranchId = params.get('branchId') ?? ''
  const focusedEncounterId = params.get('encounterId') ?? ''
  const queryClient = useQueryClient()
  const [selectedOverrideId, setSelectedId] = useState('')
  const [busy, setBusy] = useState('')
  const [error, setError] = useState<unknown>(null)
  const [issueBlocker, setIssueBlocker] = useState<{ invoiceId: string; code: string } | null>(null)
  const [notice, setNotice] = useState('')
  const [reconciledScope, setReconciledScope] = useState('')
  const [reconciling, setReconciling] = useState(false)
  const [itemName, setItemName] = useState('')
  const [itemCode, setItemCode] = useState('')
  const [itemQuantity, setItemQuantity] = useState('1')
  const [itemPrice, setItemPrice] = useState('0')
  const [itemDiscount, setItemDiscount] = useState('0')
  const [paymentAmount, setPaymentAmount] = useState('')
  const [paymentMethod, setPaymentMethod] = useState<'CASH' | 'CARD' | 'BANK_TRANSFER' | 'EWALLET' | 'OTHER'>('CASH')
  const [transactionId, setTransactionId] = useState('')

  const branches = useQuery({ queryKey: ['billing-branches'], queryFn: () => apiClient.billing.branches() })
  const [branchId, setBranchId] = useWorkingBranch(branches.data?.data)
  const selectedBranch = branches.data?.data.some((branch) => branch.publicId === branchId)
    ? branchId : branches.data?.data[0]?.publicId || ''
  const [listQuery, setListQuery] = useWorkListQuery(selectedBranch)
  const listFilter = { ...(listQuery ? { query: listQuery } : {}), ...(focusedEncounterId ? { encounterPublicId: focusedEncounterId } : {}) }
  const workspaceKey = ['billing-workspace', selectedBranch, listFilter]
  const workspace = useQuery({ queryKey: workspaceKey,
    queryFn: () => apiClient.billing.workspace(selectedBranch, listFilter), enabled: Boolean(selectedBranch),
    // Giữ màn đang mở trong lúc tìm; không mượn dữ liệu của chi nhánh khác.
    placeholderData: (previous, previousQuery) => previousQuery?.queryKey[1] === selectedBranch ? previous : undefined })
  const focusedInvoice = focusedEncounterId && (!requestedBranchId || requestedBranchId === selectedBranch)
    ? workspace.data?.data.invoices.find((item) => item.encounterPublicId === focusedEncounterId)?.publicId
      ?? workspace.data?.data.encounters.find((item) => item.publicId === focusedEncounterId)?.activeInvoicePublicId
    : null
  const selectedId = selectedOverrideId || focusedInvoice || ''
  const currentContext = useRef<{ userId: string; branchId: string; entityId: string } | null>(null)
  useLayoutEffect(() => {
    currentContext.current = { userId: user?.publicId ?? '', branchId: selectedBranch, entityId: selectedId }
    return () => { currentContext.current = null }
  }, [user?.publicId, selectedBranch, selectedId])
  const invoice = useQuery({ queryKey: ['billing-invoice', selectedId],
    queryFn: () => apiClient.billing.get(selectedId), enabled: Boolean(selectedId) })

  const pendingState = usePendingOperations(user?.publicId ?? '', 'billing', [
    ...(workspace.data?.data.invoices ?? []).map((entry): PendingOperation => ({
      scope: `${user?.publicId}:billing:pay:${entry.publicId}`,
      context: { userId: user?.publicId ?? '', branchId: selectedBranch, entityId: entry.publicId, kind: 'billing-payment' },
    })),
    ...(invoice.data?.data.payments ?? []).map((entry): PendingOperation => ({
      scope: `${user?.publicId}:billing:refund:${entry.publicId}`,
      context: { userId: user?.publicId ?? '', branchId: selectedBranch, entityId: selectedId, kind: 'billing-refund' },
    })),
  ])
  const issueScope = `${user?.publicId}:billing:issue:${selectedId}`
  const issuePending = pendingState.operations.some((operation) => operation.scope === issueScope
    && operation.context.branchId === selectedBranch && operation.context.entityId === selectedId)
  const refresh = () => {
    void queryClient.invalidateQueries({ queryKey: ['billing-workspace', selectedBranch] })
    if (selectedId) void queryClient.invalidateQueries({ queryKey: ['billing-invoice', selectedId] })
  }
  const run = async (label: string, operation: () => Promise<unknown>) => {
    setBusy(label); setError(null); setNotice(''); setReconciledScope('')
    try { await operation(); refresh()
      setNotice(`${label} thành công.`); return true }
    catch (cause) { setError(cause); return false }
    finally { setBusy('') }
  }
  const selectInvoice = (id: string) => {
    setSelectedId(id); setReconciledScope('')
    setError(null); setIssueBlocker(null)
    setItemCode(''); setItemName(''); setItemQuantity('1'); setItemPrice('0'); setItemDiscount('0')
    setPaymentAmount(''); setPaymentMethod('CASH'); setTransactionId('')
  }
  const stillCurrent = (operation: PendingOperation) => operation.context.userId === currentContext.current?.userId
    && operation.context.branchId === currentContext.current?.branchId && operation.context.entityId === currentContext.current?.entityId
  const pendingMatches = (operation: PendingOperation) => operation.context.userId === user?.publicId
    && operation.context.branchId === selectedBranch && operation.context.entityId === selectedId
  const reconcilePending = async (pending: PendingOperation) => {
    if (busy || reconciling || !pendingMatches(pending)) return
    setReconciling(true); setReconciledScope(''); setError(null); setNotice('')
    const { branchId, entityId } = pending.context
    try {
      const verified = await verifyPendingOperation(pending.scope, () => stillCurrent(pending), async () => {
        await Promise.all([
          queryClient.cancelQueries({ queryKey: ['billing-workspace', branchId] }),
          queryClient.cancelQueries({ queryKey: ['billing-invoice', entityId], exact: true }),
        ])
        const [workspaceResult, invoiceResult] = await Promise.all([
          apiClient.billing.workspace(branchId, listFilter), apiClient.billing.get(entityId),
        ])
        if (!stillCurrent(pending)) return
        queryClient.setQueryData(workspaceKey, workspaceResult)
        queryClient.setQueryData(['billing-invoice', entityId], invoiceResult)
      })
      if (!verified) return
      if (pending.context.kind !== 'billing-issue') { setReconciledScope(pending.scope); return }
      const checkedInvoice = queryClient.getQueryData<InvoiceDetailResponse>(['billing-invoice', entityId])?.data
      if (!checkedInvoice) return
      if (checkedInvoice.status === 'DRAFT') {
        setNotice('Hóa đơn vẫn là bản nháp. Chọn Gửi lại phát hành để dùng khóa của yêu cầu trước.')
        return
      }
      clearPendingOperation(pending.scope)
      setIssueBlocker(null)
      setNotice(checkedInvoice.status === 'VOID' ? `Đã xác nhận hóa đơn ${checkedInvoice.number} đã hủy.`
        : `Đã xác nhận hóa đơn ${checkedInvoice.number} đã phát hành.`)
    } catch (cause) { setError(cause) }
    finally { setReconciling(false) }
  }
  const create = async (encounterId: string, supersedesInvoicePublicId?: string) => {
    let created = ''
    if (await run(supersedesInvoicePublicId ? 'Tạo hóa đơn thay thế' : 'Tạo hóa đơn nháp', async () => {
      created = (await apiClient.billing.create(encounterId,
        supersedesInvoicePublicId ? { supersedesInvoicePublicId } : {})).data.publicId
    }))
      selectInvoice(created)
  }
  const addItem = async (event: FormEvent) => {
    event.preventDefault()
    if (await run('Thêm khoản thu', () => apiClient.billing.addItem(selectedId, {
      code: itemCode.trim() || null, name: itemName.trim(), quantity: Number(itemQuantity),
      unitPrice: Number(itemPrice), discountAmount: Number(itemDiscount), taxRatePercent: 0,
    }))) { setItemCode(''); setItemName(''); setItemQuantity('1'); setItemPrice('0'); setItemDiscount('0') }
  }
  const issue = async (invoiceId: string) => {
    if (busy || reconciling || !user || !selectedBranch || invoiceId !== selectedId) return
    const operation: PendingOperation = { scope: issueScope,
      context: { userId: user.publicId, branchId: selectedBranch, entityId: invoiceId, kind: 'billing-issue' } }
    const body = {}
    setIssueBlocker(null)
    await run('Phát hành hóa đơn', async () => {
      try {
        const result = await executeIdempotent(operation.scope, body,
          (key) => apiClient.billing.issue(invoiceId, body, key), operation.context, isIssueBlocker)
        const queryKey = ['billing-invoice', invoiceId]
        if (stillCurrent(operation)) await queryClient.cancelQueries({ queryKey, exact: true })
        if (stillCurrent(operation)) queryClient.setQueryData(queryKey, result)
      }
      catch (cause) {
        if (cause instanceof ApiClientError && isIssueBlocker(cause))
          setIssueBlocker({ invoiceId, code: cause.code })
        throw cause
      }
    })
  }
  const pay = async (event: FormEvent) => {
    event.preventDefault()
    const body = {
      amount: Number(paymentAmount), method: paymentMethod,
      externalTransactionId: paymentMethod === 'CASH' ? null : transactionId.trim(),
    }
    const scope = `${user?.publicId}:billing:pay:${selectedId}`
    if (await run('Ghi nhận thanh toán', () => executeIdempotent(scope, body,
      (key) => apiClient.billing.pay(selectedId, body, key), { userId: user!.publicId, branchId: selectedBranch, entityId: selectedId, kind: 'billing-payment' }))) { setPaymentAmount(''); setTransactionId('') }
  }
  const refund = async (allocationId: string, refundableAmount: string) => {
    const raw = window.prompt(`Số tiền hoàn tối đa ${money(refundableAmount)}`, refundableAmount)
    if (!raw) return
    const reason = window.prompt('Lý do hoàn tiền')
    if (!reason) return
    const body = { amount: Number(raw), method: 'CASH' as const, reason: reason.trim() }
    const scope = `${user?.publicId}:billing:refund:${allocationId}`
    await run('Hoàn tiền', () => executeIdempotent(scope, body,
      (key) => apiClient.billing.refund(allocationId, body, key), { userId: user!.publicId, branchId: selectedBranch, entityId: selectedId, kind: 'billing-refund' }))
  }

  if (branches.isLoading) return <div className="page-state">Đang tải phạm vi thu ngân…</div>
  if (branches.error) return <div className="page-state error-state">{message(branches.error)}</div>
  if (!branches.data?.data.length) return <div className="panel page-state">Tài khoản chưa có quyền thu ngân tại chi nhánh nào.</div>
  const data = workspace.data?.data
  const bill = invoice.data?.data
  const branch = branches.data.data.find((entry) => entry.publicId === selectedBranch) ?? branches.data.data[0]

  return <>
    <header><div><span className="eyebrow">THANH TOÁN VÀ HÓA ĐƠN</span><h1>Thu ngân</h1>
      <p>Đồng bộ khoản thu, phát hành hóa đơn, thu từng phần, hoàn tiền và VOID có kiểm soát.</p></div></header>
    <section className="panel clinical-toolbar"><label>Chi nhánh<select value={selectedBranch}
      disabled={Boolean(busy) || reconciling}
      onChange={(event) => { setBranchId(event.target.value); selectInvoice('') }}>
      {branches.data.data.map((branch) => <option key={branch.publicId} value={branch.publicId}>{branch.name}</option>)}</select></label>
      <button type="button" className="secondary" onClick={refresh}>Tải lại</button>
      <WorkListSearch key={selectedBranch} label="Tìm bệnh nhân, mã lượt khám hoặc số hóa đơn" query={listQuery}
        disabled={Boolean(busy) || reconciling} onSearch={(next) => {
          if (selectedId) setSelectedId(selectedId) // Giữ hóa đơn đang mở dù không khớp từ khóa.
          setListQuery(next)
        }} /></section>
    {notice && <div className="form-success" role="status">{notice}</div>}
    {Boolean(error) && <div className="form-error" role="alert">{message(error)}</div>}
    <PendingOperationPanel operations={pendingState.operations} legacyCount={pendingState.legacyCount} branches={branches.data.data}
      working={Boolean(busy) || reconciling} reconciledScope={reconciledScope} matches={pendingMatches}
      describe={(operation) => workspace.data?.data.invoices.find((item) => item.publicId === operation.context.entityId)?.number
        ?? (operation.context.kind === 'billing-issue' ? 'Mở hóa đơn gốc để kiểm tra trạng thái phát hành.' : 'Mở hóa đơn gốc để kiểm tra khoản thu/hoàn.')}
      open={(operation) => { setBranchId(operation.context.branchId); selectInvoice(operation.context.entityId) }}
      reconcile={(operation) => void reconcilePending(operation)}
      startNew={(operation) => {
        if (busy || reconciling || !pendingMatches(operation) || reconciledScope !== operation.scope) return
        if (!window.confirm('Bạn đã đối chiếu giao dịch thực tế, xác nhận kết quả và muốn bắt đầu giao dịch mới?')) return
        clearPendingOperation(operation.scope); setReconciledScope(''); setError(null)
      }} />
    {selectedBranch && user?.permissions.includes('PAYMENT_REFUND')
      && <div key={selectedBranch}><ServiceRefundPanel branchId={selectedBranch} userId={user.publicId} />
        <MedicineRefundPanel branchId={selectedBranch} userId={user.publicId} /></div>}
    {workspace.isLoading ? <section className="panel page-state">Đang tải dữ liệu thu ngân…</section>
      : workspace.error ? <section className="panel error-state page-state">{message(workspace.error)}</section>
        : data && <>
          {focusedEncounterId && !listQuery && (!requestedBranchId || requestedBranchId === selectedBranch)
            && <div className="panel workflow-context" role="status">
            <strong>Lượt khám được chuyển đến thu ngân</strong>
            {data.encounters.some((item) => item.publicId === focusedEncounterId)
              || data.invoices.some((item) => item.encounterPublicId === focusedEncounterId)
              ? <span>Lượt được đánh dấu bên dưới. Hóa đơn đã có sẽ mở tự động.</span>
              : <span>Chưa thấy lượt này trong phạm vi lập hóa đơn. Tải lại sau khi hoàn tất công việc lâm sàng và cấp thuốc.</span>}
          </div>}
          <CollapsiblePanel title="Lượt khám có thể lập hóa đơn" detail={`${data.encounters.length} lượt`}
            defaultOpen={Boolean(focusedEncounterId) || Boolean(listQuery) || !data.invoices.length} scrollable>
            <WorkListLimit truncated={data.encountersTruncated} shown={data.encounters.length} noun="lượt khám" searching={Boolean(listQuery)}
              openHidden={hidesOpenWork(data.encountersTruncated, data.encounters, (item) => isUnsettled(item.activeInvoiceStatus))} />
            <div className="clinical-list-grid">{data.encounters.map((encounter) => <article
              className={`clinical-record${encounter.publicId === focusedEncounterId
                && (!requestedBranchId || requestedBranchId === selectedBranch) ? ' workflow-focused' : ''}`}
              key={encounter.publicId}>
              <strong>{encounter.patientName} · {encounter.patientCode}</strong>
              <p>{encounter.code} · <span className="status">{encounter.status}</span></p>
              {encounter.activeInvoicePublicId
                ? <button type="button" className="secondary" onClick={() => selectInvoice(encounter.activeInvoicePublicId ?? '')}>
                  Mở hóa đơn {encounter.activeInvoiceStatus}</button>
                : <button type="button" disabled={Boolean(busy)} onClick={() => void create(encounter.publicId)}>Tạo hóa đơn</button>}
            </article>)}</div>
            {!data.encounters.length && <p>{listQuery ? 'Không có lượt khám nào khớp từ khóa.' : 'Chưa có lượt khám trong phạm vi lập hóa đơn.'}</p>}</CollapsiblePanel>
          <div className="clinical-workspace"><CollapsiblePanel title="Hóa đơn" detail={`${data.invoices.length} hóa đơn`}
            scrollable className="compact-list-panel">
            <WorkListLimit truncated={data.invoicesTruncated} shown={data.invoices.length} noun="hóa đơn" searching={Boolean(listQuery)}
              openHidden={hidesOpenWork(data.invoicesTruncated, data.invoices, (item) => isUnsettled(item.status))} />
            {data.invoices.map((entry) => <button type="button" key={entry.publicId}
              className={`clinical-list-item ${selectedId === entry.publicId ? 'selected' : ''}`}
              disabled={Boolean(busy) || reconciling} onClick={() => selectInvoice(entry.publicId)}><span className="status">{entry.status}</span>
              <strong>{entry.patientName}</strong><small>{entry.number} · {entry.encounterCode}</small>
              <small>{entry.status === 'DRAFT' ? 'Tạm tính' : 'Còn thu'} {money(entry.balanceDue)}</small></button>)}
            {!data.invoices.length && <p>{listQuery ? 'Không có hóa đơn nào khớp từ khóa.' : 'Chưa có hóa đơn tại chi nhánh.'}</p>}</CollapsiblePanel>
            <div className="clinical-detail">{!selectedId ? <section className="panel page-state">Chọn hóa đơn để thao tác.</section>
              : invoice.isLoading ? <section className="panel page-state">Đang tải hóa đơn…</section>
                : invoice.error ? <section className="panel error-state page-state">{message(invoice.error)}</section>
                  : bill && <>
                    <section className="panel"><div className="detail-heading"><div><h2>{bill.number}</h2>
                      <p>{bill.patientName} · {bill.patientCode} · {bill.encounterCode}</p></div><div className="action-row">
                        <span className="status">{bill.status}</span><button type="button" className="secondary"
                          onClick={() => openPrintDocument(invoicePrintDocument(branch, bill, user?.displayName ?? null))}>
                          {bill.status === 'DRAFT' ? 'In tạm tính' : 'In bảng kê'}</button></div></div>
                      <div className="summary-grid"><div><span>Tổng cộng</span><strong>{money(bill.totalAmount)}</strong></div>
                        <div><span>Bảo hiểm</span><strong>{money(bill.insuranceAmount)}</strong></div>
                        <div><span>Đã thu ròng</span><strong>{money(Number(bill.paidAmount) - Number(bill.refundedAmount))}</strong></div>
                        <div><span>{bill.status === 'DRAFT' ? 'Dự kiến còn thu' : 'Còn phải thu'}</span><strong>{money(bill.status === 'DRAFT' ? bill.estimatedBalanceDue ?? bill.balanceDue : bill.balanceDue)}</strong></div></div>
                      {Number(bill.creditAmount ?? 0) > 0 && <p role="status">Ghi giảm do trả thuốc sau phát hành: <strong>{money(bill.creditAmount!)}</strong>.
                        {Number(bill.refundDueAmount ?? 0) > 0 && <> Còn phải hoàn <strong>{money(bill.refundDueAmount!)}</strong> tại mục “Hoàn tiền thuốc trả lại”.</>}</p>}
                      {bill.status === 'DRAFT' && <div role="status"><p>Đã thu trước chờ đối trừ: <strong>{money(bill.unappliedPrepaymentAmount ?? '0')}</strong>. Khoản này được đối trừ khi phát hành.</p>
                        {Number(bill.unappliedPrepaymentAmount ?? 0) > Number(bill.balanceDue) && <p className="form-error">Khoản thu trước vượt chi phí. Hoàn phần dư trước khi phát hành: chỉ định đã hủy hoàn tại mục “Hoàn tiền chỉ định đã hủy”, thuốc đã trả hoàn tại mục “Hoàn tiền thuốc trả lại”, khoản khác hoàn tại tiếp nhận.</p>}</div>}
                      <h3>Khoản thu</h3>{bill.items.map((item) => <article className="clinical-record" key={item.publicId}>
                        <strong>{item.name}</strong><p>{item.type} · {Number(item.quantity).toLocaleString('vi-VN')} × {money(item.unitPrice)}</p>
                        <small>Giảm {money(item.discountAmount)} · Thành tiền {money(item.lineTotal)}</small></article>)}
                      {!bill.items.length && <p>Hóa đơn chưa có khoản thu.</p>}
                      {bill.status === 'DRAFT' && <div className="action-row"><button type="button" disabled={Boolean(busy)}
                        onClick={() => void run('Đồng bộ dịch vụ và thuốc', () => apiClient.billing.synchronize(bill.publicId))}>Đồng bộ khoản thu</button>
                        <button type="button" disabled={Boolean(busy) || reconciling || invoice.isFetching || (!issuePending && !bill.items.length)}
                          onClick={() => void issue(bill.publicId)}>{issuePending ? 'Gửi lại phát hành' : 'Phát hành'}</button></div>}
                      {issueBlocker?.invoiceId === bill.publicId && bill.status === 'DRAFT' && <div className="notice">
                        <p>Hoàn tất bước còn thiếu rồi tải lại hóa đơn và phát hành lại.</p>
                        {['BILLING_ENCOUNTER_NOT_COMPLETE', 'BILLING_SERVICES_NOT_COMPLETE'].includes(issueBlocker.code)
                          ? canUseClinical && <Link className="secondary workflow-link" to={workflowUrl('/clinical', { branchId: selectedBranch, encounterId: bill.encounterPublicId })}>Mở lượt khám để xử lý</Link>
                          : ['BILLING_DRAFT_PRESCRIPTION', 'BILLING_OPEN_DISPENSATION'].includes(issueBlocker.code) && canUsePharmacy && <Link className="secondary workflow-link" to={workflowUrl('/pharmacy', { branchId: selectedBranch, encounterId: bill.encounterPublicId })}>Mở nhà thuốc để xử lý</Link>}
                      </div>}
                      {['DRAFT', 'ISSUED'].includes(bill.status) && <button type="button" className="secondary" disabled={Boolean(busy)}
                        onClick={() => { const why = window.prompt('Lý do VOID hóa đơn');
                          if (why) void run('VOID hóa đơn', () => apiClient.billing.void(bill.publicId, { reason: why })) }}>VOID hóa đơn</button>}
                      {bill.status === 'VOID' && <button type="button" disabled={Boolean(busy)}
                        onClick={() => void create(bill.encounterPublicId, bill.publicId)}>Tạo hóa đơn thay thế</button>}
                    </section>
                    {bill.status === 'DRAFT' && <><section className="panel"><h2>Phần bảo hiểm</h2>
                      <InsuranceEditor key={bill.publicId} serverAmount={String(bill.insuranceAmount)} busy={Boolean(busy)}
                        onSave={(amount) => run('Cập nhật bảo hiểm', () => apiClient.billing.setInsurance(bill.publicId,
                          { amount }))} /></section>
                      <section className="panel"><h2>Khoản thu thủ công</h2><form className="clinical-form-grid" onSubmit={(event) => void addItem(event)}>
                        <label>Mã khoản<input maxLength={40} value={itemCode} onChange={(event) => setItemCode(event.target.value)} /></label>
                        <label>Tên khoản<input required maxLength={300} value={itemName} onChange={(event) => setItemName(event.target.value)} /></label>
                        <label>Số lượng<input required type="number" min="0.001" step="0.001" value={itemQuantity} onChange={(event) => setItemQuantity(event.target.value)} /></label>
                        <label>Đơn giá<input required type="number" min="0" step="0.01" value={itemPrice} onChange={(event) => setItemPrice(event.target.value)} /></label>
                        <label>Giảm giá<input required type="number" min="0" step="0.01" value={itemDiscount} onChange={(event) => setItemDiscount(event.target.value)} /></label>
                        <button type="submit" disabled={Boolean(busy)}>Thêm khoản thu</button></form></section></>}
                    {['ISSUED', 'PARTIALLY_PAID'].includes(bill.status) && <section className="panel"><h2>Thu tiền</h2>
                      <form className="clinical-form-grid" onSubmit={(event) => void pay(event)}><label>Số tiền<input required type="number"
                        min="0.01" max={bill.balanceDue} step="0.01" value={paymentAmount} onChange={(event) => setPaymentAmount(event.target.value)} /></label>
                        <label>Phương thức<select value={paymentMethod} onChange={(event) => setPaymentMethod(event.target.value as typeof paymentMethod)}>
                          {Object.entries(methodName).map(([code, name]) => <option key={code} value={code}>{name}</option>)}</select></label>
                        {paymentMethod !== 'CASH' && <label>Mã giao dịch<input required maxLength={150} value={transactionId}
                          onChange={(event) => setTransactionId(event.target.value)} /></label>}
                        <button type="submit" disabled={Boolean(busy)}>Ghi nhận thanh toán</button></form></section>}
                    {!!bill.payments.length && <CollapsiblePanel title="Thanh toán & hoàn tiền" detail={`${bill.payments.length} lần thu · ${bill.refunds.length} lần hoàn`} defaultOpen={false} scrollable>
                      {bill.payments.map((payment) => <article className="clinical-record" key={payment.publicId}>
                        <strong>{payment.number} · {money(payment.amount)}</strong><p>{methodName[payment.method] ?? payment.method}</p>
                        <small>Còn có thể hoàn {money(payment.refundableAmount)}</small>
                        <div className="action-row">{payment.status === 'SUCCEEDED' && <button type="button" className="secondary"
                          onClick={() => openPrintDocument(paymentReceiptPrintDocument(branch, bill, payment, user?.displayName ?? null))}>In phiếu thu</button>}
                          {Number(payment.refundableAmount) > 0 && <button type="button" className="secondary" disabled={Boolean(busy)}
                            onClick={() => void refund(payment.publicId, payment.refundableAmount)}>Hoàn tiền</button>}</div>
                      </article>)}
                      {bill.refunds.map((entry) => <article className="clinical-record" key={entry.publicId}>
                        <p>Hoàn {entry.number}: {money(entry.amount)} · {entry.reason}</p>
                        {entry.status === 'SUCCEEDED' && <button type="button" className="secondary"
                          onClick={() => openPrintDocument(refundReceiptPrintDocument(branch, bill, entry, user?.displayName ?? null))}>
                          In phiếu hoàn tiền</button>}</article>)}</CollapsiblePanel>}
                  </>}</div></div>
        </>}
  </>
}
