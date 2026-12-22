import { useEffect, useState } from 'react'
import { useQuery } from '@tanstack/react-query'
import type { MedicinePaymentOrder, MedicinePaymentRequest, MedicineRefundRequest, ReceptionWorkspace } from '@clinic/generated-api-types'
import { apiClient } from '../../shared/api/client'
import { executeIdempotent, hasPendingOperation, clearPendingOperation } from '../../shared/api/idempotent-operation'
import { usePaymentConfirmation } from '../../shared/use-payment-confirmation'
import { medicinePaymentReceiptPrintDocument, openPrintDocument } from '../../shared/printing'
import { CollapsiblePanel } from '../../shared/ui/collapsible-panel'
import { useAuth } from '../auth/auth-context'

export function MedicinePaymentDesk({ branch, onBusyChange, onDirtyChange }: {
  branch: ReceptionWorkspace['branch']; onBusyChange: (value: boolean) => void; onDirtyChange: (value: boolean) => void
}) {
  const { user } = useAuth()
  const canRefund = Boolean(user?.permissions.includes('PAYMENT_REFUND'))
  const orders = useQuery({ queryKey: ['medicine-payments', branch.publicId],
    queryFn: () => apiClient.registration.medicinePayments(branch.publicId), refetchInterval: 10_000 })
  const [selection, setSelection] = useState<{ id: string; refund: boolean } | null>(null)
  const [method, setMethod] = useState<MedicinePaymentRequest['method']>('CASH')
  const [transactionId, setTransactionId] = useState('')
  const [reason, setReason] = useState('')
  const [refundAmount, setRefundAmount] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [notice, setNotice] = useState('')
  const rows = orders.data?.data ?? []
  const selected = rows.find((row) => row.publicId === selection?.id)
  const amount = selection?.refund ? Number(refundAmount) : Number(selected?.balanceDue ?? 0)
  const [confirmed, setConfirmed] = usePaymentConfirmation(selected ? {
    branchId: branch.publicId, subjectId: selected.publicId, patientId: selected.patientCode,
    serviceId: selected.dispensationPublicId ?? selected.publicId, amount: String(amount), method,
    externalTransactionId: `${transactionId}|${selection?.refund ? `REFUND:${reason}` : 'PAY'}`,
  } : null)
  const scope = `${user?.publicId}:reception:medicine-${selection?.refund ? 'refund' : 'pay'}:${selected?.publicId ?? ''}`
  const pending = Boolean(selected && hasPendingOperation(scope))
  useEffect(() => { onBusyChange(busy) }, [busy, onBusyChange])
  useEffect(() => { onDirtyChange(Boolean(selection)) }, [selection, onDirtyChange])
  useEffect(() => () => { onBusyChange(false); onDirtyChange(false) }, [onBusyChange, onDirtyChange])
  const choose = (row: MedicinePaymentOrder, refund = false) => {
    setSelection({ id: row.publicId, refund }); setMethod('CASH'); setTransactionId(''); setReason('');
    setRefundAmount(String(Math.max(0, Number(row.refundableAmount)))); setConfirmed(false); setError(''); setNotice('')
    window.requestAnimationFrame(() => document.getElementById('medicine-payment-review')?.scrollIntoView({ behavior: 'smooth', block: 'start' }))
  }
  const reconcile = async () => {
    if (busy) return
    setBusy(true); setError('')
    try {
      const latest = await orders.refetch({ throwOnError: true })
      const row = latest.data?.data.find((item) => item.publicId === selection?.id)
      if (!selection?.refund && row?.paymentCleared) {
        clearPendingOperation(scope); setSelection(null); setConfirmed(false)
        setNotice('Đã đối chiếu khoản thu. In phiếu thu, đóng dấu đỏ rồi hướng dẫn bệnh nhân đến nhà thuốc.')
      } else setNotice('Đã tải trạng thái mới. Đối chiếu khoản thu/hoàn thực tế; thử lại giữ nguyên thông tin và khóa giao dịch cũ.')
    } catch (cause) { setError(cause instanceof Error ? cause.message : 'Chưa đối chiếu được giao dịch.') }
    finally { setBusy(false) }
  }
  const submit = async () => {
    if (!selected?.dispensationPublicId || !confirmed || busy || orders.isFetching || !Number.isFinite(amount) || amount < 0
      || (selection?.refund && (!canRefund || !selected.paymentPublicId || amount <= 0 || reason.trim().length < 10))) return
    setBusy(true); setError(''); setNotice('')
    try {
      const common = { method, ...(method === 'CASH' ? {} : { externalTransactionId: transactionId.trim() }) }
      if (selection?.refund) {
        const body: MedicineRefundRequest = { ...common, paymentPublicId: selected.paymentPublicId!, amount, reason: reason.trim() }
        await executeIdempotent(scope, body, (key) => apiClient.registration.refundMedicine(selected.dispensationPublicId!, body, key))
        setNotice('Đã ghi nhận hoàn tiền. Phiếu cũ không còn đủ điều kiện nhận thuốc; đối chiếu lại trước khi thu và đóng dấu mới.')
      } else {
        const body: MedicinePaymentRequest = { ...common, expectedAmount: amount }
        await executeIdempotent(scope, body, (key) => apiClient.registration.payMedicine(selected.dispensationPublicId!, body, key))
        setNotice('Đã ghi nhận tiền thuốc. In phiếu thu, đóng dấu đỏ đã thanh toán rồi hướng dẫn bệnh nhân đến nhà thuốc.')
      }
      setSelection(null); setConfirmed(false)
      await orders.refetch()
    } catch (cause) { setConfirmed(false); setError(cause instanceof Error ? cause.message : 'Chưa rõ kết quả. Tải lại để đối chiếu trước khi thử lại.') }
    finally { setBusy(false) }
  }
  return <section className="panel medicine-payment-desk"><h2>Thanh toán thuốc tại lễ tân</h2>
    <p>Bệnh nhân thanh toán và lấy dấu đỏ tại đây trước khi đến nhận thuốc. Nhà thuốc soạn nội bộ để chốt số lượng và giá lô.</p>
    <button type="button" className="secondary" disabled={busy} onClick={() => void reconcile()}>Tải lại để đối chiếu</button>
    {error && <p className="form-error" role="alert">{error}</p>}{notice && <p className="form-success" role="status">{notice}</p>}
    {orders.isPending ? <p>Đang tải đơn chờ thanh toán…</p> : orders.isError ? <p className="form-error" role="alert">Không tải được danh sách. Tải lại trước khi thu tiền.</p>
      : <CollapsiblePanel title="Đơn thuốc và phiếu thu" detail={`${rows.length} phiếu`} scrollable>
        {!rows.length && <p>Chưa có đơn thuốc đã phát hành tại chi nhánh.</p>}
        {rows.map((row) => <article className="clinical-record" key={row.publicId}>
          <strong>{row.patientName} · {row.patientCode}</strong><p>{row.prescriptionCode} · {row.dispensationCode ?? 'Chờ nhà thuốc soạn'}</p>
          <p>{row.handedOverAtUtc ? 'Đã giao thuốc' : ['EXPIRED', 'CANCELLED'].includes(row.preparationStatus) ? 'Đơn hết hạn hoặc đã hủy. Đối chiếu hoàn tiền; không giao thuốc.' : row.paymentCleared ? `Đã thanh toán · ${row.paymentNumber}`
            : row.preparationStatus === 'COMPLETED' ? `Chờ thanh toán: ${Number(row.balanceDue).toLocaleString('vi-VN')} ₫` : 'Nhà thuốc đang chuẩn bị, chưa chốt tiền'}</p>
          <div className="action-row">
            {!row.handedOverAtUtc && !row.paymentCleared && row.preparationStatus === 'COMPLETED' && row.items.length > 0 && <button type="button" disabled={busy}
              onClick={() => choose(row)}>Đối chiếu & thu tiền thuốc</button>}
            {row.paymentCleared && row.paymentNumber && row.preparationStatus === 'COMPLETED' && <button type="button" className="secondary" disabled={busy}
              onClick={() => openPrintDocument(medicinePaymentReceiptPrintDocument(branch, row, user?.displayName))}>In phiếu thu để đóng dấu đỏ</button>}
            {canRefund && row.refundAllowed && row.paymentPublicId && Number(row.refundableAmount) > 0 && <button type="button" className="secondary" disabled={busy}
              onClick={() => choose(row, true)}>Hoàn khoản thu trước khi giao</button>}
          </div>
        </article>)}
      </CollapsiblePanel>}
    {selected && <form id="medicine-payment-review" className="medicine-payment-review" onSubmit={(event) => { event.preventDefault(); void submit() }}>
      <fieldset disabled={busy}><legend>{selection?.refund ? 'Hoàn tiền trước khi giao thuốc' : 'Thu tiền thuốc'} · {selected.patientName}</legend>
        {selected.items.map((item, index) => <p key={index}>{item.medicineName} · Lô {item.batchNumber} · {Number(item.quantity).toLocaleString('vi-VN')} × {Number(item.unitPrice).toLocaleString('vi-VN')} ₫</p>)}
        {selection?.refund ? <><label>Số tiền hoàn<input required type="number" min="0.01" step="0.01" max={Number(selected.refundableAmount)} value={refundAmount}
          onChange={(event) => { setRefundAmount(event.target.value); setConfirmed(false) }} /></label>
          <label>Lý do hoàn tiền<input required minLength={10} maxLength={500} value={reason} onChange={(event) => { setReason(event.target.value); setConfirmed(false) }} /></label></>
          : <p><strong>Số tiền cần thu: {amount.toLocaleString('vi-VN')} ₫</strong></p>}
        <label>Phương thức<select value={method} onChange={(event) => { setMethod(event.target.value as typeof method); setConfirmed(false) }}>
          <option value="CASH">Tiền mặt</option><option value="BANK_TRANSFER">Chuyển khoản</option><option value="CARD">Thẻ</option><option value="EWALLET">Ví điện tử</option><option value="OTHER">Khác</option></select></label>
        {method !== 'CASH' && <label>Mã giao dịch<input required maxLength={150} value={transactionId} onChange={(event) => { setTransactionId(event.target.value); setConfirmed(false) }} /></label>}
        <label className="checkbox"><input type="checkbox" checked={confirmed} onChange={(event) => setConfirmed(event.target.checked)} />
          Đã đối chiếu đúng bệnh nhân, phiếu thuốc và số tiền {selection?.refund ? 'thực hoàn' : 'thực nhận'}</label>
        <div className="action-row"><button type="submit" disabled={busy || !confirmed || orders.isFetching}>
          {selection?.refund ? 'Ghi nhận đã hoàn tiền' : 'Ghi nhận đã thanh toán thuốc'}</button>
          <button type="button" className="secondary" onClick={() => { setSelection(null); setConfirmed(false) }}>Đóng</button></div>
        {pending && <p role="status">Giao dịch trước chưa rõ kết quả. Giữ nguyên dữ liệu khi thử lại hoặc tải lại để đối chiếu.</p>}
      </fieldset>
    </form>}
  </section>
}
