import { ApiClientError } from '@clinic/generated-api-client'
import { BookingAttemptError } from '@clinic/patient-appointments'
import type { useBookingAttempt } from './booking-attempts'

export function BookingAttemptPanel({ attempt, message, error, setError }: {
  attempt: ReturnType<typeof useBookingAttempt>; message: (error: unknown) => string
  // Owned by the form, which must still show why a resend was rejected after this panel closes.
  error: unknown; setError: (error: unknown) => void
}) {
  const { pending, reconciled, working } = attempt
  if (!pending) return null
  const run = async (action: () => Promise<unknown>) => {
    setError(null)
    try { await action() } catch (cause) { setError(cause) }
  }
  return <section className="clinical-record" aria-label="Yêu cầu lịch hẹn chưa rõ kết quả">
    <h3>Chưa rõ kết quả yêu cầu trước</h3>
    <p role="alert">{pending.summary}</p>
    <p>Yêu cầu có thể đã thành công dù màn hình chưa nhận được phản hồi. Gửi lại sẽ không tạo lịch trùng.</p>
    {Boolean(error) && <div className="form-error" role="alert">
      {error instanceof ApiClientError || error instanceof BookingAttemptError ? message(error) : 'Chưa nhận được phản hồi từ hệ thống.'}</div>}
    {reconciled && <p role="status">Danh sách lịch vừa tải chưa có kết quả của yêu cầu này. Bạn có thể gửi lại, hoặc bỏ yêu cầu để làm lượt mới.</p>}
    <div className="action-row">
      <button type="button" disabled={working} onClick={() => void run(() => attempt.submit(pending))}>
        {working ? 'Đang xử lý…' : 'Gửi lại yêu cầu này'}</button>
      <button type="button" className="secondary" disabled={working} onClick={() => void run(attempt.reconcile)}>Tải lịch để đối chiếu</button>
      {reconciled && <button type="button" className="secondary" disabled={working} onClick={() => {
        if (window.confirm('Bỏ yêu cầu chưa rõ kết quả này và làm lượt mới?')) void run(attempt.discard)
      }}>Bỏ yêu cầu này</button>}
    </div>
  </section>
}
