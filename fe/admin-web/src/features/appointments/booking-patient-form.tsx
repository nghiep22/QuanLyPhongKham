import { ApiClientError } from '@clinic/generated-api-client'
import type { PatientSummary, PatientWriteRequest } from '@clinic/generated-api-types'
import { useRef, useState } from 'react'
import { apiClient } from '../../shared/api/client'

export function BookingPatientForm({ branchId, onSelect, onCancel, onBusyChange }: {
  branchId: string; onSelect: (patient: PatientSummary) => void; onCancel: () => void; onBusyChange: (busy: boolean) => void
}) {
  const [fullName, setFullName] = useState('')
  const [dateOfBirth, setDateOfBirth] = useState('')
  const [gender, setGender] = useState<PatientWriteRequest['gender']>('OTHER')
  const [phone, setPhone] = useState('')
  const [nationalId, setNationalId] = useState('')
  const [matches, setMatches] = useState<PatientSummary[]>([])
  const [duplicateReason, setDuplicateReason] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const submitting = useRef(false)
  const create = async (override = false) => {
    if (submitting.current || override && duplicateReason.trim().length < 10) return
    submitting.current = true; setBusy(true); onBusyChange(true); setError(''); setMatches([])
    const body = { branchPublicId: branchId, fullName: fullName.trim(), dateOfBirth, gender,
      phone: phone.trim() || null, nationalId: nationalId.trim() || null }
    try {
      if (!override) {
        const duplicates = await apiClient.patients.duplicates(body)
        if (duplicates.data.length) { setMatches(duplicates.data); return }
      }
      onSelect((await apiClient.patients.create({ ...body, duplicateOverride: override,
        ...(override ? { duplicateReason: duplicateReason.trim() } : {}) })).data)
    } catch (cause) {
      setError(cause instanceof ApiClientError ? cause.message : 'Không thể tạo hồ sơ. Hãy thử lại.')
      if (cause instanceof ApiClientError && cause.code === 'POSSIBLE_DUPLICATE') {
        try { setMatches((await apiClient.patients.duplicates(body)).data) } catch { /* keep the creation error */ }
      }
    } finally { submitting.current = false; setBusy(false); onBusyChange(false) }
  }
  return <div className="booking-new-patient">
    <h3>Tạo hồ sơ và tiếp tục đặt lịch</h3>
    <form onSubmit={(event) => { event.preventDefault(); void create() }}>
      <fieldset disabled={busy} className="booking-patient-fields form-grid">
        <label>Họ và tên<input required minLength={2} maxLength={200} autoComplete="name" value={fullName}
          onChange={(event) => { setFullName(event.target.value); setMatches([]) }} /></label>
        <label>Ngày sinh<input required type="date" value={dateOfBirth}
          onChange={(event) => { setDateOfBirth(event.target.value); setMatches([]) }} /></label>
        <label>Giới tính<select value={gender} onChange={(event) => setGender(event.target.value as typeof gender)}>
          <option value="OTHER">Khác / chưa khai báo</option><option value="FEMALE">Nữ</option><option value="MALE">Nam</option>
        </select></label>
        <label>Số điện thoại<input type="tel" maxLength={20} value={phone}
          onChange={(event) => { setPhone(event.target.value); setMatches([]) }} /></label>
        <label>Số định danh (nếu có)<input maxLength={30} value={nationalId}
          onChange={(event) => { setNationalId(event.target.value); setMatches([]) }} /></label>
      </fieldset>
      {error && <p className="form-error" role="alert">{error}</p>}
      <div className="workflow-footer"><button type="button" className="secondary" disabled={busy} onClick={onCancel}>Quay lại tìm kiếm</button>
        <button type="submit" disabled={busy}>{busy ? 'Đang kiểm tra hồ sơ…' : 'Tạo hồ sơ & chọn giờ'}</button></div>
    </form>
    {!!matches.length && <div className="patient-duplicate-warning" role="alert">
      <h4>Có hồ sơ có thể trùng</h4><p>Đối chiếu thông tin và chọn hồ sơ có sẵn để tiếp tục.</p>
      <div className="booking-patient-results">{matches.map((patient) => <button type="button" className="secondary" key={patient.publicId}
        disabled={busy} onClick={() => onSelect(patient)}><strong>{patient.fullName} · {patient.code}</strong>
        <span>{patient.dateOfBirth} · {patient.phone ?? 'Chưa có số điện thoại'}</span></button>)}</div>
      <details className="booking-duplicate-option"><summary>Đã đối chiếu và đây là người khác</summary>
        <label>Lý do tạo hồ sơ riêng<textarea minLength={10} maxLength={500} value={duplicateReason} disabled={busy}
          onChange={(event) => setDuplicateReason(event.target.value)} placeholder="Ghi kết quả đối chiếu, tối thiểu 10 ký tự" /></label>
        <button type="button" disabled={busy || duplicateReason.trim().length < 10} onClick={() => void create(true)}>Tạo hồ sơ riêng & chọn giờ</button>
      </details>
    </div>}
  </div>
}
