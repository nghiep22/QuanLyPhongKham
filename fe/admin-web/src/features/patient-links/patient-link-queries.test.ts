import { QueryClient, QueryObserver } from '@tanstack/react-query'
import type { StaffPatientLinkRequestListResponse } from '@clinic/generated-api-types'
import { describe, expect, it, vi } from 'vitest'
import { patientLinkRequestsQuery, refreshPatientLinkRequests } from './patient-link-queries'

const response = (total: number): StaffPatientLinkRequestListResponse => ({
  data: [], meta: { page: 1, pageSize: 50, total }, requestId: 'qa',
})

describe('patient link requests while filters change', () => {
  it('never shows an old branch response under the new branch/status/page', async () => {
    const client = new QueryClient({ defaultOptions: { queries: { retry: false } } })
    let finishOld!: (value: StaffPatientLinkRequestListResponse) => void
    const oldList = vi.fn(() => new Promise<StaffPatientLinkRequestListResponse>((resolve) => { finishOld = resolve }))
    const observer = new QueryObserver(client, patientLinkRequestsQuery('old-branch', 'PENDING', 1, oldList))
    const unsubscribe = observer.subscribe(() => {})
    const oldPromise = client.getQueryCache().find({ queryKey: ['patient-link-requests', 'old-branch', 'PENDING', 1] })!.promise
    const newList = vi.fn(async () => response(7))
    observer.setOptions(patientLinkRequestsQuery('new-branch', 'REJECTED', 2, newList))
    expect(observer.getCurrentResult().data).toBeUndefined()
    await client.getQueryCache().find({ queryKey: ['patient-link-requests', 'new-branch', 'REJECTED', 2] })!.promise
    finishOld(response(99))
    await oldPromise
    expect(observer.getCurrentResult().data?.meta.total).toBe(7)
    expect(newList).toHaveBeenCalledWith({ branchPublicId: 'new-branch', status: 'REJECTED', page: 2, pageSize: 50 })
    unsubscribe(); client.clear()
  })

  it('refreshes the active filter after a decision finishes and marks inactive filters stale', async () => {
    const client = new QueryClient()
    client.setQueryData(['patient-link-requests', 'old-branch', 'PENDING', 1], response(99))
    const list = vi.fn(async () => response(3))
    const observer = new QueryObserver(client, patientLinkRequestsQuery('new-branch', 'APPROVED', 2, list))
    const unsubscribe = observer.subscribe(() => {})
    await client.getQueryCache().find({ queryKey: ['patient-link-requests', 'new-branch', 'APPROVED', 2] })!.promise
    list.mockResolvedValueOnce(response(4))
    await refreshPatientLinkRequests(client)
    expect(observer.getCurrentResult().data?.meta.total).toBe(4)
    expect(list).toHaveBeenLastCalledWith({ branchPublicId: 'new-branch', status: 'APPROVED', page: 2, pageSize: 50 })
    expect(client.getQueryState(['patient-link-requests', 'old-branch', 'PENDING', 1])?.isInvalidated).toBe(true)
    unsubscribe(); client.clear()
  })

  it('restarts a new filter still on its first load when a decision commits', async () => {
    const client = new QueryClient()
    let finishBeforeDecision!: (value: StaffPatientLinkRequestListResponse) => void
    const list = vi.fn(() => Promise.resolve(response(4)))
      .mockImplementationOnce(() => new Promise<StaffPatientLinkRequestListResponse>((resolve) => { finishBeforeDecision = resolve }))
    const observer = new QueryObserver(client, patientLinkRequestsQuery('new-branch', 'PENDING', 1, list))
    const unsubscribe = observer.subscribe(() => {})
    await refreshPatientLinkRequests(client)
    expect(list).toHaveBeenCalledTimes(2)
    expect(observer.getCurrentResult().data?.meta.total).toBe(4)
    finishBeforeDecision(response(99))
    await Promise.resolve()
    expect(observer.getCurrentResult().data?.meta.total).toBe(4)
    unsubscribe(); client.clear()
  })
})
