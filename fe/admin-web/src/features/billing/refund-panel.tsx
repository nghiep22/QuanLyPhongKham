import { ApiClientError } from '@clinic/generated-api-client'
import type { ServiceRefundRequest } from '@clinic/generated-api-types'
import { useQueryClient, type UseQueryResult } from '@tanstack/react-query'
import { useState, type FormEvent } from 'react'
import { clearPendingOperation, executeIdempotent, hasPendingOperation } from '../../shared/api/idempotent-operation'
import { CollapsiblePanel } from '../../shared/ui/collapsible-panel'
import { usePaymentConfirmation } from '../../shared/use-payment-confirmation'

export type RefundBody = ServiceRefundRequest
type Method = RefundBody['method']
/** `key` identifies one refundable state: it must change once that refund has been recorded. */
export type RefundRow = {
  key: string; publicId: string; patientName: string; patientCode: string; subject: string; summary: string; detail: string
  paymentNumber: string; paymentMethod: Method; refundableAmount: string; refundNumber: string | null
}
const methodLabels: Record<Method, string> = {
  CASH: 'Tiền mặt', CARD: 'Thẻ', BANK_TRANSFER: 'Chuyển khoản', EWALLET: 'Ví điện tử', OTHER: 'Khác',
}
export const money = (value: string | number) => `${Number(value).toLocaleString('vi-VN')} ₫`

