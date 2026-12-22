import { useEffect, useMemo, useSyncExternalStore } from 'react'
import { pendingOperationsSnapshot, restorePendingOperationContext, subscribePendingOperations, type PendingOperation, type PendingOperationSnapshot } from './idempotent-operation'

export function usePendingOperations(userId: string, area: 'billing' | 'pharmacy', knownOperations: PendingOperation[]) {
  const known = JSON.stringify(knownOperations)
  useEffect(() => {
    const operations = JSON.parse(known) as PendingOperation[]
    operations.forEach(restorePendingOperationContext)
  }, [known])
  const snapshot = useSyncExternalStore(subscribePendingOperations,
    () => pendingOperationsSnapshot(userId, area), () => '{"operations":[],"legacyCount":0}')
  return useMemo(() => JSON.parse(snapshot) as PendingOperationSnapshot, [snapshot])
}
