import { describe, expect, it } from 'vitest'
import { branchBusinessDate, dispensingLimit, dispensingLots } from './dispensing-rules'

const now = Date.parse('2026-11-29T17:00:00Z')
const lot = (publicId: string, expiryDate: string, extra = {}) => ({ publicId, expiryDate, batchNumber: publicId,
  locationPublicId: 'counter', medicinePublicId: 'medicine', status: 'AVAILABLE', availableQuantity: '2.000', ...extra })

describe('safe dispensing selection', () => {
  it('uses the branch day across midnight and accepts Windows time zone names', () => {
    expect(branchBusinessDate('SE Asia Standard Time', now - 1)).toBe('2026-11-29')
    expect(branchBusinessDate('SE Asia Standard Time', now)).toBe('2026-11-30')
    expect(branchBusinessDate('UTC', now)).toBe('2026-11-29')
  })
  it('excludes expired/today lots, empty stock, unavailable batches, other medicines and other locations', () => {
    const lots = [lot('expired', '2026-11-29'), lot('today', '2026-11-30'), lot('late', '2027-03-01'),
      lot('first', '2026-12-01'), lot('empty', '2026-12-01', { availableQuantity: '0.000' }),
      lot('held', '2026-12-01', { status: 'QUARANTINED' }), lot('other-drug', '2026-12-01', { medicinePublicId: 'other' }),
      lot('other-counter', '2026-12-01', { locationPublicId: 'warehouse' }), lot('invalid', '2026-12-01', { availableQuantity: 'invalid' })]
    expect(dispensingLots(lots, 'medicine', 'counter', 'SE Asia Standard Time', now).map((entry) => entry.publicId)).toEqual(['first', 'late'])
    expect(lots[0].publicId).toBe('expired')
  })
  it('permits all lots tied for earliest expiry and gives a stable order', () => {
    const result = dispensingLots([lot('b', '2026-12-01'), lot('late', '2027-01-01'), lot('a', '2026-12-01')],
      'medicine', 'counter', 'Asia/Ho_Chi_Minh', now)
    expect(result.filter((entry) => entry.expiryDate === result[0].expiryDate).map((entry) => entry.publicId)).toEqual(['a', 'b'])
  })
  it('drops a selected lot exactly when its expiry day starts at the branch', () => {
    const lots = [lot('expires', '2026-11-30')]
    expect(dispensingLots(lots, 'medicine', 'counter', 'SE Asia Standard Time', now - 1)).toHaveLength(1)
    expect(dispensingLots(lots, 'medicine', 'counter', 'SE Asia Standard Time', now)).toHaveLength(0)
  })
  it('subtracts three-decimal quantities without rejecting a valid decimal remainder', () => {
    expect(dispensingLimit('0.300', '0.100', '2.000')).toBe(0.2)
    expect(dispensingLimit('5.000', '0.000', '2.000')).toBe(2)
    expect(dispensingLimit('5.000', '4.000', '2.000')).toBe(1)
  })
  it.each([['invalid', '0', '2'], ['1', '-1', '2'], ['1', '0', 'NaN'], ['1', '2', '2']])('does not permit dispensing against invalid or exhausted quantities: %j', (prescribed, dispensed, available) => {
    expect(dispensingLimit(prescribed, dispensed, available)).toBe(0)
  })
})
