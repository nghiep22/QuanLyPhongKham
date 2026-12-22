import { describe, expect, it } from 'vitest'
import type { AuthenticatedUser } from '@clinic/generated-api-types'
import { canOpenAdminPath, getAdminAccess, getAdminLoginDestination, hasStaffRole } from './admin-access'

function user(permissions: string[] = [], roleCodes: string[] = []): AuthenticatedUser {
  return {
    userId: 1,
    publicId: 'user-1',
    displayName: 'Nhân viên kiểm thử',
    tokenVersion: 1,
    permissions,
    roles: roleCodes.map((code) => ({ code, branchId: null })),
  }
}

describe('getAdminAccess', () => {
  it('grants administrator-managed modules to ADMIN accounts', () => {
    const access = getAdminAccess(user([], ['ADMIN']))

    expect(access.canManageStaff).toBe(true)
    expect(access.canManageCatalog).toBe(true)
    expect(access.canViewReports).toBe(true)
    expect(access.canViewAudit).toBe(true)
    expect(access.canManageQueueSession).toBe(true)
    expect(access.canViewDelivery).toBe(true)
    expect(access.canRetryDelivery).toBe(true)
    expect(access.canResolveDelivery).toBe(true)
  })

  it('keeps clinical and pharmacy modules permission-bound', () => {
    const access = getAdminAccess(user([], ['ADMIN']))

    expect(access.canUseClinical).toBe(false)
    expect(access.canUsePharmacy).toBe(false)
  })

  it('shows clinical only for a doctor assigned to a branch', () => {
    expect(getAdminAccess(user(['ENCOUNTERS_CLINICAL'], ['ADMIN'])).canUseClinical).toBe(false)
    const doctor = user(['ENCOUNTERS_CLINICAL'], ['DOCTOR'])
    doctor.roles[0]!.branchId = '1'
    expect(getAdminAccess(doctor).canUseClinical).toBe(true)
  })

  it('opens role-specific clinical work only with the clinical permission', () => {
    for (const role of ['NURSE', 'LAB_TECH']) {
      expect(getAdminAccess(user(['ENCOUNTERS_CLINICAL'], [role])).canUseClinical).toBe(true)
      expect(getAdminAccess(user([], [role])).canUseClinical).toBe(false)
    }
    expect(getAdminAccess(user(['ENCOUNTERS_CLINICAL'], ['RECEPTIONIST'])).canUseClinical).toBe(false)
  })

  it('enables a module when any accepted permission is present', () => {
    const access = getAdminAccess(user(['ENCOUNTERS_CREATE', 'PAYMENT_COLLECT']))

    expect(access.canManageReception).toBe(true)
    expect(access.canCancelEncounters).toBe(true)
    expect(access.canUseBilling).toBe(true)
    expect(access.canManageAppointments).toBe(false)
  })

  it('does not expose encounter cancellation from queue-only access', () => {
    const access = getAdminAccess(user(['QUEUE_MANAGE']))

    expect(access.canManageReception).toBe(true)
    expect(access.canCancelEncounters).toBe(false)
    expect(access.canManageQueueSession).toBe(false)
  })

  it('keeps a doctor in their own clinical workspace even with an older queue permission', () => {
    const doctor = user(['APPOINTMENTS_MANAGE', 'QUEUE_MANAGE', 'ENCOUNTERS_CLINICAL'], ['DOCTOR'])
    doctor.roles[0]!.branchId = '1'
    expect(getAdminAccess(doctor).canManageAppointments).toBe(true)
    expect(getAdminAccess(doctor).canManageReception).toBe(false)
    expect(canOpenAdminPath(doctor, '/reception')).toBe(false)
    expect(canOpenAdminPath(doctor, '/reception/issue')).toBe(false)
    expect(canOpenAdminPath(doctor, '/clinical')).toBe(true)
  })

  it('returns no access for a missing session', () => {
    expect(Object.values(getAdminAccess(null)).every((value) => value === false)).toBe(true)
  })
})

