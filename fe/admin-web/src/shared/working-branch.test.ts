import { afterEach, describe, expect, it, vi } from 'vitest'
import { readWorkingBranch, resolveWorkingBranch, saveWorkingBranch } from './working-branch'

afterEach(() => vi.unstubAllGlobals())

describe('working branch', () => {
  const branches = [{ publicId: 'one' }, { publicId: 'main' }]
  it('keeps the preferred branch only within the current allowed list', () => {
    expect(resolveWorkingBranch(branches, 'main')).toBe('main')
    expect(resolveWorkingBranch(branches, 'forbidden')).toBe('one')
    expect(resolveWorkingBranch([{ publicId: 'one' }], 'main', 'main')).toBe('one')
  })
  it('waits for references and uses a permitted default when there is no preference', () => {
    expect(resolveWorkingBranch(undefined, 'main')).toBe('')
    expect(resolveWorkingBranch([], 'main')).toBe('')
    expect(resolveWorkingBranch(branches, '', 'main')).toBe('main')
  })
  it('restores the working branch independently for each account', () => {
    const values = new Map<string, string>()
    vi.stubGlobal('sessionStorage', {
      getItem: (key: string) => values.get(key) ?? null,
      setItem: (key: string, value: string) => values.set(key, value),
    })
    saveWorkingBranch('admin', 'main')
    saveWorkingBranch('receptionist', 'one')
    expect(readWorkingBranch('admin')).toBe('main')
    expect(readWorkingBranch('receptionist')).toBe('one')
    expect(readWorkingBranch('new-user')).toBe('')
  })
  it('allows screens to keep working when browser storage is blocked', () => {
    vi.stubGlobal('sessionStorage', {
      getItem: () => { throw new Error('Storage blocked') },
      setItem: () => { throw new Error('Storage blocked') },
    })
    expect(readWorkingBranch('admin')).toBe('')
    expect(() => saveWorkingBranch('admin', 'main')).not.toThrow()
    expect(resolveWorkingBranch(branches, readWorkingBranch('admin'), 'main')).toBe('main')
  })
})
