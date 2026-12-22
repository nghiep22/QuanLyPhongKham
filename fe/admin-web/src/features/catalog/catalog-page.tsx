import { useWorkingBranch } from '../../shared/use-working-branch'
import { ApiClientError } from '@clinic/generated-api-client'
import type {
  CatalogReferenceData, CatalogRoom, CatalogRoomType, CatalogService, CatalogServiceType, ClinicalResultSchema,
} from '@clinic/generated-api-types'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useState } from 'react'
import { apiClient } from '../../shared/api/client'
import { OrganizationCatalog } from './organization-catalog'

const roomLabels: Record<CatalogRoomType, string> = {
  CONSULTATION: 'Phòng khám', PROCEDURE: 'Phòng thủ thuật', LAB: 'Xét nghiệm',
  IMAGING: 'Chẩn đoán hình ảnh', PHARMACY: 'Nhà thuốc', OTHER: 'Khác',
}
const serviceLabels: Record<CatalogServiceType, string> = {
  CONSULTATION: 'Khám bệnh', LAB: 'Xét nghiệm', IMAGING: 'Chẩn đoán hình ảnh',
  PROCEDURE: 'Thủ thuật', VACCINATION: 'Tiêm chủng', OTHER: 'Khác',
}

function message(error: unknown) {
  if (!(error instanceof ApiClientError)) return 'Không thể kết nối hệ thống. Vui lòng thử lại.'
  if (error.code === 'CATALOG_VERSION_CONFLICT') return 'Dữ liệu đã được người khác cập nhật. Danh sách sẽ được tải lại.'
  if (error.code === 'PRICE_PERIOD_CONFLICT') return 'Dịch vụ đã có mức giá bắt đầu vào ngày này.'
  if (error.code === 'CATALOG_CODE_CONFLICT') return 'Mã danh mục đã tồn tại.'
  if (error.status === 403) return 'Bạn không có quyền quản lý danh mục trong phạm vi này.'
  return error.message
}

function formatMoney(value: string) {
  return `${new Intl.NumberFormat('vi-VN').format(Number(value))} ₫`
}

