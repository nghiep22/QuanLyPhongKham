import { afterEach, describe, expect, it, vi } from 'vitest'
import { ApiClientError } from '@clinic/generated-api-client'
import { clearPendingOperation, executeIdempotent, hasPendingOperation, OperationInProgressError, PendingOperationError, verifyPendingOperation,
  pendingOperationsSnapshot, restorePendingOperationContext, subscribePendingOperations, type PendingOperationContext } from './idempotent-operation'

function fakeSessionStorage(): Storage {
  const entries = new Map<string, string>()
  return {
    get length() { return entries.size },
    clear: () => entries.clear(),
    getItem: (key) => entries.get(key) ?? null,
    key: (index) => [...entries.keys()][index] ?? null,
    removeItem: (key) => { entries.delete(key) },
    setItem: (key, value) => { entries.set(key, value) },
  }
}

afterEach(() => vi.unstubAllGlobals())

describe('idempotent financial and stock submissions', () => {
  const context: PendingOperationContext = { userId: 'user', branchId: 'main', entityId: 'invoice-one', kind: 'billing-payment' }
  const snapshot = (user = 'user', area: 'billing' | 'pharmacy' = 'billing') => JSON.parse(pendingOperationsSnapshot(user, area))
  const issueScope = 'user:billing:issue:invoice-one'
  const issueContext: PendingOperationContext = { ...context, kind: 'billing-issue' }
  const issueBlocked = () => new ApiClientError(409, 'BILLING_OPEN_DISPENSATION', 'Còn phiên cấp thuốc đang mở.')
  const isIssueBlocked = (error: ApiClientError) => error.code === 'BILLING_OPEN_DISPENSATION'

  it('restores a pending invoice issuance and reuses the same key after reload', async () => {
    vi.stubGlobal('sessionStorage', fakeSessionStorage())
    let originalKey = ''
    await expect(executeIdempotent(issueScope, {}, async (key) => {
      originalKey = key
      throw new TypeError('response lost')
    }, issueContext)).rejects.toThrow('response lost')
    vi.resetModules()
    const reloaded = await import('./idempotent-operation')
    expect(JSON.parse(reloaded.pendingOperationsSnapshot('user', 'billing'))).toEqual({
      operations: [{ scope: issueScope, context: issueContext }], legacyCount: 0,
    })
    await reloaded.executeIdempotent(issueScope, {}, async (key) => expect(key).toBe(originalKey), issueContext)
    expect(reloaded.hasPendingOperation(issueScope)).toBe(false)
  })

  it('releases an initial invoice issuance after a definite workflow blocker', async () => {
    vi.stubGlobal('sessionStorage', fakeSessionStorage())
    const blocked = issueBlocked()
    await expect(executeIdempotent(issueScope, {}, async () => { throw blocked }, issueContext, isIssueBlocked))
      .rejects.toBe(blocked)
    expect(hasPendingOperation(issueScope)).toBe(false)
  })

  it('keeps an earlier uncertain invoice issuance even if a retry hits a workflow blocker', async () => {
    vi.stubGlobal('sessionStorage', fakeSessionStorage())
    let originalKey = ''
    await expect(executeIdempotent(issueScope, {}, async (key) => {
      originalKey = key
      throw new TypeError('response lost')
    }, issueContext)).rejects.toThrow('response lost')
    const blocked = issueBlocked()
    await expect(executeIdempotent(issueScope, {}, async (key) => {
      expect(key).toBe(originalKey)
      throw blocked
    }, issueContext, isIssueBlocked)).rejects.toBe(blocked)
    expect(snapshot().operations).toEqual([{ scope: issueScope, context: issueContext }])
  })

  it('restores a warning after module reload without storing payment details', async () => {
    const storage = fakeSessionStorage()
    vi.stubGlobal('sessionStorage', storage)
    const scope = 'user:billing:pay:invoice-one'
    await expect(executeIdempotent(scope, { amount: 123456, externalTransactionId: 'private-bank-reference' }, async () => {
      throw new TypeError('response lost')
    }, context)).rejects.toThrow('response lost')
    const raw = storage.getItem(storage.key(0)!)!
    expect(raw).not.toContain('amount')
    expect(raw).not.toContain('private-bank-reference')
    vi.resetModules()
    const reloaded = await import('./idempotent-operation')
    expect(JSON.parse(reloaded.pendingOperationsSnapshot('user', 'billing'))).toEqual({
      operations: [{ scope, context }], legacyCount: 0,
    })
    expect(JSON.parse(reloaded.pendingOperationsSnapshot('different-user', 'billing')).operations).toEqual([])
    expect(JSON.parse(reloaded.pendingOperationsSnapshot('user', 'pharmacy')).operations).toEqual([])
  })

  it.each([
    ['pharmacy-receipt', 'user:pharmacy:receive:main', 'main'],
    ['pharmacy-dispense', 'user:pharmacy:dispense:session-one', 'prescription-one'],
  ] as const)('keeps the branch and original recovery target for %s', async (kind, scope, entityId) => {
    vi.stubGlobal('sessionStorage', fakeSessionStorage())
    const target: PendingOperationContext = { userId: 'user', branchId: 'main', entityId, kind }
    await expect(executeIdempotent(scope, { quantity: 1 }, async () => { throw new TypeError('lost') }, target)).rejects.toThrow()
    expect(snapshot('user', 'pharmacy')).toEqual({ operations: [{ scope, context: target }], legacyCount: 0 })
    expect(snapshot().operations).toEqual([])
  })

  it('keeps every unresolved transaction when a different transaction succeeds', async () => {
    vi.stubGlobal('sessionStorage', fakeSessionStorage())
    const fail = async () => { throw new TypeError('response lost') }
    await expect(executeIdempotent('user:billing:pay:invoice-one', { amount: 1 }, fail, context)).rejects.toThrow()
    const other = { ...context, branchId: 'other', entityId: 'invoice-two' }
    await expect(executeIdempotent('user:billing:pay:invoice-two', { amount: 2 }, fail, other)).rejects.toThrow()
    await executeIdempotent('user:billing:pay:invoice-three', { amount: 3 }, async () => {}, { ...context, entityId: 'invoice-three' })
    expect(snapshot().operations).toHaveLength(2)
    clearPendingOperation('user:billing:pay:invoice-one')
    expect(snapshot()).toEqual({ operations: [{ scope: 'user:billing:pay:invoice-two', context: other }], legacyCount: 0 })
  })

  it('warns about legacy keys and attaches their verified context without replacing the retry key', async () => {
    const storage = fakeSessionStorage()
    vi.stubGlobal('sessionStorage', storage)
    const scope = 'user:billing:pay:invoice-one'
    await expect(executeIdempotent(scope, {}, async () => { throw new TypeError('lost') })).rejects.toThrow()
    const before = JSON.parse(storage.getItem(storage.key(0)!)!)
    expect(snapshot().legacyCount).toBe(1)
    expect(restorePendingOperationContext({ scope, context: { ...context, userId: 'different-user' } })).toBe(false)
    expect(restorePendingOperationContext({ scope, context })).toBe(true)
    const after = JSON.parse(storage.getItem(storage.key(0)!)!)
    expect(after.key).toBe(before.key)
    expect(after.fingerprint).toBe(before.fingerprint)
    expect(snapshot()).toEqual({ operations: [{ scope, context }], legacyCount: 0 })
    expect(restorePendingOperationContext({ scope, context: { ...context, entityId: 'wrong-invoice' } })).toBe(false)
  })

  it('cannot replay a pending key under a different recovery context', async () => {
    vi.stubGlobal('sessionStorage', fakeSessionStorage())
    const scope = 'user:billing:pay:invoice-one'
    await expect(executeIdempotent(scope, {}, async () => { throw new TypeError('lost') }, context)).rejects.toThrow()
    const operation = vi.fn(async () => {})
    await expect(executeIdempotent(scope, {}, operation, { ...context, branchId: 'different-branch' }))
      .rejects.toBeInstanceOf(PendingOperationError)
    expect(operation).not.toHaveBeenCalled()
    expect(snapshot().operations[0].context).toEqual(context)
  })

  it('publishes creation and completion changes and stops after unsubscribe', async () => {
    vi.stubGlobal('sessionStorage', fakeSessionStorage())
    const listener = vi.fn()
    const unsubscribe = subscribePendingOperations(listener)
    await executeIdempotent('user:billing:pay:invoice-one', {}, async () => {}, context)
    expect(listener).toHaveBeenCalledTimes(2)
    unsubscribe()
    await executeIdempotent('user:billing:pay:invoice-two', {}, async () => {}, { ...context, entityId: 'invoice-two' })
    expect(listener).toHaveBeenCalledTimes(2)
  })

  it('ignores malformed storage and fails before sending if its recovery owner is inconsistent', async () => {
    const storage = fakeSessionStorage()
    vi.stubGlobal('sessionStorage', storage)
    storage.setItem('clinic:pending-operation:user:billing:bad', '{invalid')
    storage.setItem('unrelated', 'ignored')
    expect(pendingOperationsSnapshot('user', 'billing')).toBe(pendingOperationsSnapshot('user', 'billing'))
    expect(snapshot()).toEqual({ operations: [], legacyCount: 0 })
    const operation = vi.fn(async () => {})
    await expect(executeIdempotent('other:billing:pay:invoice-one', {}, operation, context)).rejects.toBeInstanceOf(PendingOperationError)
    expect(operation).not.toHaveBeenCalled()
    expect(storage.getItem('clinic:pending-operation:user:billing:bad')).toBe('{invalid')
  })
  it('does not transfer a reconciliation result to a replacement transaction in the same context', async () => {
    vi.stubGlobal('sessionStorage', fakeSessionStorage())
    const scope = 'replacement:payment'
    const loseResponse = async () => { throw new TypeError('response lost') }
    await expect(executeIdempotent(scope, { amount: 1 }, loseResponse)).rejects.toThrow('response lost')
    const verified = await verifyPendingOperation(scope, () => true, async () => {
      clearPendingOperation(scope)
      await expect(executeIdempotent(scope, { amount: 2 }, loseResponse)).rejects.toThrow('response lost')
    })
    expect(verified).toBe(false)
    expect(hasPendingOperation(scope)).toBe(true)
  })
  it.each([400, 401, 403, 404, 422])('preserves an uncertain earlier commit when a retry receives HTTP %i', async (status) => {
    vi.stubGlobal('sessionStorage', fakeSessionStorage())
    const scope = `uncertain:${status}`
    const body = { quantity: 1 }
    let originalKey = ''
    await expect(executeIdempotent(scope, body, async (key) => {
      originalKey = key
      throw new TypeError('response lost after commit')
    })).rejects.toThrow('response lost')
    await expect(executeIdempotent(scope, body, async (key) => {
      expect(key).toBe(originalKey)
      throw new ApiClientError(status, 'REJECTED', 'retry rejected')
    })).rejects.toBeInstanceOf(ApiClientError)
    expect(hasPendingOperation(scope)).toBe(true)
    const operation = vi.fn(async () => {})
    await expect(executeIdempotent(scope, { quantity: 2 }, operation)).rejects.toBeInstanceOf(PendingOperationError)
    expect(operation).not.toHaveBeenCalled()
    await executeIdempotent(scope, body, async (key) => expect(key).toBe(originalKey))
    expect(hasPendingOperation(scope)).toBe(false)
  })

  it('does not allow reconciliation or clearing a key while its request is in flight', async () => {
    vi.stubGlobal('sessionStorage', fakeSessionStorage())
    let finish!: () => void
    const scope = 'active:payment'
    const pending = executeIdempotent(scope, {}, async () => new Promise<void>((resolve) => { finish = resolve }))
    await vi.waitFor(() => expect(hasPendingOperation(scope)).toBe(true))
    expect(() => clearPendingOperation(scope)).toThrow(OperationInProgressError)
    const reload = vi.fn(async () => {})
    expect(await verifyPendingOperation(scope, () => true, reload)).toBe(false)
    expect(reload).not.toHaveBeenCalled()
    finish(); await pending
    expect(hasPendingOperation(scope)).toBe(false)
  })
  it('blocks rapid submissions before hashing and releases the scope after success', async () => {
    vi.stubGlobal('sessionStorage', fakeSessionStorage())
    let finish!: () => void
    const operation = vi.fn(() => new Promise<void>((resolve) => { finish = resolve }))
    const first = executeIdempotent('user:service-payment:order', { method: 'CASH' }, operation)
    await expect(executeIdempotent('user:service-payment:order', { method: 'CASH' }, operation))
      .rejects.toBeInstanceOf(OperationInProgressError)
    await vi.waitFor(() => expect(operation).toHaveBeenCalledOnce())
    finish()
    await first
    await executeIdempotent('user:service-payment:order', { method: 'CASH' }, async () => {})
    expect(hasPendingOperation('user:service-payment:order')).toBe(false)
  })

  it('restores a lost response across a module reload without storing payment details', async () => {
    const storage = fakeSessionStorage()
    vi.stubGlobal('sessionStorage', storage)
    const body = { method: 'BANK_TRANSFER', externalTransactionId: 'private-bank-reference' }
    let originalKey = ''
    await expect(executeIdempotent('user:service-payment:order', body, async (key) => {
      originalKey = key
      throw new TypeError('response lost')
    })).rejects.toThrow('response lost')
    expect(storage.getItem(storage.key(0)!)).not.toContain(body.externalTransactionId)
    vi.resetModules()
    const reloaded = await import('./idempotent-operation')
    await reloaded.executeIdempotent('user:service-payment:order', body, async (key) => {
      expect(key).toBe(originalKey)
    })
    expect(storage.length).toBe(0)
  })

  it.each([408, 409, 429, 500])('preserves the retry key after HTTP %i', async (status) => {
    vi.stubGlobal('sessionStorage', fakeSessionStorage())
    const scope = `user:service-payment:${status}`
    let originalKey = ''
    await expect(executeIdempotent(scope, { method: 'CASH' }, async (key) => {
      originalKey = key
      throw new ApiClientError(status, 'RETRY', 'retry')
    })).rejects.toBeInstanceOf(ApiClientError)
    await executeIdempotent(scope, { method: 'CASH' }, async (key) => expect(key).toBe(originalKey))
  })

  it.each([400, 403, 404, 422])('allows corrected data after HTTP %i rejects the request', async (status) => {
    vi.stubGlobal('sessionStorage', fakeSessionStorage())
    const scope = `user:service-payment:${status}`
    await expect(executeIdempotent(scope, { method: 'CASH' }, async () => {
      throw new ApiClientError(status, 'REJECTED', 'rejected')
    })).rejects.toBeInstanceOf(ApiClientError)
    expect(hasPendingOperation(scope)).toBe(false)
    await executeIdempotent(scope, { method: 'CARD', externalTransactionId: 'corrected' }, async () => {})
  })

  it('reuses the key after a lost response and starts a new intent only after success', async () => {
    vi.stubGlobal('sessionStorage', fakeSessionStorage())
    const keys: string[] = []
    let committed = false
    const operation = async (key: string) => {
      keys.push(key)
      if (!committed) { committed = true; throw new TypeError('response lost after commit') }
      return 'replayed'
    }
    const body = { amount: 50000, method: 'CASH' }
    await expect(executeIdempotent('user:pay:invoice', body, operation)).rejects.toThrow('response lost')
    await expect(executeIdempotent('user:pay:invoice', { ...body, amount: 60000 }, operation))
      .rejects.toBeInstanceOf(PendingOperationError)
    expect(await executeIdempotent('user:pay:invoice', body, operation)).toBe('replayed')
    await executeIdempotent('user:pay:invoice', body, operation)
    expect(keys).toHaveLength(3)
    expect(keys[0]).toBe(keys[1])
    expect(keys[2]).not.toBe(keys[1])
  })

  it('keeps an uncertain transaction pending until the right context reloads successfully', async () => {
    vi.stubGlobal('sessionStorage', fakeSessionStorage())
    const scope = 'user:pay:invoice'
    await expect(executeIdempotent(scope, { amount: 50000 }, async () => {
      throw new TypeError('response lost')
    })).rejects.toThrow('response lost')

    let sameInvoice = false
    const reload = vi.fn(async () => {})
    expect(await verifyPendingOperation(scope, () => sameInvoice, reload)).toBe(false)
    expect(reload).not.toHaveBeenCalled()

    sameInvoice = true
    expect(await verifyPendingOperation(scope, () => sameInvoice, async () => {
      sameInvoice = false
    })).toBe(false)
    expect(hasPendingOperation(scope)).toBe(true)

    sameInvoice = true
    await expect(verifyPendingOperation(scope, () => sameInvoice, async () => {
      throw new TypeError('reload failed')
    })).rejects.toThrow('reload failed')
    expect(hasPendingOperation(scope)).toBe(true)
    expect(await verifyPendingOperation(scope, () => sameInvoice, reload)).toBe(true)
    expect(hasPendingOperation(scope)).toBe(true)
  })
})
