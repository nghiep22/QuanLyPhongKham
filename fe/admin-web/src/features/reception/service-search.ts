export function normalizeServiceSearch(value: string) {
  return value.normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[đĐ]/g, 'd').toLowerCase().trim()
}
export function matchesService(service: { name: string; code: string; categoryName?: string }, term: string) {
  const words = normalizeServiceSearch(term).split(/\s+/)
  return [service.name, service.code, service.categoryName ?? ''].some((field) => {
    const text = normalizeServiceSearch(field)
    return words.every((part) => text.includes(part))
  })
}
