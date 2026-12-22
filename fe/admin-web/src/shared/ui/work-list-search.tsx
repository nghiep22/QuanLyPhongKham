import { useState, type FormEvent } from 'react'

export function WorkListSearch({ label, query, disabled, onSearch }: {
  label: string; query: string; disabled?: boolean; onSearch: (query: string) => void
}) {
  const [draft, setDraft] = useState(query)
  const submit = (event: FormEvent) => { event.preventDefault(); onSearch(draft.trim()) }
  return <form className="work-list-search" role="search" onSubmit={submit}>
    <label>{label}<input type="search" maxLength={100} value={draft} disabled={disabled}
      onChange={(event) => setDraft(event.target.value)} /></label>
    <button type="submit" className="secondary" disabled={disabled || draft.trim() === query}>Tìm</button>
    {query && <button type="button" className="secondary" disabled={disabled}
      onClick={() => { setDraft(''); onSearch('') }}>Bỏ tìm</button>}
  </form>
}

export function WorkListLimit({ truncated, shown, noun, searching, openHidden }: {
  truncated: boolean | undefined; shown: number; noun: string; searching: boolean; openHidden: boolean
}) {
  if (!truncated) return null
  return <p className={`work-list-limit${openHidden && !searching ? ' work-list-limit-open' : ''}`} role="status">
    {searching ? `Có hơn ${shown} ${noun} khớp từ khóa. Nhập thêm để thu hẹp.`
      : openHidden ? `Có hơn ${shown} ${noun} chưa xử lý xong, phần cũ hơn không hiện ở đây. Tìm theo tên hoặc mã để mở.`
        : `Chỉ hiện ${shown} ${noun}, việc chưa xong xếp trước. Tìm theo tên hoặc mã để xem phần còn lại.`}
  </p>
}
