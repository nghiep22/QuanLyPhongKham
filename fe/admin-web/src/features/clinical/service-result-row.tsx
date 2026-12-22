import { useEffect, useState, type FormEvent } from 'react'
import type { ClinicalEncounterDetail } from '@clinic/generated-api-types'
import { apiClient } from '../../shared/api/client'
type Action = (label: string, operation: () => Promise<unknown>) => Promise<boolean>

function resultText(result: { summary: string | null; conclusion: string | null; result?: unknown }) {
  return [result.summary, result.conclusion, result.result ? JSON.stringify(result.result) : null].filter(Boolean).join(' · ')
}

export function ClinicalServiceResultRow({ service, open, busy, run, onDirtyChange, onCancel }: {
  service: ClinicalEncounterDetail['services'][number]; open: boolean; busy: string; run: Action
  onDirtyChange: (id: string, dirty: boolean) => void
  onCancel?: (reason: string) => Promise<unknown>
}) {
  const [summary, setSummary] = useState(''); const [conclusion, setConclusion] = useState('')
  const [checkedReceipt, setCheckedReceipt] = useState('')
  const paymentRequired = service.requiresPrepayment || (service.type !== 'CONSULTATION' && Number(service.quantity) * Number(service.unitPrice) > 0)
  const [structuredValues, setStructuredValues] = useState<Record<string, string | boolean>>({})
  const [correction, setCorrection] = useState<{ resultId: string; original: unknown } | null>(null)
  const [reason, setReason] = useState('')
  const dirty = Boolean(correction || summary || conclusion || Object.values(structuredValues).some((value) => value !== ''))
  useEffect(() => { onDirtyChange(service.publicId, dirty) }, [dirty, onDirtyChange, service.publicId])
  useEffect(() => () => onDirtyChange(service.publicId, false), [onDirtyChange, service.publicId])
  const reset = () => { setSummary(''); setConclusion(''); setStructuredValues({}); setCorrection(null); setReason('') }
  const startCorrection = () => {
    const current = service.result
    if (!current) return
    const values = current.result && typeof current.result === 'object' && !Array.isArray(current.result)
      ? current.result as Record<string, unknown> : {}
    setSummary(current.summary ?? ''); setConclusion(current.conclusion ?? ''); setReason('')
    setStructuredValues(Object.fromEntries(Object.entries(values).filter(([, value]) => value != null)
      .map(([name, value]) => [name, typeof value === 'boolean' ? value : String(value)])))
    setCorrection({ resultId: current.publicId, original: current.result })
  }
  const finalize = async (event: FormEvent) => {
    event.preventDefault()
    const result: Record<string, unknown> = {}
    if (service.resultSchema) for (const [name, field] of Object.entries(service.resultSchema.properties)) {
      const raw = structuredValues[name]
      if (field.type === 'boolean') {
        if (service.resultSchema.required.includes(name) || raw !== undefined) result[name] = Boolean(raw)
      } else if (typeof raw === 'string' && raw.trim()) {
        result[name] = field.type === 'number' || field.type === 'integer' ? Number(raw) : raw.trim()
      }
    }
    // Dịch vụ không có schema: giữ nguyên dữ liệu có cấu trúc cũ vì form không hiển thị được để sửa.
    const structured = correction && !service.resultSchema ? correction.original as Record<string, unknown> | null : result
    const body = { summary: summary.trim() || null, conclusion: conclusion.trim() || null,
      ...(structured && Object.keys(structured).length ? { result: structured } : {}) }
    if (await run(correction ? 'Đính chính kết quả' : 'Chốt kết quả', () => correction
      ? apiClient.clinical.correctResult(service.publicId, { ...body, expectedResultId: correction.resultId, reason: reason.trim() })
      : apiClient.clinical.finalizeResult(service.publicId, body))) reset()
  }
  const cancelled = service.status === 'CANCELLED'
  const cancelOrder = () => {
    if (!onCancel) return
    const reason = window.prompt(`Lý do hủy chỉ định ${service.name} (tối thiểu 10 ký tự):`)
    if (reason == null) return
    if (reason.trim().length < 10) { window.alert('Chưa hủy chỉ định: lý do cần ít nhất 10 ký tự.'); return }
    void onCancel(reason.trim())
  }
  return <article className="clinical-service"><div className="detail-heading"><div><strong>{service.name}</strong>
    <p>{service.code} · {Number(service.quantity).toLocaleString('vi-VN')} × {Number(service.unitPrice).toLocaleString('vi-VN')} ₫</p></div>
    <span className="status">{service.status}</span></div>
    {service.destinationRoom && <p className="workflow-hint">Phòng thực hiện: {service.destinationRoom.name}
      {' · '}{service.destinationRoom.location ?? 'Hỏi quầy tiếp nhận vị trí phòng'}</p>}
    {cancelled && open && service.prepaymentNumber && <p className="workflow-hint">
      Đã thu theo phiếu {service.prepaymentNumber}. Hướng dẫn bệnh nhân đến Thu ngân để hoàn tiền.</p>}
    {paymentRequired && !cancelled && <p className={service.prepaymentNumber ? 'form-success' : 'workflow-hint'}>
      {service.prepaymentNumber ? `Đã thanh toán · phiếu thu ${service.prepaymentNumber}`
        : 'Chờ quầy tiếp nhận ghi nhận tiền và đóng dấu phiếu chỉ định.'}</p>}
    {service.result && <div className="clinical-record">
      <p>{service.result.version > 1 ? 'Kết quả đã đính chính' : 'Kết quả đã xác nhận'} · phiên bản {service.result.version}
        {' · '}{service.result.enteredBy}: {resultText(service.result)}</p>
      {service.result.correctionReason && <p>Lý do đính chính: {service.result.correctionReason}</p>}
      {service.result.previousVersions.length > 0 && <details><summary>Các phiên bản trước</summary>
        {service.result.previousVersions.map((entry) => <p key={entry.publicId}>Phiên bản {entry.version} · {entry.enteredBy}
          {' · '}{new Date(entry.finalizedAtUtc).toLocaleString('vi-VN', { timeZone: 'Asia/Ho_Chi_Minh' })}: {resultText(entry)}
          {entry.correctionReason && ` · Lý do đính chính: ${entry.correctionReason}`}</p>)}</details>}
      {open && !correction && service.status === 'COMPLETED' && <button type="button" className="secondary" disabled={Boolean(busy)}
        onClick={startCorrection}>Đính chính kết quả</button>}</div>}
    {open && service.type !== 'CONSULTATION' && (!service.result || correction) && service.status !== 'CANCELLED' &&
      <form className="clinical-notes" onSubmit={(event) => void finalize(event)}>
        <label>Tóm tắt kết quả<textarea maxLength={10000} rows={2} value={summary} onChange={(event) => setSummary(event.target.value)} /></label>
        <label>Kết luận<textarea maxLength={10000} rows={2} value={conclusion} onChange={(event) => setConclusion(event.target.value)} /></label>
        {service.resultSchema && <fieldset><legend>Kết quả có cấu trúc</legend>
          {Object.entries(service.resultSchema.properties).map(([name, field]) => {
            const required = service.resultSchema?.required.includes(name) ?? false
            const label = `${field.title}${field.unit ? ` (${field.unit})` : ''}${required ? ' *' : ''}`
            if (field.type === 'boolean') return <label className="checkbox" key={name}>
              <input type="checkbox" checked={Boolean(structuredValues[name])}
                onChange={(event) => setStructuredValues((current) => ({ ...current, [name]: event.target.checked }))} />
              {label}</label>
            if (field.enum) return <label key={name}>{label}<select required={required}
              value={String(structuredValues[name] ?? '')}
              onChange={(event) => setStructuredValues((current) => ({ ...current, [name]: event.target.value }))}>
              <option value="">Chọn giá trị</option>{field.enum.map((option) => <option key={option} value={option}>{option}</option>)}
            </select></label>
            return <label key={name}>{label}<input required={required}
              type={field.type === 'string' ? 'text' : 'number'}
              step={field.type === 'integer' ? 1 : field.type === 'number' ? 'any' : undefined}
              min={field.minimum} max={field.maximum} minLength={field.minLength} maxLength={field.maxLength}
              value={String(structuredValues[name] ?? '')}
              onChange={(event) => setStructuredValues((current) => ({ ...current, [name]: event.target.value }))} /></label>
          })}</fieldset>}
        {correction && <label>Lý do đính chính<input required minLength={10} maxLength={500} value={reason}
          onChange={(event) => setReason(event.target.value)} /></label>}
        {!correction && paymentRequired && service.prepaymentNumber && <label className="checkbox"><input type="checkbox"
          checked={checkedReceipt === service.prepaymentNumber} disabled={Boolean(busy)}
          onChange={(event) => setCheckedReceipt(event.target.checked ? service.prepaymentNumber! : '')} />
          Đã đối chiếu phiếu {service.prepaymentNumber} có dấu đỏ đã thanh toán tại lễ tân</label>}
        <button type="submit" disabled={Boolean(busy) || (correction ? reason.trim().length < 10 : paymentRequired && (!service.prepaymentNumber || checkedReceipt !== service.prepaymentNumber))
          || !service.resultSchema && !summary.trim() && !conclusion.trim() && !correction?.original}>{correction ? 'Lưu bản đính chính' : 'Lưu kết quả'}</button>
        {correction && <button type="button" className="secondary" disabled={Boolean(busy)} onClick={reset}>Bỏ đính chính</button>}
        {onCancel && !correction && <button type="button" className="secondary" disabled={Boolean(busy) || dirty} onClick={cancelOrder}
          title={dirty ? 'Xóa kết quả đang nhập trước khi hủy chỉ định' : undefined}>Hủy chỉ định</button>}
      </form>}
  </article>
}
