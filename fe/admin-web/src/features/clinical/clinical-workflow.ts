import type { ClinicalEncounterDetail, ClinicalEncounterSummary } from '@clinic/generated-api-types'

export type ClinicalStep = 'INTAKE' | 'EXAM' | 'ORDERS' | 'FINISH'
export const clinicalSteps: Array<{ id: ClinicalStep; label: string }> = [
  { id: 'INTAKE', label: 'Thông tin & sinh hiệu' }, { id: 'EXAM', label: 'Khám & chẩn đoán' },
  { id: 'ORDERS', label: 'Chỉ định & đơn thuốc' }, { id: 'FINISH', label: 'Kiểm tra hoàn tất' },
]

export function preferredEncounter(items: ClinicalEncounterSummary[]) {
  return items.find((item) => item.status === 'IN_PROGRESS')
    ?? items.find((item) => item.status === 'WAITING' && item.queue?.status === 'CALLED')
}

export function completionIssues(item: {
  diagnoses: Array<Pick<ClinicalEncounterDetail['diagnoses'][number], 'isPrimary'>>
  services: Array<Pick<ClinicalEncounterDetail['services'][number], 'type' | 'status'>>
}) {
  const issues: Array<{ step: ClinicalStep; message: string }> = []
  if (!item.diagnoses.some((diagnosis) => diagnosis.isPrimary))
    issues.push({ step: 'EXAM', message: 'Chưa có chẩn đoán chính.' })
  const unfinished = item.services.filter((service) => service.type !== 'CONSULTATION'
    && ['ORDERED', 'IN_PROGRESS'].includes(service.status))
  if (unfinished.length) issues.push({ step: 'ORDERS', message: `Còn ${unfinished.length} dịch vụ chưa có kết quả hoàn tất.` })
  return issues
}
