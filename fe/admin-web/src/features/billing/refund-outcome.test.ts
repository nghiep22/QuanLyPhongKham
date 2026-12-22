import { describe, expect, it } from 'vitest'
import { refundOutcome, type RefundRow } from './refund-outcome'

const row = (change: Partial<RefundRow> = {}): RefundRow => ({ key: 'a|10000', publicId: 'a', patientName: 'Nguyễn An', patientCode: 'BN1',
  subject: 'Thuốc', summary: '', detail: '', paymentNumber: 'TT1', paymentMethod: 'CASH', refundableAmount: '10000.00', refundNumber: null, ...change })

describe('refund outcome after an unclear or concurrent refund', () => {
  it('stays silent while the chosen refund is still waiting', () => {
    expect(refundOutcome(row(), [row()])).toBeNull()
  })
  it('names the receipt when the list still shows the finished refund', () => {
    expect(refundOutcome(row(), [row({ refundableAmount: '0.00', refundNumber: 'HT-1' })])).toContain('theo phiếu HT-1')
  })
  it('warns against paying again when the refund has left the list', () => {
    expect(refundOutcome(row(), [])).toContain('Không hoàn thêm lần nữa')
    expect(refundOutcome(row(), [row({ key: 'b|1', publicId: 'b' })])).toContain('Không hoàn thêm lần nữa')
  })
  it('asks for a new check when the same handover now has another amount to refund', () => {
    const message = refundOutcome(row(), [row({ key: 'a|4000', refundableAmount: '4000.00' })])
    expect(message).toContain('4.000 ₫')
    expect(message).toContain('Chọn lại')
  })
})
