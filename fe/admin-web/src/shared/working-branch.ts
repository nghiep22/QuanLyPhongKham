type Branch = { publicId: string }

export function resolveWorkingBranch(branches: readonly Branch[] | undefined, preferred: string, fallback = '') {
  if (!branches?.length) return ''
  return branches.find((branch) => branch.publicId === preferred)?.publicId
    ?? branches.find((branch) => branch.publicId === fallback)?.publicId
    ?? branches[0].publicId
}

export function readWorkingBranch(userId: string) {
  try { return sessionStorage.getItem(`clinic:working-branch:${userId}`) ?? '' } catch { return '' }
}

export function saveWorkingBranch(userId: string, branchId: string) {
  try { sessionStorage.setItem(`clinic:working-branch:${userId}`, branchId) } catch { /* Selection still works without browser storage. */ }
}
