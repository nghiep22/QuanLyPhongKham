import { ApiClientError } from '@clinic/generated-api-client'
import type { ReceptionWorkspace, ServicePrepaymentRequest } from '@clinic/generated-api-types'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useRef, useState } from 'react'
import { apiClient } from '../../shared/api/client'
import { openPrintDocument, servicePrepaymentReceiptPrintDocument } from '../../shared/printing'
import { CollapsiblePanel } from '../../shared/ui/collapsible-panel'

type Method = ServicePrepaymentRequest['method']
const methodLabels: Record<Method, string> = {
  CASH: 'Tiền mặt', CARD: 'Thẻ', BANK_TRANSFER: 'Chuyển khoản', EWALLET: 'Ví điện tử', OTHER: 'Khác',
}

export function ServicePrepaymentDesk({ branch, printedBy }: {
  branch: ReceptionWorkspace['branch']; printedBy: string | null
}) {
  const client = useQueryClient()
  const queryKey = ['reception-service-prepayments', branch.publicId]
  const orders = useQuery({ queryKey, queryFn: () => apiClient.registration.servicePrepayments(branch.publicId),
    refetchInterval: 10_000 })
  const [selectedId, setSelectedId] = useState('')
  const [method, setMethod] = useState<Method>('CASH')
  const [transactionId, setTransactionId] = useState('')
  const [confirmed, setConfirmed] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [notice, setNotice] = useState('')
  const retry = useRef<{ id: string; payload: string; key: string } | null>(null)
  const rows = orders.data?.data ?? []
  const unpaid = rows.filter((row) => !row.paymentNumber)
  const selected = rows.find((row) => row.publicId === selectedId && !row.paymentNumber)
  const pay = async () => {
    if (!selected || !confirmed || busy || (method !== 'CASH' && !transactionId.trim())) return
    const body: ServicePrepaymentRequest = { method,
      ...(method === 'CASH' ? {} : { externalTransactionId: transactionId.trim() }) }
    const payload = JSON.stringify(body)
    if (!retry.current || retry.current.id !== selected.publicId || retry.current.payload !== payload)
      retry.current = { id: selected.publicId, payload, key: crypto.randomUUID() }
    setBusy(true); setError(''); setNotice('')
    try {
      await apiClient.registration.payService(selected.publicId, body, retry.current.key)
      retry.current = null
      setNotice(`Đã ghi nhận ${Number(selected.amount).toLocaleString('vi-VN')} ₫ cho ${selected.serviceName}. In phiếu thu rồi đóng dấu lên phiếu chỉ định.`)
      setSelectedId(''); setConfirmed(false); setTransactionId('')
      await client.invalidateQueries({ queryKey })
    } catch (cause) {
      setError(cause instanceof ApiClientError ? cause.message : 'Không ghi nhận được tiền. Hãy thử lại cùng giao dịch.')
    } finally { setBusy(false) }
  }

  return <CollapsiblePanel title="Phiếu chỉ định chờ thu tiền" detail={`${unpaid.length} chưa thu · ${rows.length - unpaid.length} đã thu`}
    defaultOpen>
    {orders.isLoading ? <p>Đang tải phiếu chỉ định…</p> : orders.error
      ? <div className="form-error" role="alert">Không tải được phiếu chỉ định.
          <button type="button" className="secondary" onClick={() => void orders.refetch()}>Thử lại</button></div>
        : rows.length ? <div className="clinical-list-grid">{rows.map((row) => <article className="clinical-record" key={row.publicId}>
          <strong>{row.displayNumber ?? row.encounterCode} · {row.patientName}</strong>
          <p>{row.patientCode} · {row.serviceName} · {Number(row.amount).toLocaleString('vi-VN')} ₫</p>
          <small>Bác sĩ chỉ định: {row.doctorName}</small>
          {row.paymentNumber ? <div className="action-row"><span className="status status-confirmed">
            Đã thanh toán · {row.paymentNumber}</span><button type="button" className="secondary"
            onClick={() => openPrintDocument(servicePrepaymentReceiptPrintDocument(branch, row, printedBy))}>
              In phiếu thu</button></div>
            : <button type="button" className="secondary" disabled={busy} onClick={() => {
              setSelectedId(row.publicId); setConfirmed(false); setError(''); setNotice('')
            }}>Đối chiếu & thu tiền</button>}
        </article>)}</div> : <p>Chưa có phiếu chỉ định cần thu.</p>}
    {selected && <section className="panel clinical-next-care"><h3>Thu tiền cho {selected.patientName}</h3>
      <p>{selected.serviceName} · <strong>{Number(selected.amount).toLocaleString('vi-VN')} ₫</strong></p>
      <label>Phương thức thanh toán<select value={method} onChange={(event) => {
        setMethod(event.target.value as Method); setConfirmed(false)
      }}>{Object.entries(methodLabels).map(([value, label]) => <option key={value} value={value}>{label}</option>)}</select></label>
      {method !== 'CASH' && <label>Mã giao dịch<input required maxLength={150} value={transactionId}
        onChange={(event) => { setTransactionId(event.target.value); setConfirmed(false) }} /></label>}
      <label className="checkbox"><input type="checkbox" checked={confirmed} onChange={(event) => setConfirmed(event.target.checked)} />
        Đã đối chiếu phiếu chỉ định và thực nhận đúng số tiền</label>
      <div className="action-row"><button type="button" disabled={busy || !confirmed || (method !== 'CASH' && !transactionId.trim())}
        onClick={() => void pay()}>{busy ? 'Đang ghi nhận…' : 'Ghi nhận đã thanh toán'}</button>
        <button type="button" className="secondary" disabled={busy} onClick={() => setSelectedId('')}>Đóng</button></div>
    </section>}
    {notice && <div className="form-success" role="status">{notice}</div>}
    {error && <div className="form-error" role="alert">{error}</div>}
  </CollapsiblePanel>
}
