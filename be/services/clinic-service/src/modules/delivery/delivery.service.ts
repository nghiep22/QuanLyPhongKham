import { HttpError } from '../../shared/http/errors.js';
import type { ClinicPrincipal } from '../identity/index.js';
import type { DeliveryFilter, DeliveryRepository } from './delivery.types.js';

function errorNumber(error: unknown): number | undefined {
  if (!error || typeof error !== 'object') return undefined;
  if ('number' in error && typeof error.number === 'number') return error.number;
  return 'originalError' in error ? errorNumber(error.originalError) : undefined;
}
function mapError(error: unknown): never {
  const code = errorNumber(error);
  if (code === 51002) throw new HttpError(403, 'FORBIDDEN', 'Bạn không có quyền quản lý xử lý nền.');
  if (code === 53980) throw new HttpError(400, 'DELIVERY_INVALID', 'Thông tin xử lý nền không hợp lệ.');
  if (code === 53981) throw new HttpError(404, 'DELIVERY_EVENT_NOT_FOUND', 'Không tìm thấy sự kiện.');
  if (code === 53982) throw new HttpError(409, 'DELIVERY_EVENT_CONFLICT', 'Tác vụ không còn ở trạng thái có thể xử lý.');
  if (code === 53983) throw new HttpError(409, 'DELIVERY_NOTIFICATION_STALE', 'Thông báo không còn phù hợp với lịch hẹn hoặc địa chỉ nhận hiện tại.');
  throw error;
}

export class DeliveryService {
  constructor(private readonly repository: DeliveryRepository) {}
  async workspace(actor: ClinicPrincipal, filter: DeliveryFilter, requestId: string) {
    try { return await this.repository.workspace(actor, filter, requestId); } catch (error) { mapError(error); }
  }
  async retryOutbox(actor: ClinicPrincipal, eventId: string, reason: string, requestId: string) {
    try { return await this.repository.retryOutbox(actor, eventId, reason, requestId); } catch (error) { mapError(error); }
  }
  async retryNotification(actor: ClinicPrincipal, notificationId: string, reason: string, requestId: string) {
    try { return await this.repository.retryNotification(actor, notificationId, reason, requestId); } catch (error) { mapError(error); }
  }
  async resolveNotification(actor: ClinicPrincipal, notificationId: string, reason: string, requestId: string) {
    try { return await this.repository.resolveNotification(actor, notificationId, reason, requestId); } catch (error) { mapError(error); }
  }
}
