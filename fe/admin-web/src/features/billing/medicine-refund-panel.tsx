import { useQuery } from '@tanstack/react-query'
import { apiClient } from '../../shared/api/client'
import type { RefundRow } from './refund-outcome'
import { RefundPanel } from './refund-panel'

export function MedicineRefundPanel({ branchId, userId }: { branchId: string; userId: string }) {
  const query = useQuery({ queryKey: ['medicine-return-refunds', branchId], refetchInterval: 10_000,
    queryFn: async () => (await apiClient.billing.medicineRefunds(branchId)).data.map((row): RefundRow => ({
      // Một phiên cấp có thể được hoàn nhiều lần, nên khóa thử lại gắn với đúng khoản đang chờ.
      ...row, key: [row.publicId, row.returnedAtUtc, row.paymentNumber, row.refundableAmount].join('|'), refundNumber: null,
      subject: `Tổng thuốc đã trả: ${row.returnedItems} · Còn phải hoàn`,
      summary: `${row.encounterCode} · Tổng thuốc đã trả: ${row.returnedItems}`,
      detail: `Trả lúc ${new Date(row.returnedAtUtc).toLocaleString('vi-VN')}${row.invoiceNumber ? ` · Hóa đơn ${row.invoiceNumber}` : ''}` })) })
  return <RefundPanel title="Hoàn tiền thuốc trả lại" emptyText="Không có thuốc trả lại cần hoàn tiền."
    scopePrefix={`${userId}:medicine-refund`} codePrefix="MEDICINE_REFUND_" branchId={branchId} query={query}
    submitRefund={(id, body, key) => apiClient.billing.refundMedicineReturn(id, body, key)} />
}
