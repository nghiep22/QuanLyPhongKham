import type { PatientPrescription } from '@clinic/generated-api-types';

type Item = PatientPrescription['items'][number];

export const prescriptionStatusLabels: Record<PatientPrescription['status'], string> = {
  NOT_DELIVERED: 'Chưa nhận thuốc', PARTIALLY_DELIVERED: 'Đã nhận một phần', DELIVERED: 'Đã nhận đủ thuốc',
  EXPIRED: 'Đơn đã hết hiệu lực', CANCELLED: 'Đã hủy',
};

export function medicineDirections(item: Pick<Item,
  'dose' | 'frequency' | 'durationDays' | 'timingInstruction' | 'usageInstruction'>): string[] {
  return [`Liều dùng: ${item.dose} · ${item.frequency}${item.durationDays ? ` · ${item.durationDays} ngày` : ''}`,
    ...(item.timingInstruction ? [`Thời điểm: ${item.timingInstruction}`] : []),
    `Cách dùng: ${item.usageInstruction}`];
}

export function deliveryNote(item: Item): string {
  const quantity = (value: string) => `${Number(value).toLocaleString('vi-VN')} ${item.unit}`;
  const delivered = Number(item.deliveredQuantity) > 0 ? `Đã giao ${quantity(item.deliveredQuantity)}` : 'Chưa giao thuốc';
  return `Kê ${quantity(item.prescribedQuantity)} · ${delivered}${Number(item.returnedQuantity) > 0
    ? ` · Đã trả lại ${quantity(item.returnedQuantity)}` : ''}`;
}
