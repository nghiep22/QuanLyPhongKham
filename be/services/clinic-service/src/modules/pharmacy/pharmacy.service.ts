import { HttpError } from '../../shared/http/errors.js';
import type { PharmacyRepository } from './pharmacy.types.js';

function errorNumber(error: unknown): number | undefined {
  if (!error || typeof error !== 'object') return undefined;
  if ('number' in error && typeof error.number === 'number') return error.number;
  return 'originalError' in error ? errorNumber(error.originalError) : undefined;
}

export class PharmacyService {
  constructor(readonly repository: PharmacyRepository) {}

  async run<T>(operation: () => Promise<T>): Promise<T> {
    try { return await operation(); } catch (error) {
      const code = errorNumber(error);
      const rejections: Record<number, [string, string]> = {
        53329: ['PHARMACY_BATCH_UNAVAILABLE', 'Lô đã chọn không đúng thuốc hoặc không còn khả dụng. Tải lại và chọn lô khác.'],
        53331: ['PHARMACY_BATCH_EXPIRED', 'Lô đã hết hạn hoặc hết hạn trong ngày tại chi nhánh. Chọn lô còn hạn.'],
        53332: ['PHARMACY_STOCK_CHANGED', 'Tồn khả dụng không đủ. Tải lại tồn kho và điều chỉnh số lượng hoặc lô.'],
        53333: ['PHARMACY_FEFO_REQUIRED', 'Còn lô cùng thuốc có hạn dùng sớm hơn tại quầy. Cấp lô hạn gần trước.'],
        53334: ['PHARMACY_STOCK_CHANGED', 'Tồn kho vừa thay đổi. Tải lại tồn và đối chiếu lượng còn có thể cấp.'],
      };
      if (code !== undefined && rejections[code])
        throw new HttpError(422, ...rejections[code]);
      if (code === 53321 || code === 53330)
        throw new HttpError(409, 'PHARMACY_PRESCRIPTION_EXPIRED', 'Đơn thuốc đã hết hiệu lực theo ngày chi nhánh. Liên hệ bác sĩ để xử lý đơn phù hợp.');
      if (code === 53356)
        throw new HttpError(409, 'PHARMACY_ENCOUNTER_CANCELLED', 'Lượt khám đã hủy. Không cấp thuốc theo đơn này.');
      if (code === 53432)
        throw new HttpError(409, 'PHARMACY_INSURANCE_EXCEEDS_TOTAL', 'Phần bảo hiểm trên hóa đơn nháp lớn hơn tổng tiền sau khi trả thuốc. Thu ngân cần giảm phần bảo hiểm trước.');
      const returns: Record<number, [number, string, string]> = {
        54123: [409, 'MEDICINE_RETURN_NOT_HANDED_OVER', 'Thuốc chưa giao cho bệnh nhân. Dùng chức năng đảo cấp phát thay cho trả thuốc.'],
        54124: [422, 'MEDICINE_RETURN_QUANTITY_EXCEEDED', 'Số lượng trả vượt số bệnh nhân còn giữ. Tải lại và đối chiếu.'],
        54125: [409, 'MEDICINE_RETURN_INSURED', 'Hóa đơn có phần bảo hiểm nên chưa thể nhận trả tự động. Chưa có thay đổi nào được ghi; báo thu ngân xử lý riêng.'],
        54126: [422, 'MEDICINE_RETURN_LOCATION', 'Thuốc đã giao phải trả vào khu cách ly đang hoạt động của chi nhánh.'],
        54130: [409, 'PHARMACY_ALREADY_HANDED_OVER', 'Thuốc đã giao cho bệnh nhân. Dùng chức năng nhận trả thuốc.'],
      };
      if (code !== undefined && returns[code]) throw new HttpError(...returns[code]);
      if (code === 54140)
        throw new HttpError(404, 'PRESCRIPTION_ITEM_NOT_FOUND', 'Dòng thuốc không còn trong đơn. Tải lại đơn để xem nội dung mới nhất.');
      if (code === 54141)
        throw new HttpError(409, 'PRESCRIPTION_ITEM_CHANGED', 'Dòng thuốc vừa được thay đổi ở nơi khác. Tải lại đơn và đối chiếu trước khi sửa tiếp.');
      if (code === 53328)
        throw new HttpError(422, 'PHARMACY_QUANTITY_EXCEEDED', 'Số lượng cấp vượt số lượng còn lại của dòng kê. Nhập lại số lượng.');
      if (code === 51001 || code === 51002 || [53301, 53303, 53306, 53312].includes(code ?? 0))
        throw new HttpError(403, 'PHARMACY_FORBIDDEN', 'Bạn không có quyền thao tác tại chi nhánh hoặc đơn thuốc này.');
      if ([53902, 53903, 53905, 53907, 53908, 53911, 53913, 53914, 53915, 53916, 54122].includes(code ?? 0))
        throw new HttpError(404, 'PHARMACY_NOT_FOUND', 'Không tìm thấy tài nguyên nhà thuốc.');
      if (code === 53910 || code === 53923)
        throw new HttpError(409, 'PHARMACY_ALLERGY_CONFLICT', code === 53910
          ? 'Thuốc trùng dị ứng đã ghi nhận. Bác sĩ cần quyền override và lý do tối thiểu 10 ký tự.'
          : 'Thuốc trùng dị ứng đã ghi nhận. Dược sĩ cần xác nhận lại và nhập lý do tối thiểu 10 ký tự.');
      if ([2601, 2627, 53912, 53917, 53919, 53920, 53302, 53304, 53307, 53308, 53309, 53313,
        53314, 53315, 53317, 53318, 53319, 53320, 53321, 53322, 53323, 53325, 53326,
        53327, 53328, 53329, 53330, 53331, 53332, 53333, 53334, 53335, 53336, 53340,
        53341, 53342, 53344, 53345, 53347, 53348, 53353, 53354, 53355, 53922, 52045,
        52046, 52047, 52048, 52049, 52063, 52064, 52065, 52066, 54103, 54127].includes(code ?? 0))
        throw new HttpError(409, 'PHARMACY_CONFLICT',
          'Trạng thái đơn, lô hoặc tồn kho vừa thay đổi hoặc chưa đủ điều kiện. Hãy tải lại.');
      if ([53904, 53906, 53909, 53918, 53921, 53300, 53305, 53310, 53311, 53316, 53324,
        53337, 53338, 53343, 53346, 53352, 54121].includes(code ?? 0))
        throw new HttpError(400, 'PHARMACY_VALIDATION_ERROR', 'Dữ liệu nhà thuốc không hợp lệ.');
      throw error;
    }
  }
}
