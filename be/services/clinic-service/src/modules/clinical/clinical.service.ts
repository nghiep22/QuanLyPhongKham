import { HttpError } from '../../shared/http/errors.js';
import type { ClinicPrincipal } from '../identity/index.js';
import type {
  AmendmentInput, ClinicalNotesInput, ClinicalRepository, DiagnosisInput, EncounterStatus,
  CorrectResultInput, FinalizeResultInput, OrderServiceInput, VitalSignsInput,
} from './clinical.types.js';

function errorNumber(error: unknown): number | undefined {
  if (!error || typeof error !== 'object') return undefined;
  if ('number' in error && typeof error.number === 'number') return error.number;
  return 'originalError' in error ? errorNumber(error.originalError) : undefined;
}

function mapError(error: unknown): never {
  const code = errorNumber(error);
  if (code === 54108) throw new HttpError(422, 'PAYMENT_RECEIPT_REQUIRED', 'Cần đối chiếu phiếu có dấu đỏ đã thanh toán tại lễ tân trước khi khám.');
  if (code === 54109) throw new HttpError(409, 'CLINICAL_SERVICE_NOT_PAID', 'Dịch vụ chưa thanh toán đủ. Bệnh nhân cần đến lễ tân thanh toán và lấy dấu đỏ trước khi khám.');
  if (code === 54103) throw new HttpError(409, 'CLINICAL_PAYMENT_BUSY', 'Lễ tân đang xử lý khoản thanh toán. Tải lại trước khi bắt đầu khám.');
  if (code === 53930) {
    throw new HttpError(409, 'CLINICAL_VERSION_CONFLICT', 'Nội dung khám đã được cập nhật ở phiên khác. Tải lại để đối chiếu.');
  }
  if (code === 53256) {
    throw new HttpError(409, 'CLINICAL_QUEUE_NOT_CALLED', 'Số hàng đợi chưa được gọi. Hãy gọi số trước khi bắt đầu khám.');
  }
  if (code === 53265) {
    throw new HttpError(409, 'CLINICAL_QUEUE_BYPASS_REASON_REQUIRED', 'Ngoại lệ bắt đầu khám cần lý do tối thiểu 10 ký tự.');
  }
  if (code === 53266) {
    throw new HttpError(409, 'CLINICAL_QUEUE_ORDER_CONFLICT', 'Còn lượt ưu tiên hoặc FIFO đứng trước trong hàng đợi.');
  }
  if (code === 53270) {
    throw new HttpError(409, 'CLINICAL_QUEUE_TOO_EARLY', 'Chưa đến giờ gọi số của lượt khám.');
  }
  if (code === 53762) {
    throw new HttpError(409, 'CLINICAL_QUEUE_STATE_CONFLICT', 'Số đã đổi trạng thái. Tải lại hàng chờ.');
  }
  if (code === 53760) {
    throw new HttpError(400, 'CLINICAL_VALIDATION_ERROR', 'Lý do điều phối số không hợp lệ.');
  }
  if (code === 53267) {
    throw new HttpError(400, 'CLINICAL_RESULT_SCHEMA_MISMATCH', 'Kết quả không khớp schema của dịch vụ khi được chỉ định.');
  }
  if (code === 53238) {
    throw new HttpError(409, 'CLINICAL_PRIMARY_DIAGNOSIS_REQUIRED', 'Cần ghi một chẩn đoán chính trước khi hoàn tất lượt khám.');
  }
  if (code === 53239) {
    throw new HttpError(409, 'CLINICAL_SERVICES_INCOMPLETE', 'Còn dịch vụ chưa hoàn tất. Mở mục Chỉ định & kết quả để kiểm tra.');
  }
  if (code === 53240) {
    throw new HttpError(409, 'CLINICAL_DRAFT_PRESCRIPTION', 'Đơn thuốc còn ở bản nháp. Mở kê đơn để phát hành hoặc hủy đơn trước khi hoàn tất.');
  }
  if (code === 53282) throw new HttpError(409, 'ENCOUNTER_BILLING_BUSY', 'Nhà thuốc hoặc thu ngân đang xử lý lượt khám này. Hãy thử lại.');
  if (code === 53283) throw new HttpError(409, 'SERVICE_ORDER_NOT_CANCELLABLE', 'Chỉ hủy được chỉ định chưa có kết quả; công khám không hủy riêng. Hãy tải lại hồ sơ.');
  if (code === 53284) throw new HttpError(409, 'SERVICE_PAID_AT_REGISTRATION', 'Dịch vụ này đã thu cùng phí tiếp nhận. Cần hoàn phí tiếp nhận trước khi hủy.');
  if (code === 53285) throw new HttpError(409, 'SERVICE_RESULT_LOCKED', 'Chỉ đính chính được kết quả đã chốt khi lượt khám còn đang khám. Sau khi ký, bác sĩ bổ sung bằng phụ lục.');
  if (code === 53286) throw new HttpError(409, 'SERVICE_RESULT_CHANGED', 'Kết quả đã có phiên bản mới. Tải lại để đối chiếu trước khi đính chính.');
  if (code === 53287) throw new HttpError(403, 'SERVICE_RESULT_NOT_OWNED', 'Kỹ thuật viên chỉ đính chính kết quả do mình nhập. Hãy báo bác sĩ phụ trách.');
  if (code === 53281) throw new HttpError(422, 'SERVICE_ROOM_UNAVAILABLE', 'Phòng mặc định của dịch vụ không còn khả dụng. Liên hệ quản lý danh mục trước khi chỉ định.');
  if (code === 53271) {
    throw new HttpError(409, 'CLINICAL_SERVICE_NOT_PAID', 'Chỉ định chưa được quầy ghi nhận thanh toán.');
  }
  if (code === 51002 || [53219, 53222, 53224, 53226, 53230, 53236, 53241, 53249,
    53259, 53260, 53261, 53264].includes(code ?? 0)) {
    throw new HttpError(403, 'CLINICAL_FORBIDDEN', 'Bạn không có quyền thực hiện thao tác lâm sàng này.');
  }
  if ([53801, 53802, 53803, 53804, 53806].includes(code ?? 0)) {
    throw new HttpError(404, 'CLINICAL_RESOURCE_NOT_FOUND', 'Không tìm thấy lượt khám hoặc tài nguyên lâm sàng.');
  }
  if ([2601, 2627, 53220, 53223, 53225, 53227, 53228, 53231, 53234, 53235, 53237,
    53244, 53245, 53246, 53247, 53250, 53251, 53262, 53263,
    52031, 52032, 52033, 52035, 52036, 52037].includes(code ?? 0)) {
    throw new HttpError(409, 'CLINICAL_STATE_CONFLICT', 'Trạng thái hồ sơ vừa thay đổi hoặc chưa đủ điều kiện.');
  }
  if ([53221, 53229, 53232, 53233, 53242, 53243, 53248, 53257, 53258, 53805].includes(code ?? 0)) {
    throw new HttpError(400, 'CLINICAL_VALIDATION_ERROR', 'Dữ liệu lâm sàng không hợp lệ.');
  }
  throw error;
}

