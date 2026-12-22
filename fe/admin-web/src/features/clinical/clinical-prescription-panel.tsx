import { useEffect, useRef, useState, type FormEvent } from 'react'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { ApiClientError } from '@clinic/generated-api-client'
import type { PrescriptionDetailResponse } from '@clinic/generated-api-types'
import { apiClient } from '../../shared/api/client'
import { openPrintDocument, prescriptionPrintDocument } from '../../shared/printing'
import { useAuth } from '../auth/auth-context'
import { matchesMedicine, prescriptionMatchesContext, prescriptionsForEncounter, type PrescriptionProgress } from './prescription-workflow'

type Props = {
  encounterId: string; branchId: string; editable: boolean; busy: string
  run: (label: string, operation: () => Promise<unknown>) => Promise<boolean>
  onProgressChange: (progress: PrescriptionProgress) => void
}

const statusLabels = {
  DRAFT: 'Chưa phát hành', ISSUED: 'Đã phát hành', PARTIALLY_DISPENSED: 'Đã soạn một phần',
  DISPENSED: 'Đã soạn đủ thuốc', CANCELLED: 'Đã hủy', EXPIRED: 'Đã hết hạn',
}
const emptyItem = { medicineId: '', quantity: '', dose: '', frequency: '', days: '', timing: '', instruction: '', allergyReason: '' }
type RxItem = PrescriptionDetailResponse['data']['items'][number]

