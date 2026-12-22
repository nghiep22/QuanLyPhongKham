import type { ServiceRefundRequest } from '@clinic/generated-api-types'

/** `key` identifies one refundable state: it must change once that refund has been recorded. */
export type RefundRow = {
  key: string; publicId: string; patientName: string; patientCode: string; subject: string; summary: string; detail: string
  paymentNumber: string; paymentMethod: ServiceRefundRequest['method']; refundableAmount: string; refundNumber: string | null
}
export const money = (value: string | number) => `${Number(value).toLocaleString('vi-VN')} ₫`
export const isWaiting = (row: RefundRow) => Number(row.refundableAmount) > 0

/** Tells the cashier what became of the refund being entered, or null while it is still waiting as it was chosen. */
export function refundOutcome(chosen: RefundRow, rows: readonly RefundRow[]): string | null {
  const row = rows.find((item) => item.key === chosen.key)
  if (row && isWaiting(row)) return null
  if (row?.refundNumber) return `Đã đối chiếu: đã hoàn ${money(chosen.refundableAmount)} cho ${chosen.patientName} theo phiếu ${row.refundNumber}.`
  const changed = rows.find((item) => item.publicId === chosen.publicId && isWaiting(item))
  if (changed) return `Khoản chờ hoàn của ${chosen.patientName} đã thay đổi, hiện là ${money(changed.refundableAmount)}. Chọn lại để đối chiếu trước khi hoàn.`
  return `Đã đối chiếu: khoản ${money(chosen.refundableAmount)} của ${chosen.patientName} không còn chờ hoàn. Không hoàn thêm lần nữa.`
}
