import { useQuery } from '@tanstack/react-query'
import { apiClient } from '../../shared/api/client'
import { money, type RefundRow } from './refund-outcome'
import { RefundPanel } from './refund-panel'

export function ServiceRefundPanel({ branchId, userId }: { branchId: string; userId: string }) {
  const query = useQuery({ queryKey: ['service-refunds', branchId], refetchInterval: 10_000,
    queryFn: async () => (await apiClient.billing.serviceRefunds(branchId)).data.map((row): RefundRow => ({
      ...row, key: row.publicId, subject: row.serviceName, detail: `Lý do hủy: ${row.cancellationReason}`,
      summary: `${row.encounterCode} · ${row.serviceName} · ${money(row.paidAmount)}` })) })
  return <RefundPanel title="Hoàn tiền chỉ định đã hủy" emptyText="Không có chỉ định đã hủy cần hoàn tiền."
    scopePrefix={`${userId}:service-refund`} codePrefix="SERVICE_REFUND_" branchId={branchId} query={query}
    submitRefund={(id, body, key) => apiClient.billing.refundService(id, body, key)} />
}
