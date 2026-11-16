import type { ClinicalEncounterSummary } from '@clinic/generated-api-types'
import { describe, expect, it } from 'vitest'
import { completionIssues, preferredEncounter } from './clinical-workflow'

const encounter = (status: ClinicalEncounterSummary['status'], queueStatus: string, publicId: string) =>
  ({ status, queue: { status: queueStatus }, publicId }) as ClinicalEncounterSummary

describe('clinical workflow', () => {
  it('resumes the active patient before opening another called patient', () => {
    expect(preferredEncounter([encounter('WAITING', 'CALLED', 'called'), encounter('IN_PROGRESS', 'SERVING', 'active')])?.publicId)
      .toBe('active')
  })
  it('opens a called patient, and leaves an uncalled queue unselected', () => {
    expect(preferredEncounter([encounter('WAITING', 'WAITING', 'waiting')])).toBeUndefined()
    expect(preferredEncounter([encounter('WAITING', 'CALLED', 'called')])?.publicId).toBe('called')
  })
  it('requires a primary diagnosis even when secondary diagnoses are present', () => {
    expect(completionIssues({ diagnoses: [{ isPrimary: false }], services: [] }))
      .toEqual([{ step: 'EXAM', message: 'Chưa có chẩn đoán chính.' }])
  })
  it('ignores consultation and cancelled services but flags pending results', () => {
    const issues = completionIssues({ diagnoses: [{ isPrimary: true }], services: [
      { type: 'CONSULTATION', status: 'ORDERED' }, { type: 'LAB', status: 'CANCELLED' },
      { type: 'LAB', status: 'COMPLETED' }, { type: 'LAB', status: 'IN_PROGRESS' },
    ] })
    expect(issues).toHaveLength(1)
    expect(issues[0].step).toBe('ORDERS')
  })
})
