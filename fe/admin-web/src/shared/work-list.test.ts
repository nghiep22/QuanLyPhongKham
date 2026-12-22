import { describe, expect, it } from 'vitest'
import { hidesOpenWork } from './work-list'

const open = (status: string) => status === 'WAITING'

describe('hidesOpenWork', () => {
  it('reports open work beyond the limit only when the last returned row is still open', () => {
    expect(hidesOpenWork(true, ['WAITING', 'WAITING'], open)).toBe(true)
    expect(hidesOpenWork(true, ['WAITING', 'SIGNED'], open)).toBe(false)
  })
  it('stays quiet when every row was returned', () => {
    expect(hidesOpenWork(false, ['WAITING'], open)).toBe(false)
    expect(hidesOpenWork(true, [], open)).toBe(false)
  })
})
