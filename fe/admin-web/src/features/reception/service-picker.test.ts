import { describe, expect, it } from 'vitest'
import { matchesService } from './service-search'

describe('reception service lookup', () => {
  const service = { name: 'Chụp X-quang đầu gối', code: 'C247-XQ-GOI', categoryName: 'X-quang' }
  it('finds Vietnamese names without accents and with words in another order', () => {
    expect(matchesService(service, 'goi dau')).toBe(true)
    expect(matchesService(service, ' ĐẦU GỐI ')).toBe(true)
  })
  it('matches codes and groups and rejects an unrelated service', () => {
    expect(matchesService(service, 'C247-XQ')).toBe(true)
    expect(matchesService(service, 'x-quang')).toBe(true)
    expect(matchesService(service, 'sieu am')).toBe(false)
  })
  it('does not combine fragments of the name and category into a different service name', () => {
    expect(matchesService({ name: 'Khám Da liễu', code: 'C247-KHAM-DA', categoryName: 'Khám chuyên khoa' }, 'kham da khoa')).toBe(false)
  })
})
