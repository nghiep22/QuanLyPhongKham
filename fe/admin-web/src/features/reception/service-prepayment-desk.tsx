import { ApiClientError } from '@clinic/generated-api-client'
import type { ReceptionWorkspace, ServicePrepaymentRequest } from '@clinic/generated-api-types'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useEffect, useState } from 'react'
import { apiClient } from '../../shared/api/client'
import { clearPendingOperation, executeIdempotent, hasPendingOperation } from '../../shared/api/idempotent-operation'
import { openPrintDocument, servicePrepaymentReceiptPrintDocument } from '../../shared/printing'
import { CollapsiblePanel } from '../../shared/ui/collapsible-panel'
import { WorkListLimit, WorkListSearch } from '../../shared/ui/work-list-search'
import { hidesOpenWork, useWorkListQuery } from '../../shared/work-list'
import { useAuth } from '../auth/auth-context'
import { usePaymentConfirmation } from '../../shared/use-payment-confirmation'

type Method = ServicePrepaymentRequest['method']
const methodLabels: Record<Method, string> = {
  CASH: 'Tiền mặt', CARD: 'Thẻ', BANK_TRANSFER: 'Chuyển khoản', EWALLET: 'Ví điện tử', OTHER: 'Khác',
}

export function ServicePrepaymentDesk({ branch, printedBy, onBusyChange, onDirtyChange }: {
  branch: ReceptionWorkspace['branch']; printedBy: string | null
  onBusyChange?: (busy: boolean) => void
  onDirtyChange?: (dirty: boolean) => void
}) {
  const { user } = useAuth()
  const client = useQueryClient()
  const queryKey = ['reception-service-prepayments', branch.publicId]
  const [query, setQuery] = useWorkListQuery(branch.publicId)
  const orders = useQuery({ queryKey: [...queryKey, query],
    queryFn: () => apiClient.registration.servicePrepayments(branch.publicId, query), refetchInterval: 10_000 })
  const [selectedId, setSelectedId] = useState('')
  const [selectedEncounterCode, setSelectedEncounterCode] = useState('')
  useEffect(() => { onDirtyChange?.(Boolean(selectedId)) }, [selectedId, onDirtyChange])
  useEffect(() => () => onDirtyChange?.(false), [onDirtyChange])
  const [method, setMethod] = useState<Method>('CASH')
  const [transactionId, setTransactionId] = useState('')
  const [busy, setBusy] = useState(false)
  useEffect(() => { onBusyChange?.(busy) }, [busy, onBusyChange])
  useEffect(() => () => onBusyChange?.(false), [onBusyChange])
  const [error, setError] = useState('')
  const [notice, setNotice] = useState('')
  const [reconciled, setReconciled] = useState(false)
  const rows = orders.data?.data ?? []
  const unpaid = rows.filter((row) => !row.paymentNumber)
  const openHidden = hidesOpenWork(Boolean(orders.data?.meta.truncated), rows, (row) => !row.paymentNumber)
  const selected = rows.find((row) => row.publicId === selectedId && !row.paymentNumber)
  const [confirmed, setConfirmed] = usePaymentConfirmation(selected ? {
    branchId: branch.publicId, subjectId: selected.publicId, patientId: selected.patientCode,
    serviceId: selected.publicId, amount: selected.amount, method, externalTransactionId: transactionId,
  } : null)
  const scope = `${user?.publicId}:reception:service-payment:${selectedId}`
  const pending = Boolean(selectedId && hasPendingOperation(scope))
  const pay = async () => {
    if (!selected || !confirmed || busy || (method !== 'CASH' && !transactionId.trim())) return
    const body: ServicePrepaymentRequest = { method, expectedAmount: Number(selected.amount),
      ...(method === 'CASH' ? {} : { externalTransactionId: transactionId.trim() }) }
    setBusy(true); setError(''); setNotice(''); setReconciled(false)
    try {
      await executeIdempotent(scope, body, (key) => apiClient.registration.payService(selected.publicId, body, key))
      setNotice(`Đã ghi nhận ${Number(selected.amount).toLocaleString('vi-VN')} ₫ cho ${selected.serviceName}. In phiếu thu rồi đóng dấu lên phiếu chỉ định.`)
      setSelectedId(''); setConfirmed(false); setTransactionId('')
      await client.invalidateQueries({ queryKey })
    } catch (cause) {
      if (cause instanceof ApiClientError && cause.code === 'REGISTRATION_PRICE_CHANGED') {
        setConfirmed(false); void client.invalidateQueries({ queryKey })
      }
      setError(cause instanceof Error ? cause.message : 'Không ghi nhận được tiền. Hãy thử lại cùng giao dịch.')
    } finally { setBusy(false) }
  }
  const reconcile = async () => {
    if (busy || !pending) return
    setBusy(true); setError(''); setReconciled(false)
    try {
      // Đọc thẳng theo mã lượt khám: phiếu vừa thu có thể đã nằm ngoài giới hạn của danh sách.
      const latest = await apiClient.registration.servicePrepayments(branch.publicId, selectedEncounterCode)
      const order = latest.data.find((row) => row.publicId === selectedId)
      await client.invalidateQueries({ queryKey })
      if (order?.paymentNumber) {
        clearPendingOperation(scope)
        setNotice(`Đã đối chiếu khoản thu ${order.paymentNumber}. Bạn có thể in lại phiếu thu trong danh sách.`)
        setSelectedId(''); setConfirmed(false); setTransactionId('')
      } else if (order) setReconciled(true)
      else setError('Chỉ định không còn trong danh sách. Kiểm tra lịch sử thu tiền trước khi tiếp tục.')
    } catch (cause) {
      setError(cause instanceof ApiClientError ? cause.message : 'Không tải được trạng thái mới. Hãy thử đối chiếu lại.')
    } finally { setBusy(false) }
  }

  return <CollapsiblePanel title="Phiếu chỉ định chờ thu tiền" detail={`${unpaid.length}${openHidden ? '+' : ''} chưa thu · ${rows.length - unpaid.length} đã thu`}
    defaultOpen scrollable>
    <WorkListSearch key={branch.publicId} label="Tìm bệnh nhân, số thứ tự hoặc mã lượt khám" query={query} disabled={busy}
      onSearch={(next) => { setQuery(next); setSelectedId(''); setConfirmed(false) }} />
    <WorkListLimit truncated={orders.data?.meta.truncated} shown={rows.length} noun="phiếu chỉ định"
      searching={Boolean(query)} openHidden={openHidden} />
    {orders.isLoading ? <p>Đang tải phiếu chỉ định…</p> : orders.error
      ? <div className="form-error" role="alert">Không tải được phiếu chỉ định.
          <button type="button" className="secondary" onClick={() => void orders.refetch()}>Thử lại</button></div>
        : rows.length ? <div className="clinical-list-grid">{rows.map((row) => <article className="clinical-record" key={row.publicId}>
          <strong>{row.displayNumber ?? row.encounterCode} · {row.patientName}</strong>
          <p>{row.patientCode} · {row.serviceName} · {Number(row.amount).toLocaleString('vi-VN')} ₫</p>
          {row.destinationRoom && <p>Phòng thực hiện: {row.destinationRoom.name} · {row.destinationRoom.location ?? 'Hỏi quầy tiếp nhận vị trí phòng'}</p>}
          <small>Bác sĩ chỉ định: {row.doctorName}</small>
          {row.paymentNumber ? <div className="action-row"><span className="status status-confirmed">
            Đã thanh toán · {row.paymentNumber}</span><button type="button" className="secondary"
            onClick={() => openPrintDocument(servicePrepaymentReceiptPrintDocument(branch, row, printedBy))}>
              In phiếu thu</button></div>
            : <button type="button" className="secondary" disabled={busy} onClick={() => {
              setSelectedId(row.publicId); setSelectedEncounterCode(row.encounterCode); setConfirmed(false); setError(''); setNotice('')
              setReconciled(false)
            }}>Đối chiếu & thu tiền</button>}
        </article>)}</div> : <p>{query ? 'Không có phiếu chỉ định nào khớp từ khóa.' : 'Chưa có phiếu chỉ định cần thu.'}</p>}
    {selected && <section className="panel clinical-next-care"><h3>Thu tiền cho {selected.patientName}</h3>
      <p>{selected.serviceName} · <strong>{Number(selected.amount).toLocaleString('vi-VN')} ₫</strong></p>
      <label>Phương thức thanh toán<select disabled={busy} value={method} onChange={(event) => {
        setMethod(event.target.value as Method); setConfirmed(false)
      }}>{Object.entries(methodLabels).map(([value, label]) => <option key={value} value={value}>{label}</option>)}</select></label>
      {method !== 'CASH' && <label>Mã giao dịch<input disabled={busy} required maxLength={150} value={transactionId}
        onChange={(event) => { setTransactionId(event.target.value); setConfirmed(false) }} /></label>}
      <label className="checkbox"><input disabled={busy} type="checkbox" checked={confirmed} onChange={(event) => setConfirmed(event.target.checked)} />
        Đã đối chiếu phiếu chỉ định và thực nhận đúng số tiền</label>
      <div className="action-row"><button type="button" disabled={busy || !confirmed || (method !== 'CASH' && !transactionId.trim())}
        onClick={() => void pay()}>{busy ? 'Đang ghi nhận…' : 'Ghi nhận đã thanh toán'}</button>
        <button type="button" className="secondary" disabled={busy} onClick={() => setSelectedId('')}>Đóng</button></div>
    </section>}
    {pending && <div className="panel" role="status"><p>Giao dịch trước chưa rõ kết quả. Hãy giữ nguyên thông tin khi thử lại để đối chiếu đúng khoản thu.</p>
      <div className="action-row"><button type="button" className="secondary" disabled={busy} onClick={() => void reconcile()}>
        Tải lại để đối chiếu</button>
      {reconciled && <button type="button" className="secondary" disabled={busy} onClick={() => {
        if (!window.confirm('Danh sách mới vẫn chưa ghi nhận tiền. Bạn đã đối chiếu giao dịch thực tế và muốn nhập lại thông tin thu tiền?')) return
        clearPendingOperation(scope); setReconciled(false); setConfirmed(false); setError('')
      }}>Đã đối chiếu, nhập lại giao dịch</button>}</div></div>}
    {notice && <div className="form-success" role="status">{notice}</div>}
    {error && <div className="form-error" role="alert">{error}</div>}
  </CollapsiblePanel>
}
