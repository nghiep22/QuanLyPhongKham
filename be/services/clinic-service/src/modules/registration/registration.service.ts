import { HttpError } from '../../shared/http/errors.js';
import type { ClinicPrincipal } from '../identity/index.js';
import { SqlRegistrationRepository } from './registration.repository.js';
import type { ArrivalChannel, IssueArrivalInput, RegisterArrivalInput } from './registration.types.js';

function errorNumber(error: unknown): number | undefined {
  if (!error || typeof error !== 'object') return undefined;
  if ('number' in error && typeof error.number === 'number') return error.number;
  return 'originalError' in error ? errorNumber(error.originalError) : undefined;
}

function mapError(error: unknown): never {
  const code = errorNumber(error);
  const medicineErrors: Record<number, [number, string, string]> = {
    54101: [404, 'MEDICINE_PAYMENT_NOT_FOUND', 'Không tìm thấy phiếu soạn thuốc hoặc khoản thu tại chi nhánh.'],
    54102: [400, 'MEDICINE_PAYMENT_INVALID', 'Thông tin thanh toán hoặc hoàn tiền không hợp lệ.'],
    54103: [409, 'MEDICINE_PAYMENT_BUSY', 'Giao dịch đang được xử lý. Thử lại cùng thông tin.'],
    54104: [409, 'IDEMPOTENCY_KEY_REUSED', 'Khóa thử lại đã được dùng với dữ liệu khác.'],
    54105: [409, 'MEDICINE_PAYMENT_STATE_CONFLICT', 'Phiên chưa soạn xong, đơn đã hủy/hết hạn, thuốc đã giao hoặc hóa đơn đã phát hành. Tải lại để đối chiếu.'],
    54106: [409, 'MEDICINE_ALREADY_PAID', 'Đã ghi nhận thanh toán. Tải lại để in phiếu thu.'],
    54107: [422, 'MEDICINE_PRICE_CHANGED', 'Số tiền cần thu đã thay đổi. Tải lại và đối chiếu trước khi xác nhận.'],
    54108: [422, 'PAYMENT_RECEIPT_REQUIRED', 'Cần đối chiếu phiếu có dấu đỏ đã thanh toán tại lễ tân.'],
    54109: [409, 'MEDICINE_NOT_PAID', 'Chưa thanh toán đủ hoặc phiếu không khớp. Đến lễ tân thanh toán, lấy dấu đỏ rồi mới nhận thuốc.'],
    54110: [422, 'MEDICINE_REFUND_EXCEEDED', 'Số tiền hoàn vượt số còn được hoàn.'],
    54111: [409, 'MEDICINE_BATCH_NO_LONGER_SAFE', 'Lô thuốc đã hết hạn hoặc không còn khả dụng sau khi soạn. Không giao thuốc; đối chiếu hoàn tiền và soạn lại.'],
    54112: [409, 'PHARMACY_ALLERGY_CONFLICT', 'Có cảnh báo dị ứng hiện tại. Dược sĩ cần quyền xác nhận và lý do tối thiểu 10 ký tự trước khi giao thuốc.'],
  };
  if (code !== undefined && medicineErrors[code]) throw new HttpError(...medicineErrors[code]);
  if (code === 53824) throw new HttpError(422, 'REGISTRATION_PRICE_CHANGED',
    'Số tiền đã thay đổi. Chưa ghi khoản thu này; tải lại và đối chiếu đúng số tiền trước khi xác nhận.');
  if (code === 51002) throw new HttpError(403, 'FORBIDDEN', 'Không có quyền tiếp nhận tại chi nhánh này.');
  if (code === 53803) throw new HttpError(404, 'SERVICE_ORDER_NOT_FOUND', 'Chỉ định không tồn tại. Hãy tải lại danh sách.');
  if (code === 53813) throw new HttpError(400, 'PATIENT_IDENTITY_MISMATCH',
    'Giấy tờ khi phát số không khớp hồ sơ được chọn, hoặc hồ sơ không đúng lịch hẹn. Đối chiếu lại trước khi thu tiền.');
  if (code === 53810) throw new HttpError(400, 'REGISTRATION_VALIDATION_ERROR',
    'Thông tin đăng ký không hợp lệ. Kiểm tra hồ sơ, chi nhánh, giấy tờ và thông tin thanh toán.');
  if ([53811, 53812, 53815, 53817, 53818, 53819, 53820, 53822, 53823, 53208, 53209, 53210, 53211,
    53214, 53215, 53216, 53217, 53218, 53268, 53269].includes(code ?? 0))
    throw new HttpError(409, 'REGISTRATION_STATE_CONFLICT', registrationConflictMessage(code!));
  if (code === 53814) throw new HttpError(409, 'IDEMPOTENCY_KEY_REUSED', 'Yêu cầu đã dùng với dữ liệu khác.');
  if (code === 53816) throw new HttpError(409, 'REGISTRATION_BUSY', 'Quầy đang xử lý giao dịch khác. Hãy thử lại.');
  throw error;
}

