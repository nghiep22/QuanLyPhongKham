export function patientIdentityIssue(dateOfBirth: string, nationalId: string, last4: string | null, businessDate: string) {
  const date = new Date(`${dateOfBirth}T00:00:00Z`)
  if (!/^\d{4}-\d{2}-\d{2}$/.test(dateOfBirth) || !Number.isFinite(date.getTime())
    || date.toISOString().slice(0, 10) !== dateOfBirth || dateOfBirth > businessDate)
    return 'Nhập ngày sinh hợp lệ, không sau ngày tiếp nhận.'
  const identity = nationalId.trim()
  if (identity && identity.length < 9) return 'Số định danh cần ít nhất 9 ký tự nếu được cung cấp.'
  if (last4 && (!identity || !identity.endsWith(last4))) return 'Số định danh phải khớp 4 số cuối đã đối chiếu khi phát số.'
  return null
}

export function receptionIdentityConflict(recordedLast4: string | null, patientLast4: string | null | undefined) {
  if (!recordedLast4 || !patientLast4 || recordedLast4 === patientLast4) return null
  return `Bốn số cuối ghi khi phát số: ${recordedLast4}; bốn số cuối của hồ sơ: ${patientLast4}. Hai thông tin không khớp. Hãy chọn đúng hồ sơ; nếu số tiếp nhận ghi sai, hủy số đó và phát lại sau khi đối chiếu giấy tờ.`
}
