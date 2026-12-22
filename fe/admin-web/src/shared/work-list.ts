import { useState } from 'react'

/** Server xếp việc chưa xong trước, nên dòng cuối còn mở nghĩa là có việc chưa xong nằm ngoài giới hạn. */
export function hidesOpenWork<T>(truncated: boolean, rows: readonly T[], isOpen: (row: T) => boolean) {
  const last = rows.at(-1)
  return truncated && last !== undefined && isOpen(last)
}

/** Từ khóa chỉ có hiệu lực trong phạm vi đã nhập; đổi chi nhánh thì trở lại danh sách đầy đủ. */
export function useWorkListQuery(scope: string) {
  const [search, setSearch] = useState({ scope, query: '' })
  return [search.scope === scope ? search.query : '', (query: string) => setSearch({ scope, query })] as const
}