describe('hasStaffRole', () => {
  it('keeps patient-only accounts out of the staff workspace', () => {
    expect(hasStaffRole(user(['APPOINTMENTS_SELF'], ['PATIENT']))).toBe(false)
    expect(hasStaffRole(user())).toBe(false)
  })

  it('allows staff accounts even when they also have a patient role', () => {
    expect(hasStaffRole(user([], ['PATIENT', 'DOCTOR']))).toBe(true)
    expect(hasStaffRole(user([], ['RECEPTIONIST']))).toBe(true)
  })
})

describe('canOpenAdminPath', () => {
  it('does not show modules outside the signed-in staff member’s permissions', () => {
    const receptionist = user(['QUEUE_MANAGE'], ['RECEPTIONIST'])
    expect(canOpenAdminPath(receptionist, '/reception')).toBe(true)
    expect(canOpenAdminPath(receptionist, '/reception/issue')).toBe(true)
    expect(canOpenAdminPath(user(['ENCOUNTERS_CREATE'], ['RECEPTIONIST']), '/reception/issue')).toBe(false)
    expect(canOpenAdminPath(receptionist, '/reports')).toBe(false)
    expect(canOpenAdminPath(receptionist, '/audit')).toBe(false)
    expect(canOpenAdminPath(receptionist, '/delivery')).toBe(false)
    expect(canOpenAdminPath(receptionist, '/dashboard')).toBe(true)
  })

  it('opens the audit screen only with AUDIT_VIEW', () => {
    expect(canOpenAdminPath(user(['AUDIT_VIEW'], ['MANAGER']), '/audit')).toBe(true)
    expect(canOpenAdminPath(user(['REPORTS_VIEW'], ['MANAGER']), '/audit')).toBe(false)
  })

  it('separates delivery viewing and retry permissions', () => {
    const viewer = user(['DELIVERY_VIEW'], ['MANAGER'])
    expect(canOpenAdminPath(viewer, '/delivery')).toBe(true)
    expect(getAdminAccess(viewer).canRetryDelivery).toBe(false)
    expect(getAdminAccess(viewer).canResolveDelivery).toBe(false)
    expect(canOpenAdminPath(user(['REPORTS_VIEW'], ['MANAGER']), '/delivery')).toBe(false)
  })

  it('does not expose the staff workspace to patient-only accounts', () => {
    expect(canOpenAdminPath(user([], ['PATIENT']), '/dashboard')).toBe(false)
  })

  it('applies the same permissions to case and trailing-slash variants', () => {
    const receptionist = user(['QUEUE_MANAGE'], ['RECEPTIONIST'])

    expect(canOpenAdminPath(receptionist, '/Reception/')).toBe(true)
    expect(canOpenAdminPath(receptionist, '/Clinical/')).toBe(false)
    expect(canOpenAdminPath(receptionist, '/change-password')).toBe(true)
  })
})

describe('getAdminLoginDestination', () => {
  const receptionist = user(['QUEUE_MANAGE'], ['RECEPTIONIST'])
  const doctor = user(['QUEUE_MANAGE', 'ENCOUNTERS_CLINICAL'], ['DOCTOR'])
  doctor.roles[0]!.branchId = '1'

  it('uses the new staff member’s permissions when switching roles', () => {
    expect(getAdminLoginDestination(doctor, '/Reception/?branchId=main')).toBe('/dashboard')
    expect(getAdminLoginDestination(receptionist, '/clinical?branchId=main')).toBe('/dashboard')
  })

  it('keeps query parameters and fragments on permitted links', () => {
    const requestedPath = '/reception?branchId=main&appointmentId=123#main-content'

    expect(getAdminLoginDestination(receptionist, requestedPath)).toBe(requestedPath)
  })

  it.each([
    undefined, { pathname: '/reception' }, '/login', '/unknown', '//example.test/reception',
    'https://example.test/reception', '/reception/../clinical', '/\\example.test/reception',
  ])('opens the dashboard for invalid return paths (%j)', (requestedPath) => {
    expect(getAdminLoginDestination(receptionist, requestedPath)).toBe('/dashboard')
  })
})
