import { describe, expect, it } from 'vitest'
import type { ClinicalEncounterDetail, QueueTicket, ReceptionBranch, ServicePrepaymentOrder } from '@clinic/generated-api-types'
import { followUpReferralPrintDocument, registrationSlipPrintDocument, serviceOrderPrintDocument, servicePrepaymentReceiptPrintDocument } from './documents'

const room = { publicId: '11111111-1111-4111-8111-111111111111', name: 'Phòng xét nghiệm B201', location: 'Tầng 2 · Khu B · rẽ trái sau thang máy' }
const branch: ReceptionBranch = { publicId: room.publicId, code: 'MAIN', name: 'Phòng khám', timezoneName: 'SE Asia Standard Time',
  medicalLicenseNo: null, phone: null, email: null, addressLine: '1 Đường demo', ward: null, district: null, province: null }
const encounter: ClinicalEncounterDetail = { publicId: room.publicId, code: 'LK-QA', source: 'WALK_IN', status: 'IN_PROGRESS',
  arrivedAtUtc: '2026-11-30T08:00:00Z', startedAtUtc: null, completedAtUtc: null, chiefComplaint: 'QA',
  patient: { publicId: room.publicId, fullName: 'Bệnh nhân QA', code: 'BN-QA', dateOfBirth: '1990-01-01', gender: 'OTHER' },
  doctor: { publicId: room.publicId, fullName: 'Bác sĩ QA' }, room, queue: null, rowVersion: 'AAAAAAAAAAE=',
  signedAtUtc: null, signature: null, patientRelease: null, historyOfPresentIllness: null, physicalExamination: null,
  clinicalAssessment: null, treatmentPlan: null, followUpInstructions: null, followUpDate: null,
  vitalSigns: [], diagnoses: [], amendments: [], availableServices: [],
  services: [{ publicId: room.publicId, catalogPublicId: room.publicId, code: 'LAB-QA', name: 'Xét nghiệm QA', type: 'LAB',
    quantity: '1', unitPrice: '120000', status: 'ORDERED', notes: null, requiresPrepayment: true,
    prepaymentNumber: null, prepaidAtUtc: null, destinationRoom: room, resultSchema: null, result: null }],
}

describe('patient directions on printed documents', () => {
  it('prints the actual encounter room location on the registration slip', () => {
    const ticket: QueueTicket = { publicId: room.publicId, encounterPublicId: room.publicId, encounterCode: 'LK-QA',
      displayNumber: 'D0001', priorityLevel: 0, status: 'WAITING', issuedAtUtc: encounter.arrivedAtUtc,
      plannedStartUtc: null, plannedStartTimeLocal: null, eligibleToCall: true, estimatedWaitMinutes: null,
      calledAtUtc: null, serviceStartedAtUtc: null, encounterSource: 'WALK_IN', bookingChannel: null,
      patient: { ...encounter.patient, gender: 'OTHER', phone: null }, doctor: encounter.doctor, room,
      initialService: null }
    const doc = registrationSlipPrintDocument(branch, ticket, null)
    expect(doc.fields?.find((f) => f.label === 'Vị trí phòng')?.value).toBe(room.location)
  })

  it('prints each ordered service destination snapshot even when the default changes', () => {
    const doc = serviceOrderPrintDocument(branch, { ...encounter,
      availableServices: [{ publicId: room.publicId, code: 'LAB-QA', name: 'Xét nghiệm QA', type: 'LAB', priceAmount: '120000',
        defaultRoom: { ...room, name: 'Phòng mới', location: 'Tầng 3 · Khu C' } }] })
    const destination = doc.sections?.[0]?.fields?.map((f) => f.value).join(' ')
    expect(destination).toContain(room.name)
    expect(destination).toContain(room.location)
    expect(destination).not.toContain('Tầng 3')
  })

  it('prints the next consultation default room and directions', () => {
    const doc = followUpReferralPrintDocument(branch, encounter, { publicId: room.publicId, code: 'CONSULT-QA',
      name: 'Khám tiếp QA', type: 'CONSULTATION', priceAmount: '200000', defaultRoom: room })
    expect(doc.fields?.find((f) => f.label === 'Phòng khám tiếp')?.value).toBe(room.name)
    expect(doc.fields?.find((f) => f.label === 'Vị trí phòng')?.value).toBe(room.location)
  })

  it('keeps directions on the receipt handed over after service payment', () => {
    const order: ServicePrepaymentOrder = { publicId: room.publicId, encounterPublicId: room.publicId, encounterCode: 'LK-QA',
      patientName: 'QA', patientCode: 'BN-QA', serviceName: 'Xét nghiệm QA', serviceCode: 'LAB-QA', amount: '120000',
      status: 'ORDERED', displayNumber: 'D0001', doctorName: 'Bác sĩ QA', paymentNumber: 'TT-QA',
      paidAtUtc: encounter.arrivedAtUtc, destinationRoom: room }
    expect(servicePrepaymentReceiptPrintDocument(branch, order).fields?.find((f) => f.label === 'Phòng thực hiện / vị trí')?.value).toContain(room.location)
  })

  it('asks reception for an unassigned historical order instead of guessing a room', () => {
    const doc = serviceOrderPrintDocument(branch, { ...encounter, services: [{ ...encounter.services[0]!, destinationRoom: null }] })
    expect(doc.sections?.[0]?.fields?.find((f) => f.label === 'Phòng thực hiện')?.value).toContain('Liên hệ quầy tiếp nhận')
  })
})
