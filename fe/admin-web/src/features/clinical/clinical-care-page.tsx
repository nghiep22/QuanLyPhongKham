import { useCallback, useRef, useState, type FormEvent } from 'react'
import { useQuery } from '@tanstack/react-query'
import { ApiClientError } from '@clinic/generated-api-client'
import type { ClinicalCarePatient, ClinicalVitalSignsRequest } from '@clinic/generated-api-types'
import { apiClient } from '../../shared/api/client'
import { useAuth } from '../auth/auth-context'
import { ClinicalServiceResultRow } from './service-result-row'
import { CollapsiblePanel } from '../../shared/ui/collapsible-panel'

type VitalField = Exclude<keyof ClinicalVitalSignsRequest, 'notes'>
const fields: Array<{ key: VitalField; label: string; min: number; max: number; step: number }> = [
  { key: 'temperatureC', label: 'Nhiệt độ (°C)', min: 25, max: 45, step: 0.1 },
  { key: 'pulseBpm', label: 'Mạch (lần/phút)', min: 10, max: 300, step: 1 },
  { key: 'respiratoryRateBpm', label: 'Nhịp thở (lần/phút)', min: 1, max: 100, step: 1 },
  { key: 'systolicBpMmhg', label: 'Huyết áp tâm thu', min: 30, max: 300, step: 1 },
  { key: 'diastolicBpMmhg', label: 'Huyết áp tâm trương', min: 20, max: 200, step: 1 },
  { key: 'spo2Percent', label: 'SpO₂ (%)', min: 0, max: 100, step: 0.01 },
  { key: 'heightCm', label: 'Chiều cao (cm)', min: 20, max: 300, step: 0.01 },
  { key: 'weightKg', label: 'Cân nặng (kg)', min: 0.2, max: 500, step: 0.01 },
  { key: 'painScore', label: 'Mức đau (0–10)', min: 0, max: 10, step: 1 },
]
type Action = (label: string, operation: () => Promise<unknown>) => Promise<boolean>

export function ClinicalCarePage() {
  const { user } = useAuth()
  const dirty = useRef(false)
  const workspace = useQuery({ queryKey: ['clinical-care', user?.publicId], queryFn: () => apiClient.clinical.careWorkspace(),
    refetchInterval: () => dirty.current ? false : 10_000, refetchOnWindowFocus: () => !dirty.current })
  const [selectedId, setSelectedId] = useState('')
  const [busy, setBusy] = useState('')
  const [error, setError] = useState('')
  const [notice, setNotice] = useState('')
  const inFlight = useRef(false)
  const onDirty = useCallback((_id: string, value: boolean) => { dirty.current = value }, [])
  const run: Action = async (label, operation) => {
    if (inFlight.current) return false
    inFlight.current = true
    setBusy(label); setError(''); setNotice('')
    try {
      await operation()
      setNotice(`${label} thành công.`)
      dirty.current = false
      await workspace.refetch()
      return true
    } catch (cause) {
      setError(cause instanceof ApiClientError ? cause.message : 'Không thể kết nối hệ thống. Hãy tải lại để đối chiếu trước khi thử lại.')
      return false
    } finally { setBusy(''); inFlight.current = false }
  }
  if (workspace.isLoading) return <p role="status">Đang tải công việc được phân công…</p>
  if (workspace.error) return <section className="panel"><h1>Không thể tải công việc lâm sàng</h1>
    <p role="alert">{workspace.error instanceof ApiClientError ? workspace.error.message : 'Không thể kết nối hệ thống.'}</p>
    <button type="button" onClick={() => void workspace.refetch()}>Tải lại</button></section>
  const data = workspace.data?.data
  if (!data) return null
  const nursing = data.role === 'NURSE'
  const entries = nursing ? data.patients : data.services
  const waiting = nursing ? entries.length : data.services.filter((item) => item.status !== 'COMPLETED').length
  const selected = entries.find((item) => item.publicId === selectedId)
  const choose = (id: string) => {
    if (busy || (dirty.current && !window.confirm('Có nội dung chưa lưu. Bỏ nội dung và chuyển phiếu?'))) return
    dirty.current = false; setSelectedId(id); setError(''); setNotice('')
  }
  return <>
    <header><h1>{nursing ? 'Chăm sóc & sinh hiệu' : 'Chỉ định & trả kết quả'}</h1><p>{data.branchName}</p></header>
    <button type="button" className="secondary" disabled={Boolean(busy)} onClick={() => void workspace.refetch()}>Tải lại</button>
    {error && <p className="form-error" role="alert">{error}</p>}
    {notice && <p className="form-success" role="status">{notice}</p>}
    <div className="clinical-workspace"><CollapsiblePanel title={nursing ? 'Lượt đang chăm sóc' : 'Chỉ định cần xử lý'}
      detail={`${waiting} phiếu`} scrollable className="compact-list-panel">
      {!entries.length && <p>Chưa có công việc đang mở tại chi nhánh.</p>}
      {entries.map((item) => <button type="button" className="secondary clinical-list-item" key={item.publicId}
        aria-pressed={selected?.publicId === item.publicId} disabled={Boolean(busy)} onClick={() => choose(item.publicId)}>
        <strong>{item.displayNumber} · {item.patientName}</strong><span>{item.patientCode} · {item.dateOfBirth}</span>
        <span>{'name' in item ? `${item.code} · ${item.name}` : item.code} · {item.roomName}</span>
        {!nursing && item.status === 'COMPLETED' && <span>Đã trả kết quả</span>}
      </button>)}</CollapsiblePanel>
      <section className="panel">{!selected ? <p>Chọn một phiếu để kiểm tra thông tin và ghi nhận kết quả.</p> : <>
        <h2>{selected.patientName}</h2><p>{selected.patientCode} · Ngày sinh {selected.dateOfBirth} · {selected.gender}</p>
        <p>{selected.displayNumber} · {selected.roomName} · {'encounterCode' in selected ? selected.encounterCode : selected.code}</p>
        {nursing ? <NursingVitals key={selected.publicId} patient={selected as ClinicalCarePatient} busy={busy} run={run} onDirty={onDirty} />
          : <ClinicalServiceResultRow key={selected.publicId} service={data.services.find((item) => item.publicId === selected.publicId)!}
            open busy={busy} run={run} onDirtyChange={onDirty} />}
      </>}</section></div>
  </>
}

