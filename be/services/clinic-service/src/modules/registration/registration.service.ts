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
  if (code === 51002) throw new HttpError(403, 'FORBIDDEN', 'Không có quyền tiếp nhận tại chi nhánh này.');
  if ([53810, 53813].includes(code ?? 0))
    throw new HttpError(400, 'REGISTRATION_VALIDATION_ERROR', error instanceof Error ? error.message : 'Thông tin đăng ký không hợp lệ.');
  if ([53811, 53812, 53815, 53817, 53818, 53819, 53820, 53822, 53823, 53208, 53209, 53210, 53211,
    53214, 53215, 53216, 53217, 53218, 53268, 53269].includes(code ?? 0))
    throw new HttpError(409, 'REGISTRATION_STATE_CONFLICT', error instanceof Error ? error.message : 'Lịch, số hoặc slot đã thay đổi.');
  if (code === 53814) throw new HttpError(409, 'IDEMPOTENCY_KEY_REUSED', 'Yêu cầu đã dùng với dữ liệu khác.');
  if (code === 53816) throw new HttpError(409, 'REGISTRATION_BUSY', 'Quầy đang xử lý giao dịch khác. Hãy thử lại.');
  throw error;
}

export class RegistrationService {
  constructor(private readonly repository = new SqlRegistrationRepository()) {}
  async servicePrepayments(actor: ClinicPrincipal, branchPublicId: string, requestId: string) {
    try { return await this.repository.servicePrepayments(actor, branchPublicId, requestId); }
    catch (error) { mapError(error); }
  }
  async recordServicePrepayment(actor: ClinicPrincipal, servicePublicId: string,
    input: { method: RegisterArrivalInput['paymentMethod']; externalTransactionId?: string | null },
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