function RoomForm({ references, branchPublicId }: { references: CatalogReferenceData; branchPublicId: string }) {
  const client = useQueryClient()
  const [code, setCode] = useState('')
  const [name, setName] = useState('')
  const [type, setType] = useState<CatalogRoomType>('CONSULTATION')
  const [floorNo, setFloorNo] = useState('')
  const [locationDescription, setLocationDescription] = useState('')
  const [capacity, setCapacity] = useState('1')
  const mutation = useMutation({
    mutationFn: () => apiClient.catalog.createRoom({
      branchPublicId, code: code.trim().toUpperCase(), name: name.trim(), type, locationDescription: locationDescription.trim(),
      ...(floorNo ? { floorNo: Number(floorNo) } : {}), capacity: Number(capacity),
    }),
    onSuccess: () => {
      setCode(''); setName(''); setFloorNo(''); setLocationDescription(''); setCapacity('1')
      void client.invalidateQueries({ queryKey: ['catalog-rooms', branchPublicId] })
    },
  })
  return <form className="catalog-form panel" onSubmit={(event) => {
    event.preventDefault()
    if (code.trim() && name.trim() && Number(capacity) > 0) mutation.mutate()
  }}>
    <h2>Thêm phòng</h2>
    <p>Phòng được tạo trực tiếp trong {references.branches.find((item) => item.publicId === branchPublicId)?.name}.</p>
    <div className="form-grid">
      <label>Mã phòng<input value={code} maxLength={30} required onChange={(event) => setCode(event.target.value)} /></label>
      <label>Tên phòng<input value={name} maxLength={150} required onChange={(event) => setName(event.target.value)} /></label>
      <label>Loại phòng<select value={type} onChange={(event) => setType(event.target.value as CatalogRoomType)}>
        {Object.entries(roomLabels).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
      </select></label>
      <label>Tầng<input type="number" min={-5} max={200} value={floorNo} onChange={(event) => setFloorNo(event.target.value)} /></label>
      <label className="wide">Khu / vị trí và hướng dẫn đến phòng<input maxLength={300} value={locationDescription}
        placeholder="Ví dụ: Khu A, rẽ trái sau thang máy, phòng A101" onChange={(event) => setLocationDescription(event.target.value)} /></label>
      <label>Sức chứa<input type="number" min={1} max={500} value={capacity} required onChange={(event) => setCapacity(event.target.value)} /></label>
    </div>
    {mutation.error && <div className="form-error" role="alert">{message(mutation.error)}</div>}
    <button disabled={mutation.isPending} type="submit">{mutation.isPending ? 'Đang tạo…' : 'Tạo phòng'}</button>
  </form>
}

function RoomEditForm({ room, branchPublicId }: { room: CatalogRoom; branchPublicId: string }) {
  const client = useQueryClient()
  const [editing, setEditing] = useState(false)
  const [name, setName] = useState(room.name)
  const [type, setType] = useState<CatalogRoomType>(room.type)
  const [floorNo, setFloorNo] = useState(room.floorNo === null ? '' : String(room.floorNo))
  const [locationDescription, setLocationDescription] = useState(room.locationDescription ?? '')
  const [capacity, setCapacity] = useState(String(room.capacity))
  const mutation = useMutation({
    mutationFn: () => apiClient.catalog.updateRoom(room.publicId, {
      name: name.trim(), type, locationDescription: locationDescription.trim(), ...(floorNo ? { floorNo: Number(floorNo) } : {}),
      capacity: Number(capacity), isActive: room.isActive,
    }, room.rowVersion),
    onSuccess: () => { setEditing(false); void client.invalidateQueries({ queryKey: ['catalog-rooms', branchPublicId] }) },
    onError: () => void client.invalidateQueries({ queryKey: ['catalog-rooms', branchPublicId] }),
  })
  if (!editing) return <button type="button" className="secondary" onClick={() => setEditing(true)}>Sửa phòng</button>
  return <form className="catalog-form" onSubmit={(event) => { event.preventDefault(); mutation.mutate() }}>
    <div className="form-grid">
      <label>Tên phòng<input required minLength={2} maxLength={150} value={name} onChange={(event) => setName(event.target.value)} /></label>
      <label>Loại phòng<select value={type} onChange={(event) => setType(event.target.value as CatalogRoomType)}>
        {Object.entries(roomLabels).map(([value, label]) => <option key={value} value={value}>{label}</option>)}</select></label>
      <label>Tầng<input type="number" min={-5} max={200} value={floorNo} onChange={(event) => setFloorNo(event.target.value)} /></label>
      <label className="wide">Khu / vị trí và hướng dẫn đến phòng<input maxLength={300} value={locationDescription}
        placeholder="Ví dụ: Khu A, rẽ trái sau thang máy, phòng A101" onChange={(event) => setLocationDescription(event.target.value)} /></label>
      <label>Sức chứa<input required type="number" min={1} max={500} value={capacity} onChange={(event) => setCapacity(event.target.value)} /></label>
    </div>
    {mutation.error && <div className="form-error" role="alert">{message(mutation.error)}</div>}
    <div className="action-row"><button type="submit" disabled={mutation.isPending}>Lưu phòng</button>
      <button type="button" className="secondary" disabled={mutation.isPending} onClick={() => setEditing(false)}>Đóng</button></div>
  </form>
}

function ServiceForm({ references, branchPublicId }: { references: CatalogReferenceData; branchPublicId: string }) {
  const client = useQueryClient()
  const [code, setCode] = useState('')
  const [name, setName] = useState('')
  const [type, setType] = useState<CatalogServiceType>('CONSULTATION')
  const [categoryPublicId, setCategoryPublicId] = useState(references.categories[0]?.publicId ?? '')
  const [specialtyPublicId, setSpecialtyPublicId] = useState('')
  const [durationMinutes, setDurationMinutes] = useState('30')
  const [basePrice, setBasePrice] = useState('0')
  const [resultSchemaText, setResultSchemaText] = useState('')
  const [schemaError, setSchemaError] = useState('')
  const mutation = useMutation({
    mutationFn: (resultSchema: ClinicalResultSchema | null) => apiClient.catalog.createService(branchPublicId, {
      categoryPublicId, ...(specialtyPublicId ? { specialtyPublicId } : {}),
      code: code.trim().toUpperCase(), name: name.trim(), type,
      durationMinutes: Number(durationMinutes), basePrice, requiresDoctor: type === 'CONSULTATION',
      resultSchema,
    }),
    onSuccess: () => {
      setCode(''); setName(''); setBasePrice('0'); setResultSchemaText(''); setSchemaError('')
      void client.invalidateQueries({ queryKey: ['catalog-services', branchPublicId] })
    },
  })
  return <form className="catalog-form panel" onSubmit={(event) => {
    event.preventDefault()
    if (!categoryPublicId || !code.trim() || !name.trim()) return
    try {
      const resultSchema = resultSchemaText.trim()
        ? JSON.parse(resultSchemaText) as ClinicalResultSchema : null
      setSchemaError(''); mutation.mutate(resultSchema)
    } catch { setSchemaError('Schema kết quả phải là JSON hợp lệ.') }
  }}>
    <h2>Thêm dịch vụ toàn hệ thống</h2>
    <p>Định nghĩa dịch vụ dùng chung; giá và khả dụng được thiết lập riêng cho từng chi nhánh.</p>
    <div className="form-grid">
      <label>Mã dịch vụ<input value={code} maxLength={30} required onChange={(event) => setCode(event.target.value)} /></label>
      <label>Tên dịch vụ<input value={name} maxLength={200} required onChange={(event) => setName(event.target.value)} /></label>
      <label>Nhóm<select value={categoryPublicId} onChange={(event) => setCategoryPublicId(event.target.value)}>
        {references.categories.map((item) => <option key={item.publicId} value={item.publicId}>{item.name}</option>)}
      </select></label>
      <label>Chuyên khoa<select value={specialtyPublicId} onChange={(event) => setSpecialtyPublicId(event.target.value)}>
        <option value="">Không giới hạn</option>
        {references.specialties.map((item) => <option key={item.publicId} value={item.publicId}>{item.name}</option>)}
      </select></label>
      <label>Loại dịch vụ<select value={type} onChange={(event) => setType(event.target.value as CatalogServiceType)}>
        {Object.entries(serviceLabels).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
      </select></label>
      <label>Thời lượng (phút)<input type="number" min={5} max={480} value={durationMinutes} onChange={(event) => setDurationMinutes(event.target.value)} /></label>
      <label>Giá cơ sở (VND)<input inputMode="decimal" pattern="[0-9]+([.][0-9]{1,2})?" value={basePrice} onChange={(event) => setBasePrice(event.target.value)} /></label>
    </div>
    <label>Schema kết quả (JSON, không bắt buộc)<textarea rows={6} value={resultSchemaText}
      placeholder={'{"type":"object","additionalProperties":false,"required":["value"],"properties":{"value":{"type":"number","title":"Giá trị"}}}'}
      onChange={(event) => setResultSchemaText(event.target.value)} /></label>
    {schemaError && <div className="form-error" role="alert">{schemaError}</div>}
    {mutation.error && <div className="form-error" role="alert">{message(mutation.error)}</div>}
    <button disabled={mutation.isPending} type="submit">{mutation.isPending ? 'Đang tạo…' : 'Tạo dịch vụ'}</button>
  </form>
}

function ServiceEditForm({ service, references, branchPublicId }: {
  service: CatalogService; references: CatalogReferenceData; branchPublicId: string
}) {
  const client = useQueryClient()
  const [editing, setEditing] = useState(false)
  const [name, setName] = useState(service.name)
  const [type, setType] = useState<CatalogServiceType>(service.type)
  const [categoryId, setCategoryId] = useState(service.category.publicId)
  const [specialtyId, setSpecialtyId] = useState(service.specialty?.publicId ?? '')
  const [duration, setDuration] = useState(String(service.durationMinutes))
  const [requiresDoctor, setRequiresDoctor] = useState(service.requiresDoctor)
  const mutation = useMutation({
    mutationFn: () => apiClient.catalog.updateService(service.publicId, branchPublicId, {
      categoryPublicId: categoryId, ...(specialtyId ? { specialtyPublicId: specialtyId } : {}),
      name: name.trim(), type, durationMinutes: Number(duration), requiresDoctor,
      basePrice: service.basePrice, resultSchema: service.resultSchema, isActive: service.isActive,
    }, service.rowVersion),
    onSuccess: () => { setEditing(false); void client.invalidateQueries({ queryKey: ['catalog-services', branchPublicId] }) },
    onError: () => void client.invalidateQueries({ queryKey: ['catalog-services', branchPublicId] }),
  })
  if (!editing) return <button type="button" className="secondary" onClick={() => setEditing(true)}>Sửa dịch vụ</button>
  return <form className="catalog-form" onSubmit={(event) => { event.preventDefault(); mutation.mutate() }}>
    <div className="form-grid">
      <label>Tên dịch vụ<input required minLength={2} maxLength={200} value={name} onChange={(event) => setName(event.target.value)} /></label>
      <label>Nhóm<select value={categoryId} onChange={(event) => setCategoryId(event.target.value)}>
        {references.categories.map((item) => <option key={item.publicId} value={item.publicId}>{item.name}</option>)}</select></label>
      <label>Chuyên khoa<select value={specialtyId} onChange={(event) => setSpecialtyId(event.target.value)}>
        <option value="">Không giới hạn</option>{references.specialties.map((item) =>
          <option key={item.publicId} value={item.publicId}>{item.name}</option>)}</select></label>
      <label>Loại dịch vụ<select value={type} onChange={(event) => setType(event.target.value as CatalogServiceType)}>
        {Object.entries(serviceLabels).map(([value, label]) => <option key={value} value={value}>{label}</option>)}</select></label>
      <label>Thời lượng (phút)<input required type="number" min={5} max={480} value={duration}
        onChange={(event) => setDuration(event.target.value)} /></label>
      <label className="checkbox"><input type="checkbox" checked={requiresDoctor}
        onChange={(event) => setRequiresDoctor(event.target.checked)} /> Yêu cầu bác sĩ</label>
    </div>
    {mutation.error && <div className="form-error" role="alert">{message(mutation.error)}</div>}
    <div className="action-row"><button type="submit" disabled={mutation.isPending}>Lưu dịch vụ</button>
      <button type="button" className="secondary" disabled={mutation.isPending} onClick={() => setEditing(false)}>Đóng</button></div>
  </form>
}

function ResultSchemaForm({ service, branchPublicId }: { service: CatalogService; branchPublicId: string }) {
  const client = useQueryClient()
  const [value, setValue] = useState(service.resultSchema ? JSON.stringify(service.resultSchema, null, 2) : '')
  const [schemaError, setSchemaError] = useState('')
  const mutation = useMutation({
    mutationFn: (resultSchema: ClinicalResultSchema | null) => apiClient.catalog.updateService(
      service.publicId, branchPublicId, {
        categoryPublicId: service.category.publicId,
        ...(service.specialty ? { specialtyPublicId: service.specialty.publicId } : {}),
        name: service.name, type: service.type, durationMinutes: service.durationMinutes,
        basePrice: service.basePrice, requiresDoctor: service.requiresDoctor,
        resultSchema, isActive: service.isActive,
      }, service.rowVersion,
    ),
    onSuccess: () => {
      setSchemaError('')
      void client.invalidateQueries({ queryKey: ['catalog-services', branchPublicId] })
    },
  })
  return <form className="price-form" onSubmit={(event) => {
    event.preventDefault()
    try {
      const resultSchema = value.trim() ? JSON.parse(value) as ClinicalResultSchema : null
      setSchemaError(''); mutation.mutate(resultSchema)
    } catch { setSchemaError('Schema kết quả phải là JSON hợp lệ.') }
  }}>
    <label>Schema kết quả<textarea rows={5} value={value} onChange={(event) => setValue(event.target.value)} /></label>
    <button className="secondary" disabled={mutation.isPending} type="submit">Lưu schema</button>
    {(schemaError || mutation.error) && <div className="form-error" role="alert">
      {schemaError || message(mutation.error)}</div>}
  </form>
}

function PriceForm({ service, branchPublicId }: { service: CatalogService; branchPublicId: string }) {
  const client = useQueryClient()
  const [amount, setAmount] = useState(service.branchPrices[0]?.amount ?? service.basePrice)
  const [effectiveFrom, setEffectiveFrom] = useState(new Date().toISOString().slice(0, 10))
  const [isAvailable, setIsAvailable] = useState(service.branchPrices[0]?.isAvailable ?? true)
  const mutation = useMutation({
    mutationFn: () => apiClient.catalog.setBranchPrice(service.publicId, { branchPublicId, amount, effectiveFrom, isAvailable }),
    onSuccess: () => void client.invalidateQueries({ queryKey: ['catalog-services', branchPublicId] }),
  })
  return <form className="price-form" onSubmit={(event) => { event.preventDefault(); mutation.mutate() }}>
    <label>Giá mới<input inputMode="decimal" pattern="[0-9]+([.][0-9]{1,2})?" value={amount} required onChange={(event) => setAmount(event.target.value)} /></label>
    <label>Hiệu lực từ<input type="date" value={effectiveFrom} required onChange={(event) => setEffectiveFrom(event.target.value)} /></label>
    <label className="checkbox"><input type="checkbox" checked={isAvailable} onChange={(event) => setIsAvailable(event.target.checked)} /> Cho phép đặt</label>
    <button disabled={mutation.isPending} type="submit">Lưu giá</button>
    {mutation.error && <div className="form-error" role="alert">{message(mutation.error)}</div>}
  </form>
}

export function CatalogPage() {
  const client = useQueryClient()
  const references = useQuery({ queryKey: ['catalog-references'], queryFn: () => apiClient.catalog.references().then((result) => result.data) })
  const [selectedBranchPublicId, setBranchPublicId] = useWorkingBranch(references.data?.branches)
  const branchPublicId = selectedBranchPublicId || references.data?.branches[0]?.publicId || ''
  const rooms = useQuery({ queryKey: ['catalog-rooms', branchPublicId], enabled: Boolean(branchPublicId),
    queryFn: () => apiClient.catalog.rooms(branchPublicId).then((result) => result.data) })
  const services = useQuery({ queryKey: ['catalog-services', branchPublicId], enabled: Boolean(branchPublicId),
    queryFn: () => apiClient.catalog.services(branchPublicId).then((result) => result.data) })
  const roomStatus = useMutation({
    mutationFn: (room: CatalogRoom) => apiClient.catalog.updateRoom(room.publicId, {
      name: room.name, type: room.type, ...(room.floorNo === null ? {} : { floorNo: room.floorNo }),
      capacity: room.capacity, isActive: !room.isActive,
    }, room.rowVersion),
    onSettled: () => void client.invalidateQueries({ queryKey: ['catalog-rooms', branchPublicId] }),
  })
  const serviceStatus = useMutation({
    mutationFn: (service: CatalogService) => apiClient.catalog.updateService(
      service.publicId, branchPublicId, {
        categoryPublicId: service.category.publicId,
        ...(service.specialty ? { specialtyPublicId: service.specialty.publicId } : {}),
        name: service.name, type: service.type, durationMinutes: service.durationMinutes,
        basePrice: service.basePrice, requiresDoctor: service.requiresDoctor,
        resultSchema: service.resultSchema, isActive: !service.isActive,
      }, service.rowVersion,
    ),
    onSettled: () => void client.invalidateQueries({ queryKey: ['catalog-services', branchPublicId] }),
  })

  if (references.isLoading) return <div className="page-state">Đang tải danh mục…</div>
  if (references.error || !references.data) return <div className="page-state error-state">{message(references.error)}</div>

  return <>
    <header><div><span className="eyebrow">DANH MỤC VẬN HÀNH</span><h1>Cơ sở, phòng và dịch vụ</h1>
      <p>Quản lý tài nguyên theo chi nhánh và công bố mức giá có hiệu lực cho luồng đặt lịch.</p></div></header>
    {branchPublicId && <section className="catalog-toolbar panel"><label>Chi nhánh<select value={branchPublicId} onChange={(event) => setBranchPublicId(event.target.value)}>
      {references.data.branches.map((item) => <option key={item.publicId} value={item.publicId}>{item.name}</option>)}
    </select></label></section>}

    {!branchPublicId && <div className="page-state">Chưa có chi nhánh hoạt động. Tạo hoặc kích hoạt chi nhánh trong danh mục tổ chức.</div>}

    <div className="catalog-stack">
      {branchPublicId && <details className="catalog-section panel">
        <summary className="catalog-section-summary"><span><strong>Dịch vụ và giá</strong>
          <small>Danh sách dịch vụ, giá tại chi nhánh và cấu hình kết quả</small></span>
          <span className="catalog-count">{services.data?.length ?? 0} dịch vụ</span></summary>
        <div className="catalog-section-body">
          {references.data.canManageOrganizationServices && <details className="catalog-create">
            <summary>+ Thêm dịch vụ</summary><ServiceForm references={references.data} branchPublicId={branchPublicId} />
          </details>}
          {services.isLoading && <div className="page-state">Đang tải dịch vụ…</div>}
          {services.error && <div className="form-error">{message(services.error)}</div>}
          {serviceStatus.error && <div className="form-error">{message(serviceStatus.error)}</div>}
          {services.data?.length === 0 && <div className="page-state">Chưa có dịch vụ.</div>}
          <div className="catalog-entry-list bounded-data-list" role="region" aria-label="Danh sách dịch vụ và giá" tabIndex={0}>
            {services.data?.toSorted((a, b) => a.category.name.localeCompare(b.category.name, 'vi') || a.name.localeCompare(b.name, 'vi')).map((service) =>
              <details key={service.publicId} className="catalog-entry catalog-expandable">
                <summary><span className="catalog-entry-main"><strong>{service.name}</strong>
                  <small>{service.category.name} · {serviceLabels[service.type]} · {service.code} · {service.durationMinutes} phút · {service.specialty?.name ?? 'Mọi chuyên khoa'}</small></span>
                  <span className="catalog-entry-end"><strong>{service.branchPrices[0] ? formatMoney(service.branchPrices[0].amount) : 'Chưa có giá'}</strong>
                    <span className={`status ${service.isActive ? 'status-active' : 'status-disabled'}`}>{service.isActive ? 'Hoạt động' : 'Tạm ngừng'}</span></span></summary>
                <div className="catalog-entry-body">
                  {references.data.canManageOrganizationServices && <div className="catalog-entry-actions">
                    <button className="secondary" disabled={serviceStatus.isPending} onClick={() => serviceStatus.mutate(service)}>
                      {service.isActive ? 'Tạm ngừng' : 'Kích hoạt'}</button>
                    <ServiceEditForm key={`${service.publicId}:${service.rowVersion}:edit`} service={service}
                      references={references.data} branchPublicId={branchPublicId} />
                  </div>}
                  <DefaultRoomForm key={`room:${service.publicId}:${branchPublicId}:${service.defaultRoom?.publicId ?? ''}`}
                    service={service} branchPublicId={branchPublicId} rooms={rooms.data ?? []} />
                  <PriceForm key={`${service.publicId}:${branchPublicId}:${service.branchPrices[0]?.publicId ?? 'new'}`}
                    service={service} branchPublicId={branchPublicId} />
                  {references.data.canManageOrganizationServices && <ResultSchemaForm
                    key={`${service.publicId}:${service.rowVersion}:schema`} service={service} branchPublicId={branchPublicId} />}
                </div>
              </details>)}
          </div>
        </div>
      </details>}

      {branchPublicId && <details className="catalog-section panel">
        <summary className="catalog-section-summary"><span><strong>Phòng tại chi nhánh</strong>
          <small>Phòng khám, xét nghiệm và thủ thuật</small></span>
          <span className="catalog-count">{rooms.data?.length ?? 0} phòng</span></summary>
        <div className="catalog-section-body">
          <details className="catalog-create"><summary>+ Thêm phòng</summary>
            <RoomForm references={references.data} branchPublicId={branchPublicId} /></details>
          {rooms.isLoading && <div className="page-state">Đang tải phòng…</div>}
          {rooms.error && <div className="form-error">{message(rooms.error)}</div>}
          {roomStatus.error && <div className="form-error">{message(roomStatus.error)}</div>}
          {rooms.data?.length === 0 && <div className="page-state">Chưa có phòng.</div>}
          <div className="catalog-entry-list bounded-data-list" role="region" aria-label="Danh sách phòng" tabIndex={0}>
            {rooms.data?.toSorted((a, b) => a.code.localeCompare(b.code, 'vi') || a.name.localeCompare(b.name, 'vi')).map((room) =>
              <details key={room.publicId} className="catalog-entry catalog-expandable">
                <summary><span className="catalog-entry-main"><strong>{room.name}</strong>
                  <small>{room.code} · {roomLabels[room.type]} · {room.location ?? 'Chưa cập nhật vị trí'} · {room.capacity} chỗ</small></span>
                  <span className={`status ${room.isActive ? 'status-active' : 'status-disabled'}`}>{room.isActive ? 'Hoạt động' : 'Tạm ngừng'}</span></summary>
                <div className="catalog-entry-body"><div className="catalog-entry-actions">
                  <button className="secondary" disabled={roomStatus.isPending} onClick={() => roomStatus.mutate(room)}>
                    {room.isActive ? 'Tạm ngừng' : 'Kích hoạt'}</button>
                  <RoomEditForm key={`${room.publicId}:${room.rowVersion}`} room={room} branchPublicId={branchPublicId} />
                </div></div>
              </details>)}
          </div>
        </div>
      </details>}

      {references.data.canManageOrganizationServices && <OrganizationCatalog />}
    </div>
  </>
}

function DefaultRoomForm({ service, branchPublicId, rooms }: { service: CatalogService; branchPublicId: string; rooms: CatalogRoom[] }) {
  const client = useQueryClient()
  const [roomId, setRoomId] = useState(service.defaultRoom?.publicId ?? '')
  const [notice, setNotice] = useState('')
  const expectedType = service.type === 'VACCINATION' ? 'PROCEDURE' : service.type
  const choices = rooms.filter((room) => room.isActive && (service.type === 'OTHER' || room.type === expectedType))
  const selected = choices.find((room) => room.publicId === roomId)
  const mutation = useMutation({
    mutationFn: () => apiClient.catalog.setDefaultRoom(service.publicId, { branchPublicId, roomPublicId: roomId || null }),
    onSuccess: () => {
      setNotice('Đã lưu phòng mặc định của dịch vụ tại chi nhánh này.')
      for (const key of ['catalog-services', 'reception', 'clinical-encounter']) void client.invalidateQueries({ queryKey: [key] })
    },
  })
  return <form className="catalog-form" onSubmit={(event) => { event.preventDefault(); mutation.mutate() }}>
    <h3>Phòng thực hiện mặc định tại chi nhánh</h3>
    <label>Phòng mặc định<select value={roomId} disabled={mutation.isPending} onChange={(event) => { setRoomId(event.target.value); setNotice('') }}>
      <option value="">Chưa đặt phòng mặc định</option>
      {service.defaultRoom && !choices.some((room) => room.publicId === service.defaultRoom?.publicId)
        && <option value={service.defaultRoom.publicId} disabled>{service.defaultRoom.name} · Không còn khả dụng</option>}
      {choices.map((room) => <option key={room.publicId} value={room.publicId}>{room.name} · {room.code} · {room.location ?? 'Chưa cập nhật vị trí'}</option>)}
    </select></label>
    {selected && <p>Vị trí: {selected.location ?? 'Chưa cập nhật vị trí. Bổ sung ở mục Phòng tại chi nhánh.'}</p>}
    <p>Chọn dịch vụ sẽ tự dùng phòng này. Khách đã đặt lịch vẫn đến đúng phòng trên lịch hẹn. Phòng cần có bác sĩ phụ trách hợp lệ để nhận khách trực tiếp.</p>
    {mutation.error && <p className="form-error" role="alert">{message(mutation.error)}</p>}
    {notice && <p className="form-success" role="status">{notice}</p>}
    <button type="submit" disabled={mutation.isPending || (Boolean(roomId) && !selected)}>Lưu phòng mặc định</button>
  </form>
}