export class ClinicalService {
  constructor(private readonly repository: ClinicalRepository) {}

  async careWorkspace(actor: ClinicPrincipal, requestId: string) {
    try { return await this.repository.careWorkspace(actor, requestId); } catch (error) { mapError(error); }
  }
  async branches(actor: ClinicPrincipal, requestId: string) {
    try { return await this.repository.branches(actor, requestId); } catch (error) { mapError(error); }
  }
  async list(actor: ClinicPrincipal, branchPublicId: string, statuses: EncounterStatus[], query: string | undefined, requestId: string) {
    try { return await this.repository.list(actor, branchPublicId, statuses, query, requestId); } catch (error) { mapError(error); }
  }
  async nextQueueTicket(actor: ClinicPrincipal, branchPublicId: string, requestId: string) {
    try { return await this.repository.nextQueueTicket(actor, branchPublicId, requestId); }
    catch (error) { mapError(error); }
  }
  async get(actor: ClinicPrincipal, encounterPublicId: string, requestId: string) {
    try { return await this.repository.get(actor, encounterPublicId, requestId); } catch (error) { mapError(error); }
  }
  async queueAction(actor: ClinicPrincipal, encounterPublicId: string, action: 'SKIP' | 'RECALL',
    reason: string, requestId: string) {
    try { return await this.repository.queueAction(actor, encounterPublicId, action, reason, requestId); }
    catch (error) { mapError(error); }
  }
  async start(actor: ClinicPrincipal, encounterPublicId: string, roomPublicId: string | null,
    queueBypassReason: string | null, requestId: string, paymentReceiptChecked = false) {
    try { await this.repository.start(actor, encounterPublicId, roomPublicId, queueBypassReason, requestId, paymentReceiptChecked); }
    catch (error) { mapError(error); }
  }
  async updateNotes(actor: ClinicPrincipal, encounterPublicId: string, input: ClinicalNotesInput,
    expectedRowVersion: string, requestId: string) {
    try { await this.repository.updateNotes(actor, encounterPublicId, input, expectedRowVersion, requestId); }
    catch (error) { mapError(error); }
  }
  async addVitalSigns(actor: ClinicPrincipal, encounterPublicId: string, input: VitalSignsInput, requestId: string) {
    try { return await this.repository.addVitalSigns(actor, encounterPublicId, input, requestId); } catch (error) { mapError(error); }
  }
  async addDiagnosis(actor: ClinicPrincipal, encounterPublicId: string, input: DiagnosisInput, requestId: string) {
    try { return await this.repository.addDiagnosis(actor, encounterPublicId, input, requestId); } catch (error) { mapError(error); }
  }
  async updateDiagnosis(actor: ClinicPrincipal, encounterPublicId: string, diagnosisPublicId: string,
    input: DiagnosisInput & { reason: string }, expectedRowVersion: string, requestId: string) {
    try { await this.repository.updateDiagnosis(actor, encounterPublicId, diagnosisPublicId, input, expectedRowVersion, requestId); }
    catch (error) { mapError(error); }
  }
  async orderService(actor: ClinicPrincipal, encounterPublicId: string, input: OrderServiceInput, requestId: string) {
    try { return await this.repository.orderService(actor, encounterPublicId, input, requestId); } catch (error) { mapError(error); }
  }
  async cancelServiceOrder(actor: ClinicPrincipal, encounterPublicId: string, servicePublicId: string,
    reason: string, expectedRowVersion: string, requestId: string) {
    try { await this.repository.cancelServiceOrder(actor, encounterPublicId, servicePublicId, reason, expectedRowVersion, requestId); }
    catch (error) { mapError(error); }
  }
  async correctResult(actor: ClinicPrincipal, servicePublicId: string, input: CorrectResultInput, requestId: string) {
    try { return await this.repository.correctResult(actor, servicePublicId, input, requestId); } catch (error) { mapError(error); }
  }
  async finalizeResult(actor: ClinicPrincipal, servicePublicId: string, input: FinalizeResultInput, requestId: string) {
    try { return await this.repository.finalizeResult(actor, servicePublicId, input, requestId); } catch (error) { mapError(error); }
  }
  async complete(actor: ClinicPrincipal, encounterPublicId: string, requestId: string) {
    try { await this.repository.complete(actor, encounterPublicId, requestId); } catch (error) { mapError(error); }
  }
  async sign(actor: ClinicPrincipal, encounterPublicId: string, requestId: string) {
    try { return await this.repository.sign(actor, encounterPublicId, requestId); } catch (error) { mapError(error); }
  }
  async releaseToPatient(actor: ClinicPrincipal, encounterPublicId: string, requestId: string) {
    try { await this.repository.releaseToPatient(actor, encounterPublicId, requestId); } catch (error) { mapError(error); }
  }
  async amend(actor: ClinicPrincipal, encounterPublicId: string, input: AmendmentInput, requestId: string) {
    try { return await this.repository.amend(actor, encounterPublicId, input, requestId); } catch (error) { mapError(error); }
  }
  async patientHistory(actor: ClinicPrincipal, patientPublicId: string, requestId: string) {
    try { return await this.repository.patientHistory(actor, patientPublicId, requestId); } catch (error) { mapError(error); }
  }
  async patientRecord(actor: ClinicPrincipal, patientPublicId: string, encounterPublicId: string, requestId: string) {
    try { return await this.repository.patientRecord(actor, patientPublicId, encounterPublicId, requestId); }
    catch (error) { mapError(error); }
  }
}
