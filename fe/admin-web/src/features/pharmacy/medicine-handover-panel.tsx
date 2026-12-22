import { useState } from 'react'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { apiClient } from '../../shared/api/client'
import { useAuth } from '../auth/auth-context'

export function MedicineHandoverPanel({ branchId, prescriptionId, busy, run }: {
  branchId: string; prescriptionId: string; busy: string
  run: (label: string, operation: () => Promise<unknown>) => Promise<boolean>
}) {
  const { user } = useAuth()
  const client = useQueryClient()
  const payments = useQuery({ queryKey: ['medicine-handover', branchId, prescriptionId],
    queryFn: () => apiClient.registration.medicinePayments(branchId, prescriptionId), refetchInterval: 10_000 })
  const [checkedReceipt, setCheckedReceipt] = useState('')
  const [failure, setFailure] = useState('')
  const [allergyReason, setAllergyReason] = useState('')
  const handover = async (dispensationId: string, receiptNumber: string) => {
    setFailure('')
    const success = await run('Giao thuốc cho bệnh nhân', async () => {
      try { await apiClient.pharmacy.handover(dispensationId, { paymentReceiptChecked: true, receiptNumber, allergyOverrideReason: allergyReason.trim() || null }) }
      catch (cause) { setFailure(cause instanceof Error ? cause.message : 'Chưa ghi nhận được giao thuốc. Tải lại để đối chiếu.'); throw cause }
    })
    if (success) { setCheckedReceipt(''); setAllergyReason(''); await client.invalidateQueries({ queryKey: ['medicine-payments', branchId] }) }
    await payments.refetch()
  }
  return <section className="panel"><h2>Giao thuốc sau thanh toán</h2>
    <p>Chỉ giao khi đã ghi nhận đủ tiền và đã đối chiếu phiếu có dấu đỏ đã thanh toán tại lễ tân.</p>
    <button type="button" className="secondary" disabled={Boolean(busy)} onClick={() => { setCheckedReceipt(''); void payments.refetch() }}>Đối chiếu thanh toán mới nhất</button>
    {failure && <p className="form-error" role="alert">{failure}</p>}
    {payments.isPending ? <p>Đang kiểm tra khoản thu tại lễ tân…</p> : payments.isError ? <p className="form-error" role="alert">Chưa kiểm tra được thanh toán. Không giao thuốc; tải lại để đối chiếu.</p>
      : payments.data?.data.map((row) => {
        const receiptKey = `${row.dispensationPublicId}:${row.paymentNumber}`
        return <article className="clinical-record" key={row.publicId}>
          <strong>{row.dispensationCode ?? 'Chưa soạn thuốc'}</strong>
          {row.handedOverAtUtc ? <p className="form-success">Đã giao thuốc lúc {new Date(row.handedOverAtUtc).toLocaleString('vi-VN')}</p>
            : ['EXPIRED', 'CANCELLED'].includes(row.preparationStatus) ? <p className="appointment-warning">Đơn hết hạn hoặc đã hủy. Không giao thuốc; đối chiếu hoàn tiền tại lễ tân.</p>
            : row.preparationStatus !== 'COMPLETED' ? <p>Soạn và chốt phiếu nội bộ trước để lễ tân có số tiền chính xác.</p>
              : !row.paymentCleared ? <p className="appointment-warning" role="status">Chưa thanh toán đủ tại lễ tân. Chưa được giao thuốc.</p>
                : <><p className="form-success">Đã thanh toán · {row.paymentNumber} · {Number(row.amount).toLocaleString('vi-VN')} ₫</p>
                  <label className="checkbox"><input type="checkbox" checked={checkedReceipt === receiptKey} disabled={Boolean(busy) || payments.isFetching}
                    onChange={(event) => setCheckedReceipt(event.target.checked ? receiptKey : '')} />
                    Đã đối chiếu đúng bệnh nhân và phiếu {row.paymentNumber} có dấu đỏ đã thanh toán</label>
                  {user?.permissions.includes('PHARMACY_ALLERGY_OVERRIDE') && <label>Lý do xác nhận lại dị ứng (nếu có cảnh báo)
                    <input minLength={10} maxLength={500} value={allergyReason} disabled={Boolean(busy)} onChange={(event) => setAllergyReason(event.target.value)} /></label>}
                  <button type="button" disabled={Boolean(busy) || payments.isFetching || checkedReceipt !== receiptKey || !row.dispensationPublicId || !row.paymentNumber}
                    onClick={() => void handover(row.dispensationPublicId!, row.paymentNumber!)}>Xác nhận giao thuốc</button></>}
        </article>
      })}
  </section>
}