function registrationConflictMessage(code: number): string {
  const messages: Record<number, string> = {
    53811: 'Lịch hẹn không thể tiếp nhận trong ngày hoặc ngoài giờ check-in cho phép.',
    53812: 'Số tiếp nhận đã thay đổi trạng thái. Tải lại hàng chờ trước khi thao tác.',
    53815: 'Lịch hẹn đã có số tiếp nhận. Kiểm tra hàng chờ để dùng số đã cấp.',
    53817: 'Phiên hàng đợi đã kết ca. Tải lại trạng thái tiếp nhận.',
    53818: 'Dịch vụ chưa có phí tiếp nhận hợp lệ. Kiểm tra lại giá dịch vụ.',
    53819: 'Khoản thu đã được đối trừ vào hóa đơn. Hoàn tiền tại phân hệ Thu ngân.',
    53820: 'Số tiền hoàn vượt số còn được hoàn. Đối chiếu khoản thu trước khi thử lại.',
    53822: 'Chỉ định đã được thu tiền. Tải lại danh sách để đối chiếu và in phiếu thu.',
    53823: 'Chỉ định không còn chờ thu tiền. Tải lại trạng thái trước khi tiếp tục.',
    53268: 'Chưa có phòng đang nhận dịch vụ hoặc bác sĩ phụ trách đã thay đổi. Hãy tải lại.',
  };
  return messages[code] ?? 'Thông tin hồ sơ, lịch hẹn hoặc phòng tiếp nhận đã thay đổi. Hãy tải lại để đối chiếu.';
}

export class RegistrationService {
  constructor(private readonly repository = new SqlRegistrationRepository()) {}
  async medicinePayments(...args: Parameters<SqlRegistrationRepository['medicinePayments']>) {
    try { return await this.repository.medicinePayments(...args); } catch (error) { mapError(error); }
  }
  async payMedicine(...args: Parameters<SqlRegistrationRepository['payMedicine']>) {
    try { return await this.repository.payMedicine(...args); } catch (error) { mapError(error); }
  }
  async refundMedicine(...args: Parameters<SqlRegistrationRepository['refundMedicine']>) {
    try { return await this.repository.refundMedicine(...args); } catch (error) { mapError(error); }
  }
  async handoverMedicine(...args: Parameters<SqlRegistrationRepository['handoverMedicine']>) {
    try { return await this.repository.handoverMedicine(...args); } catch (error) { mapError(error); }
  }
  async servicePrepayments(actor: ClinicPrincipal, branchPublicId: string, query: string | undefined, requestId: string) {
    try { return await this.repository.servicePrepayments(actor, branchPublicId, query, requestId); }
    catch (error) { mapError(error); }
  }
  async recordServicePrepayment(actor: ClinicPrincipal, servicePublicId: string,
    input: { method: RegisterArrivalInput['paymentMethod']; externalTransactionId?: string | null; expectedAmount?: number },
    key: string, requestId: string) {
    try { return await this.repository.recordServicePrepayment(actor, servicePublicId, input, key, requestId); }
    catch (error) { mapError(error); }
  }
  async list(actor: ClinicPrincipal, branchPublicId: string, requestId: string) {
    try { return await this.repository.list(actor, branchPublicId, requestId); } catch (error) { mapError(error); }
  }
  async issue(actor: ClinicPrincipal, input: IssueArrivalInput, key: string, requestId: string) {
    try { return await this.repository.issue(actor, input, key, requestId); } catch (error) { mapError(error); }
  }
  async callNext(actor: ClinicPrincipal, branchPublicId: string, channel: ArrivalChannel, requestId: string) {
    try { return await this.repository.callNext(actor, branchPublicId, channel, requestId); } catch (error) { mapError(error); }
  }
  async recall(actor: ClinicPrincipal, arrivalId: string, requestId: string) {
    try { await this.repository.recall(actor, arrivalId, requestId); return { status: 'CALLED' as const }; }
    catch (error) { mapError(error); }
  }
  async defer(actor: ClinicPrincipal, arrivalId: string, requestId: string) {
    try { await this.repository.defer(actor, arrivalId, requestId); return { status: 'WAITING' as const }; }
    catch (error) { mapError(error); }
  }
  async register(actor: ClinicPrincipal, arrivalId: string, input: RegisterArrivalInput, key: string,
    requestId: string) {
    try { return await this.repository.register(actor, arrivalId, input, key, requestId); }
    catch (error) { mapError(error); }
  }
  async cancel(actor: ClinicPrincipal, arrivalId: string, reason: string, requestId: string) {
    try { await this.repository.cancel(actor, arrivalId, reason, requestId); return { status: 'CANCELLED' as const }; }
    catch (error) { mapError(error); }
  }
  async refund(actor: ClinicPrincipal, arrivalId: string, input: {
    amount: number; method: RegisterArrivalInput['paymentMethod']; externalTransactionId?: string | null; reason: string;
  }, key: string, requestId: string) {
    try { return await this.repository.refund(actor, arrivalId, input, key, requestId); }
    catch (error) { mapError(error); }
  }
}
