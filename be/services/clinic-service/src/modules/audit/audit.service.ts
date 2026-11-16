import { HttpError } from '../../shared/http/errors.js';
import type { ClinicPrincipal } from '../identity/index.js';
import type { AuditFilter, AuditRepository } from './audit.types.js';

function errorNumber(error: unknown): number | undefined {
  if (!error || typeof error !== 'object') return undefined;
  if ('number' in error && typeof error.number === 'number') return error.number;
  return 'originalError' in error ? errorNumber(error.originalError) : undefined;
}

function mapError(error: unknown): never {
  const code = errorNumber(error);
  if (code === 51002) throw new HttpError(403, 'FORBIDDEN', 'Bạn không có quyền xem nhật ký tại chi nhánh này.');
  if (code === 53750) throw new HttpError(404, 'AUDIT_BRANCH_NOT_FOUND', 'Không tìm thấy chi nhánh.');
  if (code === 53960) throw new HttpError(400, 'AUDIT_FILTER_INVALID', 'Bộ lọc nhật ký không hợp lệ hoặc vượt quá 31 ngày.');
  throw error;
}

export class AuditService {
  constructor(private readonly repository: AuditRepository) {}

  async branches(actor: ClinicPrincipal, requestId: string) {
    try { return await this.repository.branches(actor, requestId); } catch (error) { mapError(error); }
  }
  async events(actor: ClinicPrincipal, filter: AuditFilter, requestId: string) {
    try { return await this.repository.events(actor, filter, requestId); } catch (error) { mapError(error); }
  }
}
