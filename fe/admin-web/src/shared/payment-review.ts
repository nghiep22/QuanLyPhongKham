export type PaymentReview = {
  branchId: string; subjectId: string; patientId: string; serviceId: string
  amount: string | number; method: string; externalTransactionId?: string
}

export function paymentReviewKey(review: PaymentReview | null) {
  if (!review) return null
  const amount = Number(review.amount)
  if (!review.branchId || !review.subjectId || !review.patientId || !review.serviceId
    || review.amount === '' || !Number.isFinite(amount) || amount < 0
    || (review.method !== 'CASH' && !review.externalTransactionId?.trim())) return null
  return JSON.stringify([review.branchId, review.subjectId, review.patientId, review.serviceId,
    amount.toFixed(2), review.method, review.method === 'CASH' ? '' : review.externalTransactionId?.trim()])
}
