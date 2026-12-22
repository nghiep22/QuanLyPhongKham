import type { PharmacyMedicine, PharmacyPrescriptionSummary, PrescriptionDetail } from '@clinic/generated-api-types'
import { normalizeServiceSearch } from '../reception/service-search'

export type PrescriptionProgress = { dirty: boolean; draftCount: number; checking: boolean; unavailable: boolean }

export function prescriptionsForEncounter(items: PharmacyPrescriptionSummary[], encounterId: string) {
  return items.filter((item) => item.encounterPublicId === encounterId)
    .sort((a, b) => Number(b.status === 'DRAFT') - Number(a.status === 'DRAFT'))
}

export function prescriptionMatchesContext(item: PrescriptionDetail, branchId: string, encounterId: string) {
  return item.branch.publicId === branchId && item.encounterPublicId === encounterId
}

export function matchesMedicine(item: PharmacyMedicine, term: string) {
  const text = normalizeServiceSearch([item.genericName, item.brandName, item.activeIngredient, item.code, item.strength].join(' '))
  return item.isActive && normalizeServiceSearch(term).split(/\s+/).every((word) => text.includes(word))
}

export function prescriptionCompletionIssues(progress: PrescriptionProgress) {
  const issues: Array<{ step: 'ORDERS'; message: string; focusId: string }> = []
  const add = (message: string) => issues.push({ step: 'ORDERS', message, focusId: 'clinical-prescriptions' })
  if (progress.checking) add('Đang kiểm tra đơn thuốc của lượt khám.')
  else if (progress.unavailable) add('Chưa đối chiếu được đơn thuốc. Tải lại mục Đơn thuốc trước khi hoàn tất.')
  if (progress.dirty) add('Thuốc đang nhập chưa được thêm vào đơn.')
  if (progress.draftCount) add(`Còn ${progress.draftCount} đơn thuốc nháp. Phát hành hoặc hủy đơn trước khi hoàn tất.`)
  return issues
}
