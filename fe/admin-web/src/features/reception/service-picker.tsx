import { useState } from 'react'
import type { ReceptionWorkspace } from '@clinic/generated-api-types'
import { matchesService } from './service-search'

export function ReceptionServicePicker({ data, value, onChange }: {
  data: ReceptionWorkspace; value: string; onChange: (id: string) => void
}) {
  const [query, setQuery] = useState('')
  const [term, setTerm] = useState('')
  const [category, setCategory] = useState('')
  const [availableOnly, setAvailableOnly] = useState(true)
  const categories = [...new Set(data.services.map((item) => item.categoryName).filter(Boolean))].sort()
  const available = new Set((data.walkInRooms ?? []).map((room) => room.servicePublicId))
  const results = data.services.filter((item) => (!availableOnly || available.has(item.publicId))
    && (!category || item.categoryName === category) && matchesService(item, term))
  const chosen = data.services.find((item) => item.publicId === value)
  return <section className="reception-service-picker" aria-label="Chọn dịch vụ tiếp nhận">
    <h3>Chọn dịch vụ</h3>
    <div className="reception-service-search"><label>Tìm tên, mã hoặc nhóm dịch vụ
      <input type="search" value={query} placeholder="Ví dụ: X-quang đầu gối, siêu âm…"
        onChange={(event) => setQuery(event.target.value)} onKeyDown={(event) => {
          if (event.key === 'Enter') { event.preventDefault(); setTerm(query); onChange('') }
        }} /></label>
      <button type="button" className="secondary" onClick={() => { setTerm(query); onChange('') }}>Tìm kiếm dịch vụ</button>
      <label>Nhóm dịch vụ<select value={category} onChange={(event) => { setCategory(event.target.value); onChange('') }}>
        <option value="">Tất cả nhóm</option>{categories.map((name) => <option key={name} value={name}>{name}</option>)}</select></label>
    </div>
    <label className="checkbox"><input type="checkbox" checked={availableOnly}
      onChange={(event) => { setAvailableOnly(event.target.checked); onChange('') }} />Chỉ hiện dịch vụ có phòng đang nhận bệnh</label>
    <p role="status">{results.length} dịch vụ phù hợp{chosen ? ` · Đang chọn: ${chosen.name} · ${chosen.code}` : ''}</p>
    {chosen && <button type="button" className="secondary" onClick={() => onChange('')}>Bỏ chọn dịch vụ</button>}
    <div className="reception-service-results">{results.map((item) => {
      const ready = available.has(item.publicId)
      return <button type="button" key={item.publicId} disabled={!ready} aria-pressed={value === item.publicId}
        className="secondary reception-service-option" onClick={() => onChange(item.publicId)}>
        <span><strong>{item.name}</strong><small>{item.code} · {item.categoryName}</small></span>
        <span><b>{Number(item.priceAmount).toLocaleString('vi-VN')} ₫</b>
          {!ready && <small>Chưa cấu hình phòng hoặc bác sĩ nhận bệnh</small>}</span>
      </button>
    })}</div>
    {!results.length && <p>Không tìm thấy dịch vụ phù hợp. Thử tên khác hoặc đổi bộ lọc nhóm dịch vụ.</p>}
  </section>
}