function NursingVitals({ patient, busy, run, onDirty }: { patient: ClinicalCarePatient; busy: string; run: Action;
  onDirty: (id: string, dirty: boolean) => void }) {
  const [values, setValues] = useState<Partial<Record<VitalField, string>>>({})
  const [notes, setNotes] = useState('')
  const [error, setError] = useState('')
  const update = (next: typeof values, note: string) => {
    setValues(next); setNotes(note); onDirty(patient.publicId, Boolean(note || Object.values(next).some((v) => v !== '')))
  }
  const submit = async (event: FormEvent) => {
    event.preventDefault()
    const body: ClinicalVitalSignsRequest = { notes: notes.trim() || null }
    for (const field of fields) if (values[field.key]) body[field.key] = Number(values[field.key])
    if (body.systolicBpMmhg != null && body.diastolicBpMmhg != null && body.systolicBpMmhg <= body.diastolicBpMmhg) {
      setError('Huyết áp tâm thu phải lớn hơn tâm trương.'); return
    }
    setError('')
    if (await run('Ghi sinh hiệu', () => apiClient.clinical.addVitalSigns(patient.publicId, body))) update({}, '')
  }
  return <><h3>Các lần đo</h3>{!patient.vitalSigns.length && <p>Chưa có lần đo sinh hiệu.</p>}
    {patient.vitalSigns.map((v, index) => <p className="clinical-record" key={`${v.measuredAtUtc}-${index}`}>
      {new Date(v.measuredAtUtc).toLocaleString('vi-VN', { timeZone: 'Asia/Ho_Chi_Minh' })} · {v.measuredBy}
      {fields.map((field) => v[field.key] != null && <span key={field.key}> · {field.label}: {Number(v[field.key]).toLocaleString('vi-VN')}</span>)}
      {v.bmi != null && <span> · BMI {v.bmi}</span>}{v.notes && <span> · {v.notes}</span>}
    </p>)}
    {error && <p role="alert">{error}</p>}
    <form className="clinical-form-grid" onSubmit={(event) => void submit(event)}><fieldset disabled={Boolean(busy)}>
      <legend>Ghi lần đo</legend>{fields.map((field) => <label key={field.key}>{field.label}<input type="number"
        min={field.min} max={field.max} step={field.step} value={values[field.key] ?? ''}
        onChange={(event) => update({ ...values, [field.key]: event.target.value }, notes)} /></label>)}
      <label>Ghi chú<textarea maxLength={500} value={notes} onChange={(event) => update(values, event.target.value)} /></label>
      <button type="submit" disabled={Boolean(busy) || (!notes.trim() && !Object.values(values).some(Boolean))}>Ghi lần đo</button>
    </fieldset></form></>
}
