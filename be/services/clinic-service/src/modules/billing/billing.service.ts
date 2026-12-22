import { HttpError } from '../../shared/http/errors.js';
import type { BillingRepository } from './billing.types.js';

function errorNumber(error: unknown): number | undefined {
  if (!error || typeof error !== 'object') return undefined;
  if ('number' in error && typeof error.number === 'number') return error.number;
  return 'originalError' in error ? errorNumber(error.originalError) : undefined;
}

export class BillingService {
  constructor(readonly repository: BillingRepository) {}
  async run<T>(operation: () => Promise<T>): Promise<T> {
    try { return await operation(); } catch (error) {
      const code = errorNumber(error);
      const blockers: Record<number, [string, string]> = {
        53424: ['BILLING_ENCOUNTER_NOT_COMPLETE', 'Lượt khám chưa hoàn tất. Bác sĩ cần hoàn tất lượt khám trước khi phát hành hóa đơn.'],
        53425: ['BILLING_SERVICES_NOT_COMPLETE', 'Còn dịch vụ chưa hoàn tất hoặc chưa hủy. Đối chiếu kết quả và trạng thái chỉ định trước khi phát hành.'],
        53426: ['BILLING_DRAFT_PRESCRIPTION', 'Còn đơn thuốc nháp. Bác sĩ cần phát hành hoặc hủy đơn nháp trước khi phát hành hóa đơn.'],
        53427: ['BILLING_OPEN_DISPENSATION', 'Còn phiên cấp thuốc đang mở. Nhà thuốc cần hoàn tất hoặc hủy phiên trước khi phát hành hóa đơn.'],
        53430: ['BILLING_PREPAYMENT_EXCEEDS_PAYABLE', 'Tiền đã thu trước lớn hơn phần bệnh nhân phải trả. Đối chiếu phần bảo hiểm và hoàn phần dư trước khi phát hành.'],
        53433: ['SERVICE_REFUND_ORDER_ACTIVE', 'Chỉ định chưa được hủy. Bác sĩ phụ trách cần hủy chỉ định trước khi hoàn tiền.'],
        53434: ['SERVICE_REFUND_INVOICED', 'Khoản thu đã đối trừ vào hóa đơn. Hoàn tiền từ hóa đơn của lượt khám.'],
        53435: ['SERVICE_REFUND_DONE', 'Khoản thu của chỉ định này đã được hoàn. Tải lại để đối chiếu số phiếu hoàn.'],
        54128: ['MEDICINE_REFUND_DONE', 'Không còn tiền phải hoàn cho lần trả thuốc này. Tải lại để đối chiếu.'],
        53431: ['BILLING_INSURANCE_EXCEEDS_TOTAL', 'Phần bảo hiểm lớn hơn tổng tiền hóa đơn sau khi đồng bộ. Điều chỉnh phần bảo hiểm rồi thử lại.'],
      };
      if (code !== undefined && blockers[code]) throw new HttpError(409, ...blockers[code]);
      if (code === 53436) throw new HttpError(422, 'SERVICE_REFUND_AMOUNT_CHANGED',
        'Số tiền còn phải hoàn đã thay đổi. Chưa ghi khoản hoàn; tải lại và đối chiếu.');
      if (code === 54129) throw new HttpError(422, 'MEDICINE_REFUND_AMOUNT_CHANGED',
        'Số tiền phải hoàn đã thay đổi. Chưa ghi khoản hoàn; tải lại và đối chiếu.');
      if ([51001, 51002].includes(code ?? 0))
        throw new HttpError(403, 'BILLING_FORBIDDEN', 'Bạn không có quyền thu ngân tại chi nhánh này.');
      if ([54001, 54002, 54003, 54007, 54122].includes(code ?? 0))
        throw new HttpError(404, 'BILLING_NOT_FOUND', 'Không tìm thấy tài nguyên hóa đơn.');
      if ([2601, 2627, 52051, 52052, 52053, 52055, 52056, 53401, 53402, 53405, 53406, 53409,
        53410, 53411, 53412, 53413, 53416, 53417, 53418, 53419, 53420, 53422, 53423, 53424,
        53425, 53426, 53427, 53428, 53429, 54005, 54006, 54103, 54127].includes(code ?? 0))
        throw new HttpError(409, 'BILLING_CONFLICT', 'Hóa đơn hoặc số dư vừa thay đổi hoặc chưa đủ điều kiện. Hãy tải lại.');
      if ([53400, 53403, 53404, 53407, 53408, 53414, 53415, 53421, 54004, 54121].includes(code ?? 0))
        throw new HttpError(400, 'BILLING_VALIDATION_ERROR', 'Dữ liệu hóa đơn hoặc thanh toán không hợp lệ.');
      throw error;
    }
  }
}
