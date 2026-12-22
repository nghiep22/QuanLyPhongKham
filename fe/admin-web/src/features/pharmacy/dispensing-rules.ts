import { normalizePrintTimeZone } from '../../shared/printing/formatters'

type Lot = {
  publicId: string; medicinePublicId: string; locationPublicId: string
  batchNumber: string; expiryDate: string; status: string; availableQuantity: string
}

export function branchBusinessDate(timeZone: string | undefined, now = Date.now()) {
  const parts = new Intl.DateTimeFormat('en-GB', { timeZone: normalizePrintTimeZone(timeZone),
    year: 'numeric', month: '2-digit', day: '2-digit' }).formatToParts(new Date(now))
  const part = (name: string) => parts.find((value) => value.type === name)?.value
  return `${part('year')}-${part('month')}-${part('day')}`
}

export function dispensingLots<T extends Lot>(lots: readonly T[], medicineId: string | undefined,
  locationId: string | undefined, timeZone: string | undefined, now = Date.now()) {
  const date = branchBusinessDate(timeZone, now)
  return lots.filter((lot) => lot.medicinePublicId === medicineId && lot.locationPublicId === locationId
    && lot.status === 'AVAILABLE' && lot.expiryDate > date && Number.isFinite(Number(lot.availableQuantity))
    && Number(lot.availableQuantity) > 0)
    .sort((left, right) => left.expiryDate.localeCompare(right.expiryDate) || left.batchNumber.localeCompare(right.batchNumber)
      || left.publicId.localeCompare(right.publicId))
}

export function dispensingLimit(prescribed: string, dispensed: string, available: string) {
  const values = [prescribed, dispensed, available].map(Number)
  if (values.some((value) => !Number.isFinite(value) || value < 0)) return 0
  // SQL quantities have three decimal places; subtract integer thousandths.
  return Math.max(0, Math.min(Math.round(values[0] * 1000) - Math.round(values[1] * 1000), Math.round(values[2] * 1000))) / 1000
}
