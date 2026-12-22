import { useEffect, useState } from 'react'
import { useSearchParams } from 'react-router-dom'
import { useAuth } from '../features/auth/auth-context'
import { readWorkingBranch, resolveWorkingBranch, saveWorkingBranch } from './working-branch'

export function useWorkingBranch(branches: readonly { publicId: string }[] | undefined, fallback = '', allowAll = false) {
  const { user } = useAuth()
  const [params] = useSearchParams()
  const userId = user?.publicId ?? ''
  const requested = params.get('branchId') ?? ''
  const [choice, setChoice] = useState({ requested, value: requested || readWorkingBranch(userId) })
  // A new workflow link takes effect immediately, including when this route is already mounted.
  const preferred = choice.requested === requested ? choice.value : requested || readWorkingBranch(userId)
  const selected = allowAll && !preferred ? '' : resolveWorkingBranch(branches, preferred, fallback)
  useEffect(() => {
    if (userId && selected) saveWorkingBranch(userId, selected)
  }, [userId, selected])
  const select = (value: string) => setChoice({ requested, value })
  return [selected, select] as const
}
