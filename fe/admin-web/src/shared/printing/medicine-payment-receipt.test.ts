import { describe, expect, it } from 'vitest'
import type { MedicinePaymentOrder, ReceptionBranch } from '@clinic/generated-api-types'
import { medicinePaymentReceiptPrintDocument } from './documents'

const branch = { name: 'Chi nhánh QA', timezoneName: 'SE Asia Standard Time' } as ReceptionBranch
const order = { patientName: 'Bệnh nhân QA', patientCode: 'BN-QA', prescriptionCode: 'DT-QA',
  dispensationCode: 'CP-QA', amount: '2002', paymentCleared: true, paymentNumber: 'TT-QA', paidAtUtc: '2026-12-01T03:00:00Z',
  items: [{ medicineName: 'Thuốc QA', batchNumber: 'QA-LOT', quantity: '1.001', unitPrice: '2000' }],
} as MedicinePaymentOrder
describe('medicine receipt used for the physical paid stamp', () => {
  it('does not print a paid receipt for an unpaid or unmatched order', () => {
    expect(() => medicinePaymentReceiptPrintDocument(branch, { ...order, paymentCleared: false })).toThrow()
    expect(() => medicinePaymentReceiptPrintDocument(branch, { ...order, paymentNumber: null })).toThrow()
  })
  it('identifies the patient, prepared batch and actual receipt, leaving the stamp to reception', () => {
    const document = medicinePaymentReceiptPrintDocument(branch, order, 'Lễ tân QA')
    expect(document.documentCode).toBe('TT-QA')
    expect(document.sections?.[0].table?.rows[0].name).toContain('QA-LOT')
    expect(document.notes?.join(' ')).toContain('dấu đỏ')
    expect(document.signatures?.[0].hint).toContain('đóng dấu đỏ')
  })
})
