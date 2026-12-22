export type LimitedList<T> = { items: T[]; limit: number; truncated: boolean };

/** Procedure đọc dư một dòng so với giới hạn; dòng dư chỉ cho biết danh sách còn dữ liệu chưa hiện. */
export function limitedRows<T>(rows: T[], limit: number): LimitedList<T> {
  return { items: rows.slice(0, limit), limit, truncated: rows.length > limit };
}
