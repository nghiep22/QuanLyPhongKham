import { describe, expect, it } from 'vitest'
import { patientIdentityIssue, receptionIdentityConflict } from './registration-validation'

describe('reception identity checks', () => {
  it('detects the first-four versus last-four mix-up before collecting money', () => {
    expect(receptionIdentityConflict('0332', '7313')).toContain('không khớp')
    expect(receptionIdentityConflict('0332', '7313')).toContain('0332')
    expect(receptionIdentityConflict('0332', '7313')).toContain('7313')
    expect(receptionIdentityConflict('7313', '7313')).toBeNull()
  })
  it('does not invent a mismatch when a document is absent or an older response omits it', () => {
    expect(receptionIdentityConflict(null, '7313')).toBeNull()
    expect(receptionIdentityConflict('0332', null)).toBeNull()
    expect(receptionIdentityConflict('0332', undefined)).toBeNull()
  })
  it('accepts a child without an identity document when no last four digits were recorded', () => {
    expect(patientIdentityIssue('2020-03-15', '', null, '2026-11-27')).toBeNull()
  })
  it('requires a matching document when the desk already recorded its last four digits', () => {
    expect(patientIdentityIssue('2000-01-01', '', '1234', '2026-11-27')).not.toBeNull()
    expect(patientIdentityIssue('2000-01-01', '123456789', '1234', '2026-11-27')).not.toBeNull()
    expect(patientIdentityIssue('2000-01-01', '123451234', '1234', '2026-11-27')).toBeNull()
  })
  it.each(['', '2026-11-28', '2026-02-30', 'invalid'])('rejects an invalid or future birth date: %s', (birthDate) => {
    expect(patientIdentityIssue(birthDate, '', null, '2026-11-27')).not.toBeNull()
  })
})
