import { queryOptions, type QueryClient } from '@tanstack/react-query'
import type { PatientLinkRequestStatus } from '@clinic/generated-api-types'
import { apiClient } from '../../shared/api/client'

export function patientLinkRequestsQuery(branchPublicId: string, status: PatientLinkRequestStatus | '', page: number,
  list = apiClient.patientLinkAdmin.list) {
  return queryOptions({
    queryKey: ['patient-link-requests', branchPublicId, status, page] as const,
    queryFn: () => list({ branchPublicId, ...(status ? { status } : {}), page, pageSize: 50 }),
    enabled: Boolean(branchPublicId),
  })
}

export async function refreshPatientLinkRequests(queries: QueryClient) {
  // Refetch the active filter, including if it changed while a decision was saving.
  // Even a first load with no cached data must restart after the decision commits.
  await queries.cancelQueries({ queryKey: ['patient-link-requests'] })
  return queries.invalidateQueries({ queryKey: ['patient-link-requests'] })
}
