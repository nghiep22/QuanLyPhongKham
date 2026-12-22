import { useState, type FormEvent } from 'react'
import { apiClient } from '../../shared/api/client'
import { clearPendingOperation, executeIdempotent, hasPendingOperation } from '../../shared/api/idempotent-operation'

export function MedicineReturnForm({ itemId, medicineName, unit, userId, held, quarantineId, busy, run, reload }: {
  itemId: string; medicineName: string; unit: string; userId: string; held: number; quarantineId: string | undefined; busy: boolean
  run: (label: string, operation: () => Promise<unknown>) => Promise<boolean>
  reload: () => Promise<unknown>
}) {
  const [open, setOpen] = useState(false)
  const [quantity, setQuantity] = useState('')
  const [reason, setReason] = useState('')
  const scope = `${userId}:medicine-return:${itemId}`
  const pending = hasPendingOperation(scope)
  if (!quarantineId) return <p>Chi nhánh chưa có khu cách ly đang hoạt động nên chưa nhận trả được thuốc đã giao.</p>
  const submit = async (event: FormEvent) => {
    event.preventDefault()
    const body = { quantity: Number(quantity), returnLocationPublicId: quarantineId, reason: reason.trim() }
    if (busy || !(body.quantity > 0) || body.reason.length < 10) return
    if (await run('Nhận trả thuốc vào cách ly', () => executeIdempotent(scope, body,
      (key) => apiClient.pharmacy.returnMedicine(itemId, body, key), undefined,
      (cause) => cause.code.startsWith('MEDICINE_RETURN_')))) { setOpen(false); setQuantity(''); setReason('') }
  }
  if (!open && !pending) return <div className="action-row"><button type="button" className="secondary" disabled={busy}
    aria-label={`Nhận trả thuốc ${medicineName}`} onClick={() => setOpen(true)}>Nhận trả thuốc</button></div>
  return <form aria-label={`Nhận trả ${medicineName}`} onSubmit={(event) => void submit(event)}>
    <p>Nhận trả <strong>{medicineName}</strong></p><div className="clinical-form-grid">
    <label>Số lượng trả{unit && ` (${unit})`}<input required type="number" min="0.001" step="0.001" max={pending ? undefined : held} value={quantity}
      onChange={(event) => setQuantity(event.target.value)} />
      <small>Bệnh nhân còn giữ {held.toLocaleString('vi-VN')} {unit}. Thuốc trả vào khu cách ly, không bán lại.</small></label>
    <label>Lý do trả<input required minLength={10} maxLength={500} value={reason} onChange={(event) => setReason(event.target.value)} /></label></div>
    {pending && <p role="status">Lần nhận trả trước chưa rõ kết quả. Gửi lại đúng số lượng và lý do cũ, hoặc tải lại để đối chiếu số đã trả.</p>}
    <div className="action-row"><button type="submit" disabled={busy || reason.trim().length < 10}>Ghi nhận trả thuốc</button>
      {pending && <button type="button" className="secondary" disabled={busy}
        onClick={() => void run('Tải lại số đã trả', async () => { await reload(); clearPendingOperation(scope) })}>Tải lại để đối chiếu</button>}
      {!pending && <button type="button" className="secondary" disabled={busy} onClick={() => setOpen(false)}>Đóng</button>}</div>
  </form>
}