export function ClinicalPrescriptionPanel({ encounterId, branchId, editable, busy, run, onProgressChange }: Props) {
  const { user } = useAuth()
  const client = useQueryClient()
  const workspaceKey = ['clinical-prescriptions', user?.publicId, branchId, encounterId]
  const workspace = useQuery({ queryKey: workspaceKey,
    queryFn: () => apiClient.pharmacy.workspace(branchId, { encounterPublicId: encounterId }) })
  const entries = prescriptionsForEncounter(workspace.data?.data.prescriptions ?? [], encounterId)
  const [chosenId, setChosenId] = useState('')
  const selectedId = entries.find((entry) => entry.publicId === chosenId)?.publicId ?? entries[0]?.publicId ?? ''
  const prescription = useQuery({ queryKey: ['pharmacy-prescription', selectedId],
    queryFn: async () => {
      const result = await apiClient.pharmacy.getPrescription(selectedId)
      if (!prescriptionMatchesContext(result.data, branchId, encounterId)) throw new Error('Đơn thuốc không thuộc lượt khám đang mở.')
      return result
    }, enabled: Boolean(selectedId) })
  const rx = prescription.data?.data
  const [validDays, setValidDays] = useState('7')
  const [search, setSearch] = useState('')
  const [draft, setDraft] = useState(emptyItem)
  const [editing, setEditing] = useState<{ id: string; rowVersion: string; original: typeof emptyItem } | null>(null)
  const [removing, setRemoving] = useState<{ id: string; rowVersion: string } | null>(null)
  const [cancelReason, setCancelReason] = useState('')
  const [cancelling, setCancelling] = useState(false)
  const [reviewing, setReviewing] = useState(false)
  const [error, setError] = useState('')
  const [uncertain, setUncertain] = useState(false)
  const [reloading, setReloading] = useState(false)
  const actionInFlight = useRef(false)
  const itemDirty = editing ? Object.entries(editing.original).some(([field, value]) => draft[field as keyof typeof emptyItem] !== value)
    : Object.values(draft).some(Boolean)
  const dirty = itemDirty || Boolean(cancelReason)
  const editingItem = rx?.items.find((item) => item.publicId === editing?.id)
  const editStale = Boolean(editing && rx && editingItem?.rowVersion !== editing.rowVersion)
  const draftCount = entries.filter((entry) => entry.status === 'DRAFT').length
  const checking = workspace.isPending || workspace.isFetching
    || Boolean(selectedId && (prescription.isPending || prescription.isFetching)) || reloading
  const unavailable = workspace.isError || Boolean(selectedId && prescription.isError) || uncertain
  useEffect(() => { onProgressChange({ dirty, draftCount, checking, unavailable }) },
    [dirty, draftCount, checking, unavailable, onProgressChange])
  const disabled = Boolean(busy) || checking || unavailable
  const medicines = workspace.data?.data.medicines ?? []
  const medicine = medicines.find((item) => item.publicId === draft.medicineId)
  const matches = medicines.filter((item) => matchesMedicine(item, search))
  const conflicts = rx?.drugAllergies.filter((allergy) => medicine?.allergenNames.some(
    (name) => name.trim().toLowerCase() === allergy.allergenName.trim().toLowerCase())) ?? []
  const canOverride = Boolean(user?.permissions.includes('PRESCRIPTIONS_ALLERGY_OVERRIDE'))
  const setField = (field: keyof typeof emptyItem, value: string) => setDraft((current) => ({ ...current, [field]: value }))

  const resetItem = () => { setEditing(null); setDraft(emptyItem); setSearch('') }
  const startEdit = (item: RxItem) => {
    const original = { medicineId: item.medicinePublicId, quantity: String(Number(item.prescribedQuantity)), dose: item.dose,
      frequency: item.frequency, days: item.durationDays ? String(item.durationDays) : '', timing: item.timingInstruction ?? '',
      instruction: item.usageInstruction, allergyReason: item.allergyOverrideReason ?? '' }
    setEditing({ id: item.publicId, rowVersion: item.rowVersion, original }); setDraft(original)
    setSearch(''); setRemoving(null); setReviewing(false); setCancelling(false); setError('')
  }

  const reload = async () => {
    if (busy || reloading) return
    setReloading(true); setError('')
    try {
      const latest = await workspace.refetch()
      if (latest.error) throw latest.error
      if (selectedId) {
        const detail = await prescription.refetch()
        if (detail.error) throw detail.error
      }
      setUncertain(false)
    } catch (cause) { setError(cause instanceof Error ? cause.message : 'Chưa tải được đơn thuốc.') }
    finally { setReloading(false) }
  }
  const mutate = async (label: string, operation: () => Promise<PrescriptionDetailResponse>) => {
    if (disabled || actionInFlight.current) return false
    actionInFlight.current = true; setError('')
    try {
      return await run(label, async () => {
        let response: PrescriptionDetailResponse
        try { response = await operation() }
        catch (cause) {
          // These commands do not have idempotency keys. Reconcile uncertain writes before retrying.
          if (!(cause instanceof ApiClientError) || cause.status >= 500) setUncertain(true)
          setError(cause instanceof Error ? cause.message : 'Không thể cập nhật đơn thuốc.')
          throw cause
        }
        if (!prescriptionMatchesContext(response.data, branchId, encounterId)) {
          setUncertain(true)
          throw new Error('Đơn thuốc trả về không khớp lượt khám. Tải lại để đối chiếu.')
        }
        client.setQueryData(['pharmacy-prescription', response.data.publicId], response)
        client.setQueryData(workspaceKey, (current: typeof workspace.data) => current ? {
          ...current, data: { ...current.data, prescriptions: [response.data,
            ...current.data.prescriptions.filter((entry) => entry.publicId !== response.data.publicId)] },
        } : current)
        setChosenId(response.data.publicId)
        await client.invalidateQueries({ queryKey: ['pharmacy-workspace', branchId] })
      })
    } finally { actionInFlight.current = false }
  }
  const saveItem = async (event: FormEvent) => {
    event.preventDefault()
    if (!rx || rx.status !== 'DRAFT' || !editable || !medicine?.isActive || editStale) return
    if (conflicts.length && (!canOverride || draft.allergyReason.trim().length < 10)) return
    const body = {
      medicinePublicId: medicine.publicId, prescribedQuantity: Number(draft.quantity), dose: draft.dose.trim(),
      frequency: draft.frequency.trim(), durationDays: draft.days ? Number(draft.days) : null,
      timingInstruction: draft.timing.trim() || null,
      usageInstruction: draft.instruction.trim(), allergyOverrideReason: canOverride ? draft.allergyReason.trim() || null : null,
    }
    if (editing ? await mutate('Sửa thuốc trong đơn', () => apiClient.pharmacy.updateItem(rx.publicId, editing.id, editing.rowVersion, body))
      : await mutate('Thêm thuốc vào đơn', () => apiClient.pharmacy.addItem(rx.publicId, body))) resetItem()
  }

  return <section id="clinical-prescriptions" className="panel clinical-prescriptions" aria-label="Đơn thuốc của lượt khám" tabIndex={-1}>
    <div className="detail-heading"><div><h2>Đơn thuốc</h2><p>Kê đơn ngay trong hồ sơ đang khám.</p></div>
      <button type="button" className="secondary" disabled={Boolean(busy) || reloading} onClick={() => void reload()}>Tải lại đơn</button></div>
    {checking && <p role="status">Đang đối chiếu đơn thuốc…</p>}
    {(error || workspace.isError || prescription.isError) && <p className="form-error" role="alert">
      {error || 'Chưa tải được đơn thuốc. Tải lại để đối chiếu trước khi tiếp tục.'}</p>}
    {uncertain && <p className="appointment-warning" role="alert">Chưa rõ kết quả thao tác trước. Tải lại đơn và đối chiếu các dòng thuốc trước khi thử lại.</p>}
    {entries.length > 1 && <label>Đơn của lượt khám<select value={selectedId} disabled={Boolean(busy) || dirty || reloading}
      onChange={(event) => { resetItem(); setRemoving(null); setChosenId(event.target.value); setError(''); setCancelling(false); setReviewing(false) }}>
      {entries.map((entry) => <option key={entry.publicId} value={entry.publicId}>{entry.code} · {statusLabels[entry.status]}</option>)}
    </select></label>}
    {!checking && !unavailable && !entries.length && <p>Chưa kê thuốc cho lượt khám này.</p>}
    {editable && !entries.some((entry) => !['CANCELLED', 'EXPIRED'].includes(entry.status)) &&
      <form className="prescription-create" onSubmit={(event) => {
        event.preventDefault()
        void mutate('Tạo đơn thuốc', () => apiClient.pharmacy.createPrescription(encounterId, { validDays: Number(validDays) }))
      }}><label>Hiệu lực đơn (ngày)<input type="number" required min="1" max="90" step="1" value={validDays}
        onChange={(event) => setValidDays(event.target.value)} /></label>
        <button type="submit" disabled={disabled}>Tạo đơn thuốc</button></form>}
    {rx && <>
      <div className="prescription-heading"><strong>{rx.code}</strong><span className="status">{statusLabels[rx.status]}</span></div>
      {!!rx.drugAllergies.length && <p className="notice" role="alert">Dị ứng thuốc: {rx.drugAllergies.map((item) => item.allergenName).join(', ')}</p>}
      {!!rx.allergyAlerts.length && <p className="appointment-warning" role="alert">Cảnh báo trong đơn: {rx.allergyAlerts.map(
        (item) => `${item.medicineName} — ${item.allergenName}`).join('; ')}</p>}
      <div className="prescription-items">{rx.items.map((item, index) => <article className="clinical-record" key={item.publicId}>
        <strong>{index + 1}. {item.medicineName} · {item.strength}</strong>
        <p>{item.dose} · {item.frequency}{item.durationDays ? ` · ${item.durationDays} ngày` : ''}</p>
        {item.timingInstruction && <p>{item.timingInstruction}</p>}<p>{item.usageInstruction}</p><small>Số lượng: {Number(item.prescribedQuantity).toLocaleString('vi-VN')} {medicines.find(
          (entry) => entry.publicId === item.medicinePublicId)?.baseUnit ?? ''}</small>
        {item.allergyOverrideReason && <p className="appointment-warning">Lý do xác nhận dị ứng: {item.allergyOverrideReason}</p>}
        {editable && rx.status === 'DRAFT' && !reviewing && (removing?.id === item.publicId
          ? <div className="action-row" role="group" aria-label={`Xác nhận xóa ${item.medicineName}`}><span>Xóa {item.medicineName} khỏi đơn?</span>
            <button type="button" disabled={disabled || itemDirty} onClick={() => void mutate('Xóa thuốc khỏi đơn',
              () => apiClient.pharmacy.removeItem(rx.publicId, removing.id, removing.rowVersion)).then((success) => { if (success) setRemoving(null) })}>Xác nhận xóa</button>
            <button type="button" className="secondary" disabled={Boolean(busy)} onClick={() => setRemoving(null)}>Giữ lại</button></div>
          : editing?.id === item.publicId ? <p className="workflow-hint" role="status">Đang sửa dòng này ở biểu mẫu bên dưới.</p>
            : <div className="action-row">
              <button type="button" className="secondary" disabled={disabled || itemDirty} aria-label={`Sửa ${item.medicineName}`} onClick={() => startEdit(item)}>Sửa</button>
              <button type="button" className="secondary" disabled={disabled || itemDirty} aria-label={`Xóa ${item.medicineName}`}
                onClick={() => { resetItem(); setRemoving({ id: item.publicId, rowVersion: item.rowVersion }) }}>Xóa</button></div>)}
      </article>)}</div>
      {!rx.items.length && <p>{rx.status === 'DRAFT' ? 'Thêm thuốc vào đơn, sau đó kiểm tra và phát hành.' : 'Đơn này không có thuốc.'}</p>}
      {(rx.status !== 'DRAFT' || !editable) && itemDirty && <div className="action-row" role="alert"><span>Đơn không còn cho sửa. Nội dung thuốc đang nhập chưa được lưu.</span>
        <button type="button" className="secondary" onClick={resetItem}>Bỏ nội dung đang nhập</button></div>}
      {editable && rx.status === 'DRAFT' && !reviewing && editStale && <div role="alert">
        <p className="appointment-warning">{editingItem ? 'Dòng thuốc này đã thay đổi ở nơi khác. Nội dung bạn đang nhập chưa được lưu.' : 'Dòng thuốc này đã bị xóa khỏi đơn ở nơi khác.'}</p>
        <button type="button" className="secondary" onClick={() => editingItem ? startEdit(editingItem) : resetItem()}>
          {editingItem ? 'Nạp nội dung mới nhất' : 'Bỏ nội dung đang nhập'}</button></div>}
      {editable && rx.status === 'DRAFT' && !reviewing && <form className="prescription-item-form" onSubmit={(event) => void saveItem(event)}>
        <fieldset disabled={disabled}><legend>{editing ? `Sửa thuốc: ${editingItem?.medicineName ?? ''}` : 'Thêm thuốc'}</legend>
          <label>Tìm thuốc<input type="search" value={search} placeholder="Tên thuốc, hoạt chất hoặc mã · có thể gõ không dấu"
            onChange={(event) => setSearch(event.target.value)} /></label>
          <label>Thuốc<select required value={draft.medicineId} onChange={(event) => setDraft((current) => ({ ...current,
            medicineId: event.target.value, allergyReason: '' }))}>
            <option value="">Chọn thuốc ({matches.length} kết quả)</option>
            {medicine && !matches.some((item) => item.publicId === medicine.publicId) && <option value={medicine.publicId}>
              {medicine.genericName} · {medicine.strength}</option>}
            {matches.map((item) => <option key={item.publicId} value={item.publicId}>{item.genericName} · {item.strength} · {item.dosageForm}</option>)}
          </select></label>
          {editing && draft.medicineId && !medicine?.isActive && <p className="form-error" role="alert">Thuốc này đã ngừng sử dụng. Chọn thuốc khác hoặc xóa dòng.</p>}
          {medicine && <p className="workflow-hint">{medicine.activeIngredient} · {medicine.route} · Đơn vị: {medicine.baseUnit}</p>}
          {!!conflicts.length && <p className="form-error" role="alert">Thuốc đã chọn có dị nguyên được ghi nhận: {conflicts.map((item) => item.allergenName).join(', ')}.
            {!canOverride && ' Bạn không có quyền xác nhận kê thuốc xung đột dị ứng.'}</p>}
          <div className="prescription-fields">
            <label>Liều dùng<input required maxLength={100} value={draft.dose} onChange={(event) => setField('dose', event.target.value)} /></label>
            <label>Số lần dùng<input required maxLength={100} value={draft.frequency} onChange={(event) => setField('frequency', event.target.value)} /></label>
            <label>Số ngày<input type="number" min="1" max="365" step="1" value={draft.days} onChange={(event) => setField('days', event.target.value)} /></label>
            <label>Số lượng ({medicine?.baseUnit ?? 'đơn vị'})<input required type="number" min="0.001" step="0.001" value={draft.quantity}
              onChange={(event) => setField('quantity', event.target.value)} /></label>
          </div>
          <label>Thời điểm dùng (nếu có)<input maxLength={200} value={draft.timing} placeholder="Ví dụ: sau ăn sáng" onChange={(event) => setField('timing', event.target.value)} /></label>
          <label>Hướng dẫn sử dụng<input required maxLength={1000} value={draft.instruction} onChange={(event) => setField('instruction', event.target.value)} /></label>
          {canOverride && <label>Lý do xác nhận dị ứng (khi có cảnh báo)<input required={Boolean(conflicts.length)} minLength={10}
            maxLength={500} value={draft.allergyReason} onChange={(event) => setField('allergyReason', event.target.value)} /></label>}
          <div className="action-row"><button type="submit" disabled={disabled || !medicine?.isActive || Boolean(conflicts.length && !canOverride) || Boolean(editing && (editStale || !itemDirty))}>{editing ? 'Lưu thay đổi' : 'Thêm vào đơn'}</button>
            {(editing || itemDirty) && <button type="button" className="secondary" onClick={resetItem}>{editing ? 'Hủy sửa' : 'Xóa nội dung đang nhập'}</button>}</div>
        </fieldset>
      </form>}
      <div className="action-row prescription-actions">
        {editable && rx.status === 'DRAFT' && <button type="button" disabled={disabled || dirty || !rx.items.length}
          onClick={() => { resetItem(); setRemoving(null); setReviewing(true); setCancelling(false) }}>Kiểm tra & phát hành đơn</button>}
        {['ISSUED', 'PARTIALLY_DISPENSED', 'DISPENSED'].includes(rx.status) && <button type="button" className="secondary" disabled={disabled || dirty}
          onClick={() => openPrintDocument(prescriptionPrintDocument(rx, user?.displayName ?? null))}>In đơn thuốc</button>}
        {editable && ['DRAFT', 'ISSUED'].includes(rx.status) && <button type="button" className="secondary" disabled={disabled || itemDirty}
          onClick={() => { resetItem(); setRemoving(null); setCancelling(!cancelling); setCancelReason(''); setReviewing(false) }}>Hủy đơn thuốc</button>}
      </div>
      {reviewing && editable && rx.status === 'DRAFT' && <div className="clinical-review-list prescription-review" role="region" aria-label="Kiểm tra đơn trước khi phát hành">
        <h3>Kiểm tra trước khi phát hành</h3>
        <p><strong>{rx.patientName} · {rx.patientCode}</strong></p>
        <p>Đơn {rx.code} gồm {rx.items.length} thuốc. Kiểm tra tên thuốc, liều dùng, số lượng và cảnh báo dị ứng ở trên trước khi xác nhận.</p>
        <div className="action-row"><button type="button" disabled={disabled || dirty || !rx.items.length}
          onClick={() => void mutate('Phát hành đơn thuốc', () => apiClient.pharmacy.issue(rx.publicId))
            .then((success) => { if (success) setReviewing(false) })}>Xác nhận phát hành đơn</button>
          <button type="button" className="secondary" disabled={Boolean(busy)} onClick={() => setReviewing(false)}>Quay lại kê đơn</button></div>
      </div>}
      {cancelling && editable && <form className="prescription-create" onSubmit={(event) => {
        event.preventDefault()
        void mutate('Hủy đơn thuốc', () => apiClient.pharmacy.cancelPrescription(rx.publicId, cancelReason.trim()))
          .then((success) => { if (success) { setCancelling(false); setCancelReason('') } })
      }}><label>Lý do hủy đơn<input required minLength={5} maxLength={500} value={cancelReason}
        onChange={(event) => setCancelReason(event.target.value)} /></label><button type="submit" disabled={disabled}>Xác nhận hủy đơn</button></form>}
      {rx.status === 'ISSUED' && <p className="form-success" role="status">Đơn đã phát hành. Bệnh nhân đến lễ tân thanh toán, lấy dấu đỏ rồi mới đến nhà thuốc nhận thuốc.</p>}
    </>}
  </section>
}
