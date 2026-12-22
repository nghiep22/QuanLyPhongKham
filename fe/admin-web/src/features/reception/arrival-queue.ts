import type { Arrival } from '@clinic/generated-api-types'
import { useQuery } from '@tanstack/react-query'
import { apiClient } from '../../shared/api/client'

export type ArrivalChannel = Arrival['arrivalChannel']
export const arrivalChannels = ['DIRECT', 'ONLINE'] as const
export const laneName: Record<ArrivalChannel, string> = { DIRECT: 'Đến trực tiếp', ONLINE: 'Đã có lịch hẹn' }

export const arrivalQueueKey = (branchId: string) => ['reception-arrivals', branchId] as const

export function useArrivalQueue(branchId: string) {
  return useQuery({ queryKey: arrivalQueueKey(branchId),
    queryFn: () => apiClient.registration.list(branchId), refetchInterval: 5000 })
}
