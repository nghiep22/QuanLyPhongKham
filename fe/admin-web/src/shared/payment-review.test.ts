import { describe, expect, it } from 'vitest'
import { paymentReviewKey, type PaymentReview } from './payment-review'

const review: PaymentReview = { branchId: 'main', subjectId: 'arrival', patientId: 'patient', serviceId: 'service', amount: '180000.00', method: 'CASH' }

describe('confirmed payment details', () => {
  it.each([
    { amount: '190000.00' }, { branchId: 'other' }, { subjectId: 'other' },
    { patientId: 'other' }, { serviceId: 'other' }, { method: 'CARD', externalTransactionId: 'card-ref' },
  ])('invalidates confirmation when the reviewed transaction changes: %j', (change) => {
    expect(paymentReviewKey({ ...review, ...change })).not.toBe(paymentReviewKey(review))
  })
  it('binds a bank confirmation to its transaction reference and normalizes number formatting', () => {
    expect(paymentReviewKey({ ...review, amount: '180000.000' })).toBe(paymentReviewKey(review))
    expect(paymentReviewKey({ ...review, method: 'BANK_TRANSFER', externalTransactionId: 'one' }))
      .not.toBe(paymentReviewKey({ ...review, method: 'BANK_TRANSFER', externalTransactionId: 'two' }))
  })
  it.each([null, { ...review, serviceId: '' }, { ...review, amount: '' }, { ...review, amount: 'invalid' },
    { ...review, amount: -1 }, { ...review, method: 'CARD' }])('does not confirm incomplete or invalid data', (value) => {
    expect(paymentReviewKey(value)).toBeNull()
  })
})