export function RefundPanel({ title, emptyText, scopePrefix, codePrefix, branchId, query, submitRefund }: {
  title: string; emptyText: string; scopePrefix: string; codePrefix: string; branchId: string
  query: UseQueryResult<RefundRow[]>
  submitRefund: (publicId: string, body: RefundBody, idempotencyKey: string) => Promise<unknown>
}) {
  const client = useQueryClient()
  const [selectedKey, setSelectedKey] = useState('')
  const [method, setMethod] = useState<Method>('CASH')
  const [transactionId, setTransactionId] = useState('')
  const [reason, setReason] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [notice, setNotice] = useState('')
  const rows = query.data ?? []
  const waiting = rows.filter((row) => Number(row.refundableAmount) > 0)
  const selected = waiting.find((row) => row.key === selectedKey)
  const [confirmed, setConfirmed] = usePaymentConfirmation(selected ? {
    branchId, subjectId: selected.publicId, patientId: selected.patientCode, serviceId: selected.publicId,
    amount: selected.refundableAmount, method, externalTransactionId: `${transactionId}|REFUND:${reason}`,
  } : null)
  const scope = `${scopePrefix}:${selectedKey}`
  const pending = Boolean(selected && hasPendingOperation(scope))
  const isRejection = (cause: unknown) => cause instanceof ApiClientError && cause.code.startsWith(codePrefix)
  const choose = (row: RefundRow) => {
    setSelectedKey(row.key); setMethod(row.paymentMethod); setTransactionId(''); setReason('')
    setConfirmed(false); setError(''); setNotice('')
  }
  const reconcile = async () => {
    if (busy) return
    setBusy(true); setError(''); setNotice('')
    try {
      const latest = await query.refetch({ throwOnError: true })
      const row = latest.data?.find((item) => item.key === selectedKey)
      if (latest.data && (!row || Number(row.refundableAmount) <= 0)) {
        clearPendingOperation(scope); setSelectedKey('')
        setNotice(row?.refundNumber ? `Đã đối chiếu: khoản này đã hoàn theo phiếu ${row.refundNumber}.`
          : 'Đã đối chiếu: khoản này không còn chờ hoàn.')
      } else setNotice('Hệ thống chưa ghi nhận khoản hoàn. Giữ nguyên thông tin rồi gửi lại cùng giao dịch.')
    } catch (cause) { setError(cause instanceof Error ? cause.message : 'Không tải được trạng thái mới.') }
    finally { setBusy(false) }
  }
  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!selected || !confirmed || busy || reason.trim().length < 10 || (method !== 'CASH' && !transactionId.trim())) return
    const body: RefundBody = { amount: Number(selected.refundableAmount), method, reason: reason.trim(),
      ...(method === 'CASH' ? {} : { externalTransactionId: transactionId.trim() }) }
    setBusy(true); setError(''); setNotice('')
    try {
      await executeIdempotent(scope, body, (key) => submitRefund(selected.publicId, body, key), undefined, isRejection)
      setNotice(`Đã ghi nhận hoàn ${money(selected.refundableAmount)} cho ${selected.patientName}.`)
      setSelectedKey('')
      await Promise.all([query.refetch(), client.invalidateQueries({ queryKey: ['billing-workspace', branchId] }),
        client.invalidateQueries({ queryKey: ['billing-invoice'] })])
    } catch (cause) {
      setConfirmed(false)
      if (isRejection(cause)) void query.refetch()
      setError(cause instanceof Error ? cause.message : 'Chưa rõ kết quả hoàn tiền. Tải lại để đối chiếu trước khi thử lại.')
    } finally { setBusy(false) }
  }

  return <CollapsiblePanel title={title}
    detail={`${waiting.length} chờ hoàn`} defaultOpen={waiting.length > 0 || Boolean(notice)} scrollable={!selected}>
    {notice && <div className="form-success" role="status">{notice}</div>}
    {error && <div className="form-error" role="alert">{error}</div>}
    {query.isPending ? <p>Đang tải khoản chờ hoàn…</p> : query.isError
      ? <div className="form-error" role="alert">Không tải được khoản chờ hoàn.
        <button type="button" className="secondary" onClick={() => void query.refetch()}>Thử lại</button></div>
      : !rows.length && <p>{emptyText}</p>}
    <div className="clinical-list-grid">{rows.map((row) => <article className="clinical-record" key={row.key}>
      <strong>{row.patientName} · {row.patientCode}</strong>
      <p>{row.summary}</p>
      <small>Phiếu thu {row.paymentNumber} ({methodLabels[row.paymentMethod]}) · {row.detail}</small>
      <div className="action-row">{Number(row.refundableAmount) > 0
        ? <button type="button" className="secondary" disabled={busy} onClick={() => choose(row)}>Đối chiếu & hoàn {money(row.refundableAmount)}</button>
        : <span className="status status-confirmed">Đã hoàn · {row.refundNumber}</span>}</div>
    </article>)}</div>
    {selected && <form className="medicine-payment-review" onSubmit={(event) => void submit(event)}>
      <fieldset disabled={busy}><legend>Hoàn tiền cho {selected.patientName}</legend>
        <p>{selected.subject} · <strong>{money(selected.refundableAmount)}</strong></p>
        <label>Phương thức<select value={method} onChange={(event) => { setMethod(event.target.value as Method); setConfirmed(false) }}>
          {Object.entries(methodLabels).map(([value, label]) => <option key={value} value={value}>{label}</option>)}</select></label>
        {method !== 'CASH' && <label>Mã giao dịch hoàn<input required maxLength={150} value={transactionId}
          onChange={(event) => { setTransactionId(event.target.value); setConfirmed(false) }} /></label>}
        <label>Lý do hoàn tiền<input required minLength={10} maxLength={500} value={reason}
          onChange={(event) => { setReason(event.target.value); setConfirmed(false) }} /></label>
        <label className="checkbox"><input type="checkbox" checked={confirmed} onChange={(event) => setConfirmed(event.target.checked)} />
          Đã đối chiếu đúng bệnh nhân, phiếu thu và số tiền thực hoàn</label>
        {pending && <p role="status">Giao dịch trước chưa rõ kết quả. Giữ nguyên thông tin khi gửi lại, hoặc tải lại để đối chiếu.</p>}
        <div className="action-row"><button type="submit" disabled={!confirmed || reason.trim().length < 10}>
          {busy ? 'Đang ghi nhận…' : 'Ghi nhận đã hoàn tiền'}</button>
          {pending && <button type="button" className="secondary" onClick={() => void reconcile()}>Tải lại để đối chiếu</button>}
          <button type="button" className="secondary" onClick={() => setSelectedKey('')}>Đóng</button></div>
      </fieldset></form>}
  </CollapsiblePanel>
}
