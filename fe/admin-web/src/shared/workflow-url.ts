type WorkflowContext = {
  branchId?: string
  serviceDate?: string
  appointmentId?: string
  patientId?: string
  encounterId?: string
  clinicalStep?: string
  new?: string
}

export function workflowUrl(path: '/appointments' | '/reception' | '/reception/issue' | '/clinical' | '/pharmacy' | '/billing',
  context: WorkflowContext): string {
  const params = new URLSearchParams()
  for (const [key, value] of Object.entries(context)) {
    if (value) params.set(key, value)
  }
  const query = params.toString()
  return query ? `${path}?${query}` : path
}
