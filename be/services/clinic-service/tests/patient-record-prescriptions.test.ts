import { describe, expect, it } from 'vitest';
import { patientRecord } from '../src/modules/clinical/clinical.repository.js';

const at = new Date('2026-12-22T03:00:00Z');
const line = (prescriptionPublicId: string, publicId: string) => ({ prescriptionPublicId, publicId, medicineName: 'Thuốc', strength: '1 mg',
  dosageForm: 'Viên', route: 'Uống', unit: 'viên', dose: '1 viên', frequency: 'Ngày một lần', durationDays: null, timingInstruction: null,
  usageInstruction: 'Sau ăn', prescribedQuantity: '2.000', deliveredQuantity: '0.000', returnedQuantity: '0.000' });
const header = (publicId: string) => ({ publicId, code: publicId, status: 'NOT_DELIVERED', issuedAtUtc: at,
  validUntil: new Date('2026-12-29T00:00:00Z'), generalInstructions: null });
const map = (...sets: unknown[][]) => patientRecord({ recordsets: [[{ signatureSha256: Buffer.alloc(32) }], [], [], [], [], ...sets] } as never);

describe('patient record prescriptions', () => {
  it('groups medicine lines under their own prescription', () => {
    const { prescriptions } = map([header('rx-1'), header('rx-2')], [line('rx-1', 'a'), line('rx-1', 'b'), line('rx-2', 'c')]);
    expect(prescriptions.map((rx) => [rx.publicId, rx.items.map((item) => item.publicId)])).toEqual([['rx-1', ['a', 'b']], ['rx-2', ['c']]]);
    expect(prescriptions[0]).toMatchObject({ validUntil: '2026-12-29', issuedAtUtc: at.toISOString() });
    expect(prescriptions[0]!.items[0]).not.toHaveProperty('prescriptionPublicId');
  });
  it('returns an empty list when the encounter has no issued prescription', () => {
    expect(map([], []).prescriptions).toEqual([]);
  });
});
