import { useEffect, useState, type FormEvent } from 'react'
import type { ClinicalEncounterDetail } from '@clinic/generated-api-types'
import { apiClient } from '../../shared/api/client'
type Action = (label: string, operation: () => Promise<unknown>) => Promise<boolean>

export function ClinicalServiceResultRow({ service, open, busy, run, onDirtyChange, onCancel }: {
  service: ClinicalEncounterDetail['services'][number]; open: boolean; busy: string; run: Action
  onDirtyChange: (id: string, dirty: boolean) => void
  onCancel?: (reason: string) => Promise<unknown>
}) {
  const [summary, setSummary] = useState(''); const [conclusion, setConclusion] = useState('')
  const [checkedReceipt, setCheckedReceipt] = useState('')
  const paymentRequired = service.requiresPrepayment || (service.type !== 'CONSULTATION' && Number(service.quantity) * Number(service.unitPrice) > 0)
  const [structuredValues, setStructuredValues] = useState<Record<string, string | boolean>>({})
  const dirty = Boolean(summary || conclusion || Object.values(structuredValues).some((value) => value !== ''))
  useEffect(() => { onDirtyChange(service.publicId, dirty) }, [dirty, onDirtyChange, service.publicId])
  useEffect(() => () => onDirtyChange(service.publicId, false), [onDirtyChange, service.publicId])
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
    if (await run('Chốt kết quả', () => apiClient.clinical.finalizeResult(service.publicId, {
      summary: summary.trim() || null, conclusion: conclusion.trim() || null,
      ...(Object.keys(result).length ? { result } : {}),
    }))) { setSummary(''); setConclusion(''); setStructuredValues({}) }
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
    {service.result && <div className="clinical-record">Kết quả đã xác nhận · phiên bản {service.result.version}: {' '}
      {service.result.summary || service.result.conclusion || JSON.stringify(service.result.result)}</div>}
    {open && service.type !== 'CONSULTATION' && !service.result && service.status !== 'CANCELLED' &&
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
        {paymentRequired && service.prepaymentNumber && <label className="checkbox"><input type="checkbox"
          checked={checkedReceipt === service.prepaymentNumber} disabled={Boolean(busy)}
          onChange={(event) => setCheckedReceipt(event.target.checked ? service.prepaymentNumber! : '')} />
          Đã đối chiếu phiếu {service.prepaymentNumber} có dấu đỏ đã thanh toán tại lễ tân</label>}
        <button type="submit" disabled={Boolean(busy) || (paymentRequired && (!service.prepaymentNumber || checkedReceipt !== service.prepaymentNumber))
          || !service.resultSchema && !summary.trim() && !conclusion.trim()}>Lưu kết quả</button>
        {onCancel && <button type="button" className="secondary" disabled={Boolean(busy) || dirty} onClick={cancelOrder}
          title={dirty ? 'Xóa kết quả đang nhập trước khi hủy chỉ định' : undefined}>Hủy chỉ định</button>}
      </form>}
  </article>
}
