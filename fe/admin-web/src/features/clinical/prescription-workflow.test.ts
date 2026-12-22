import type { PharmacyMedicine, PharmacyPrescriptionSummary, PrescriptionDetail } from '@clinic/generated-api-types'
import { describe, expect, it } from 'vitest'
import { matchesMedicine, prescriptionCompletionIssues, prescriptionMatchesContext, prescriptionsForEncounter } from './prescription-workflow'

const summary = (publicId: string, encounterPublicId: string, status: PharmacyPrescriptionSummary['status']) =>
  ({ publicId, encounterPublicId, status }) as PharmacyPrescriptionSummary

describe('prescribing in the clinical encounter', () => {
  it('only opens prescriptions for the current encounter and puts its draft first', () => {
    const source = [summary('other', 'encounter-b', 'DRAFT'), summary('issued', 'encounter-a', 'ISSUED'),
      summary('draft', 'encounter-a', 'DRAFT')]
    expect(prescriptionsForEncounter(source, 'encounter-a').map((item) => item.publicId)).toEqual(['draft', 'issued'])
    expect(source.map((item) => item.publicId)).toEqual(['other', 'issued', 'draft'])
    expect(prescriptionsForEncounter(source, 'new-patient')).toEqual([])
  })
  it('rejects detail responses from another branch or encounter', () => {
    const detail = { branch: { publicId: 'branch-a' }, encounterPublicId: 'encounter-a' } as PrescriptionDetail
    expect(prescriptionMatchesContext(detail, 'branch-a', 'encounter-a')).toBe(true)
    expect(prescriptionMatchesContext(detail, 'branch-b', 'encounter-a')).toBe(false)
    expect(prescriptionMatchesContext(detail, 'branch-a', 'encounter-b')).toBe(false)
  })
  it('finds active medicines by name, brand, ingredient or code without accents', () => {
    const medicine = { genericName: 'Thuốc kiểm thử', brandName: 'Nhãn thử', activeIngredient: 'Hoạt chất QA',
      code: 'QA-001', strength: '10 mg', isActive: true } as PharmacyMedicine
    for (const term of ['thuoc kiem', 'nhan thu', 'hoat chat', 'qa-001', '10 mg']) expect(matchesMedicine(medicine, term)).toBe(true)
    expect(matchesMedicine(medicine, 'khong ton tai')).toBe(false)
    expect(matchesMedicine({ ...medicine, isActive: false }, '')).toBe(false)
  })
  it('blocks completion while prescriptions cannot be verified, including uncertain writes', () => {
    const base = { dirty: false, draftCount: 0, checking: false, unavailable: false }
    expect(prescriptionCompletionIssues(base)).toEqual([])
    expect(prescriptionCompletionIssues({ ...base, checking: true })[0].message).toContain('Đang kiểm tra')
    expect(prescriptionCompletionIssues({ ...base, unavailable: true })[0].message).toContain('Tải lại')
  })
  it('points unfinished medication input and every remaining draft back to prescribing', () => {
    const issues = prescriptionCompletionIssues({ dirty: true, draftCount: 2, checking: false, unavailable: false })
    expect(issues).toHaveLength(2)
    expect(issues[1].message).toContain('2 đơn thuốc nháp')
    expect(issues.every((item) => item.step === 'ORDERS' && item.focusId === 'clinical-prescriptions')).toBe(true)
  })
})
