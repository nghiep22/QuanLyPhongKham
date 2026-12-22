import { useState } from 'react'
import { paymentReviewKey, type PaymentReview } from './payment-review'

export function usePaymentConfirmation(review: PaymentReview | null) {
  const [confirmedKey, setConfirmedKey] = useState<string | null>(null)
  const key = paymentReviewKey(review)
  return [key !== null && confirmedKey === key, (confirmed: boolean) => setConfirmedKey(confirmed ? key : null)] as const
}
