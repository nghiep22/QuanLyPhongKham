import { ApiClientError } from '@clinic/generated-api-client'
import type { ServiceRefund, ServiceRefundRequest } from '@clinic/generated-api-types'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useState, type FormEvent } from 'react'
import { apiClient } from '../../shared/api/client'
import { clearPendingOperation, executeIdempotent, hasPendingOperation } from '../../shared/api/idempotent-operation'
import { CollapsiblePanel } from '../../shared/ui/collapsible-panel'
import { usePaymentConfirmation } from '../../shared/use-payment-confirmation'

type Method = ServiceRefundRequest['method']
const methodLabels: Record<Method, string> = {
  CASH: 'Tiền mặt', CARD: 'Thẻ', BANK_TRANSFER: 'Chuyển khoản', EWALLET: 'Ví điện tử', OTHER: 'Khác',
}
const money = (value: string | number) => `${Number(value).toLocaleString('vi-VN')} ₫`

export function ServiceRefundPanel({ branchId, userId }: { branchId: string; userId: string }) {
  const client = useQueryClient()
  const refunds = useQuery({ queryKey: ['service-refunds', branchId],
    queryFn: () => apiClient.billing.serviceRefunds(branchId), refetchInterval: 10_000 })
  const [selectedId, setSelectedId] = useState('')
  const [method, setMethod] = useState<Method>('CASH')
  const [transactionId, setTransactionId] = useState('')
  const [reason, setReason] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [notice, setNotice] = useState('')
  const rows = refunds.data?.data ?? []
  const waiting = rows.filter((row) => Number(row.refundableAmount) > 0)
  const selected = waiting.find((row) => row.publicId === selectedId)
  const [confirmed, setConfirmed] = usePaymentConfirmation(selected ? {
    branchId, subjectId: selected.publicId, patientId: selected.patientCode, serviceId: selected.publicId,
    amount: selected.refundableAmount, method, externalTransactionId: `${transactionId}|REFUND:${reason}`,
  } : null)
  const scope = `${userId}:service-refund:${selectedId}`
  const pending = Boolean(selected && hasPendingOperation(scope))
  const choose = (row: ServiceRefund) => {
    setSelectedId(row.publicId); setMethod(row.paymentMethod); setTransactionId(''); setReason('')
    setConfirmed(false); setError(''); setNotice('')
  }
  const reconcile = async () => {
    if (busy) return
    setBusy(true); setError(''); setNotice('')
    try {
      const latest = await refunds.refetch({ throwOnError: true })
      const row = latest.data?.data.find((item) => item.publicId === selectedId)
      if (row?.refundNumber && Number(row.refundableAmount) <= 0) {
        clearPendingOperation(scope); setSelectedId('')
        setNotice(`Đã đối chiếu: khoản này đã hoàn theo phiếu ${row.refundNumber}.`)
      } else setNotice('Hệ thống chưa ghi nhận khoản hoàn. Giữ nguyên thông tin rồi gửi lại cùng giao dịch.')
    } catch (cause) { setError(cause instanceof Error ? cause.message : 'Không tải được trạng thái mới.') }
    finally { setBusy(false) }
  }
  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!selected || !confirmed || busy || reason.trim().length < 10 || (method !== 'CASH' && !transactionId.trim())) return
    const body: ServiceRefundRequest = { amount: Number(selected.refundableAmount), method, reason: reason.trim(),
      ...(method === 'CASH' ? {} : { externalTransactionId: transactionId.trim() }) }
    setBusy(true); setError(''); setNotice('')
    try {
      await executeIdempotent(scope, body, (key) => apiClient.billing.refundService(selected.publicId, body, key),
        undefined, (cause) => cause.code.startsWith('SERVICE_REFUND_'))
      setNotice(`Đã ghi nhận hoàn ${money(selected.refundableAmount)} cho ${selected.patientName}.`)
      setSelectedId('')
      await Promise.all([refunds.refetch(), client.invalidateQueries({ queryKey: ['billing-workspace', branchId] }),
        client.invalidateQueries({ queryKey: ['billing-invoice'] })])
    } catch (cause) {
      setConfirmed(false)
      if (cause instanceof ApiClientError && cause.code.startsWith('SERVICE_REFUND_')) void refunds.refetch()
      setError(cause instanceof Error ? cause.message : 'Chưa rõ kết quả hoàn tiền. Tải lại để đối chiếu trước khi thử lại.')
    } finally { setBusy(false) }
  }

  return <CollapsiblePanel title="Hoàn tiền chỉ định đã hủy"
    detail={`${waiting.length} chờ hoàn`} defaultOpen={waiting.length > 0 || Boolean(notice)} scrollable={!selected}>
    {notice && <div className="form-success" role="status">{notice}</div>}
    {error && <div className="form-error" role="alert">{error}</div>}
    {refunds.isPending ? <p>Đang tải khoản chờ hoàn…</p> : refunds.isError
      ? <div className="form-error" role="alert">Không tải được khoản chờ hoàn.
        <button type="button" className="secondary" onClick={() => void refunds.refetch()}>Thử lại</button></div>
      : !rows.length && <p>Không có chỉ định đã hủy cần hoàn tiền.</p>}
    <div className="clinical-list-grid">{rows.map((row) => <article className="clinical-record" key={row.publicId}>
      <strong>{row.patientName} · {row.patientCode}</strong>
      <p>{row.encounterCode} · {row.serviceName} · {money(row.paidAmount)}</p>
      <small>Phiếu thu {row.paymentNumber} ({methodLabels[row.paymentMethod]}) · Lý do hủy: {row.cancellationReason}</small>
      <div className="action-row">{Number(row.refundableAmount) > 0
        ? <button type="button" className="secondary" disabled={busy} onClick={() => choose(row)}>Đối chiếu & hoàn {money(row.refundableAmount)}</button>
        : <span className="status status-confirmed">Đã hoàn · {row.refundNumber}</span>}</div>
    </article>)}</div>
    {selected && <form className="medicine-payment-review" onSubmit={(event) => void submit(event)}>
      <fieldset disabled={busy}><legend>Hoàn tiền cho {selected.patientName}</legend>
        <p>{selected.serviceName} · <strong>{money(selected.refundableAmount)}</strong></p>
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
          <button type="button" className="secondary" onClick={() => setSelectedId('')}>Đóng</button></div>
      </fieldset></form>}
  </CollapsiblePanel>
}
