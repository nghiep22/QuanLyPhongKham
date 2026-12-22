import { deliveryNote, medicineDirections } from '@clinic/patient-appointments';
import { describe, expect, it } from 'vitest';

const item = { publicId: 'a', medicineName: 'Thuốc mẫu', strength: '100 mg', dosageForm: 'Viên', route: 'Uống', unit: 'viên',
  dose: '1 viên', frequency: 'Ngày hai lần', durationDays: 5, timingInstruction: 'Sau ăn', usageInstruction: 'Uống với nước',
  prescribedQuantity: '10.000', deliveredQuantity: '0.000', returnedQuantity: '0.000' };

describe('patient prescription text', () => {
  it('lists every direction and leaves out what the doctor did not enter', () => {
    expect(medicineDirections(item)).toEqual(['Liều dùng: 1 viên · Ngày hai lần · 5 ngày', 'Thời điểm: Sau ăn', 'Cách dùng: Uống với nước']);
    expect(medicineDirections({ ...item, durationDays: null, timingInstruction: null }))
      .toEqual(['Liều dùng: 1 viên · Ngày hai lần', 'Cách dùng: Uống với nước']);
  });
  it('separates prescribed, delivered and returned quantities', () => {
    expect(deliveryNote(item)).toBe('Kê 10 viên · Chưa giao thuốc');
    expect(deliveryNote({ ...item, deliveredQuantity: '7.500', returnedQuantity: '2.000' }))
      .toBe('Kê 10 viên · Đã giao 7,5 viên · Đã trả lại 2 viên');
  });
});
