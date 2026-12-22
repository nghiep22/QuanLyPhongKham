import { ApiClientError } from '@clinic/generated-api-client'

type Uuid = ReturnType<typeof crypto.randomUUID>
export type PendingOperationContext = {
  userId: string; branchId: string; entityId: string
  kind: 'billing-issue' | 'billing-payment' | 'billing-refund' | 'pharmacy-receipt' | 'pharmacy-dispense'
}
export type PendingOperation = { scope: string; context: PendingOperationContext }
export type PendingOperationSnapshot = { operations: PendingOperation[]; legacyCount: number }
type Pending = { fingerprint: string; key: Uuid; context?: PendingOperationContext }

const prefix = 'clinic:pending-operation:'
const activeScopes = new Set<string>()
const listeners = new Set<() => void>()
function changed() { listeners.forEach((listener) => listener()) }

export function subscribePendingOperations(listener: () => void) {
  listeners.add(listener)
  return () => { listeners.delete(listener) }
}

export function pendingOperationsSnapshot(userId: string, area: 'billing' | 'pharmacy') {
  if (!userId) return '{"operations":[],"legacyCount":0}'
  const operations: PendingOperation[] = []
  let legacyCount = 0
  try {
    for (let index = 0; index < sessionStorage.length; index++) {
      const key = sessionStorage.key(index)
      if (!key?.startsWith(prefix)) continue
      try {
        const pending = JSON.parse(sessionStorage.getItem(key) ?? '') as Pending
        const context = pending.context
        const scope = key.slice(prefix.length)
        if (!scope.startsWith(`${userId}:${area}:`) || !pending.key || !pending.fingerprint) continue
        if (!context) { legacyCount++; continue }
        if (context.userId !== userId
          || typeof context.branchId !== 'string' || !context.branchId || typeof context.entityId !== 'string' || !context.entityId
          || typeof pending.key !== 'string' || !pending.key || typeof pending.fingerprint !== 'string' || !pending.fingerprint) continue
        const kinds = area === 'billing' ? ['billing-issue', 'billing-payment', 'billing-refund'] : ['pharmacy-receipt', 'pharmacy-dispense']
        if (kinds.includes(context.kind)) operations.push({ scope, context: {
          userId: context.userId, branchId: context.branchId, entityId: context.entityId, kind: context.kind,
        } })
      } catch { /* An unreadable record cannot authorize clearing a transaction key. */ }
    }
  } catch { /* Storage may be unavailable; submissions will still fail before sending. */ }
  return JSON.stringify({ operations: operations.sort((left, right) => left.scope.localeCompare(right.scope)), legacyCount })
}

export function restorePendingOperationContext(operation: PendingOperation) {
  const { scope, context } = operation
  if (!context.userId || !context.branchId || !context.entityId
    || !scope.startsWith(`${context.userId}:${context.kind.startsWith('billing-') ? 'billing' : 'pharmacy'}:`)) return false
  try {
    const stored = sessionStorage.getItem(storageKey(scope))
    if (!stored) return false
    const pending = JSON.parse(stored) as Pending
    if (pending.context || !pending.key || !pending.fingerprint) return false
    sessionStorage.setItem(storageKey(scope), JSON.stringify({ ...pending, context }))
    changed()
    return true
  } catch { return false }
}

export class OperationInProgressError extends Error {
  constructor() {
    super('Giao dịch đang được gửi. Vui lòng chờ kết quả trước khi thử lại.')
  }
}

export class PendingOperationError extends Error {
  constructor() {
    super('Giao dịch trước chưa rõ kết quả. Hãy thử lại với đúng dữ liệu cũ, hoặc tải lại và đối chiếu trước khi bắt đầu giao dịch mới.')
  }
}

async function fingerprint(payload: unknown) {
  const bytes = new TextEncoder().encode(JSON.stringify(payload))
  const digest = await crypto.subtle.digest('SHA-256', bytes)
  return Array.from(new Uint8Array(digest), (value) => value.toString(16).padStart(2, '0')).join('')
}

function storageKey(scope: string) { return `${prefix}${scope}` }

export function clearPendingOperation(scope: string) {
  if (activeScopes.has(scope)) throw new OperationInProgressError()
  sessionStorage.removeItem(storageKey(scope))
  changed()
}

export function hasPendingOperation(scope: string) {
  return sessionStorage.getItem(storageKey(scope)) !== null
}

export async function verifyPendingOperation(scope: string, contextMatches: () => boolean,
  reload: () => Promise<unknown>) {
  const stored = sessionStorage.getItem(storageKey(scope))
  if (activeScopes.has(scope) || stored === null || !contextMatches()) return false
  await reload()
  return !activeScopes.has(scope) && sessionStorage.getItem(storageKey(scope)) === stored && contextMatches()
}

export async function executeIdempotent<T>(scope: string, payload: unknown, operation: (key: Uuid) => Promise<T>,
  context?: PendingOperationContext, isDefiniteRejection?: (error: ApiClientError) => boolean) {
  // Reserve synchronously, before hashing, so rapid clicks cannot submit two requests.
  if (activeScopes.has(scope)) throw new OperationInProgressError()
  activeScopes.add(scope)
  try {
    if (context && (!context.userId || !context.branchId || !context.entityId
      || !scope.startsWith(`${context.userId}:${context.kind.startsWith('billing-') ? 'billing' : 'pharmacy'}:`)))
      throw new PendingOperationError()
    const currentFingerprint = await fingerprint(payload)
    const stored = sessionStorage.getItem(storageKey(scope))
    const pending = stored ? JSON.parse(stored) as Pending : null
    if (pending && pending.fingerprint !== currentFingerprint) throw new PendingOperationError()
    if (pending?.context && context && (pending.context.userId !== context.userId
      || pending.context.branchId !== context.branchId || pending.context.entityId !== context.entityId
      || pending.context.kind !== context.kind)) throw new PendingOperationError()
    const key = pending?.key ?? crypto.randomUUID()
    if (!pending || (!pending.context && context)) {
      sessionStorage.setItem(storageKey(scope), JSON.stringify({ fingerprint: currentFingerprint, key, ...(context ? { context } : {}) }))
      changed()
    }
    try {
      const result = await operation(key)
      sessionStorage.removeItem(storageKey(scope))
      changed()
      return result
    } catch (error) {
      // A rejection of a retry cannot establish whether its earlier attempt committed.
      // Only a definite rejection of a newly created intent can release its key.
      if (!pending && error instanceof ApiClientError && error.status >= 400 && error.status < 500
        && (![408, 409, 429].includes(error.status) || isDefiniteRejection?.(error))) {
        sessionStorage.removeItem(storageKey(scope)); changed()
      }
      throw error
    }
  } finally {
    activeScopes.delete(scope)
  }
}
