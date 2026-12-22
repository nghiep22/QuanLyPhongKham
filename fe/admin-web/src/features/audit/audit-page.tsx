import { useWorkingBranch } from '../../shared/use-working-branch'
import { ApiClientError } from '@clinic/generated-api-client'
import type { AuditEvent } from '@clinic/generated-api-types'
import { useQuery } from '@tanstack/react-query'
import { useState } from 'react'
import { apiClient } from '../../shared/api/client'
import { CollapsiblePanel } from '../../shared/ui/collapsible-panel'
import { normalizePrintTimeZone } from '../../shared/printing/formatters'

const actions = [
  ['QUEUE_TICKET_CALLED', 'Gọi số'], ['QUEUE_TICKET_RECALLED', 'Gọi lại số'],
  ['QUEUE_TICKET_SKIPPED', 'Bỏ qua số'], ['APPOINTMENT_CHECKED_IN', 'Check-in lịch hẹn'],
  ['QUEUE_SESSION_CLOSED', 'Kết ca hàng đợi'], ['QUEUE_SESSION_REOPENED', 'Mở lại phiên'],
  ['QUEUE_SESSION_AUTO_REOPENED', 'Tự mở lại khi tiếp nhận'],
  ['WALK_IN_ENCOUNTER_CREATED', 'Tiếp nhận walk-in'], ['ENCOUNTER_STARTED', 'Bắt đầu khám'],
  ['ENCOUNTER_CANCELLED', 'Hủy lượt khám'], ['ENCOUNTER_COMPLETED', 'Hoàn tất khám'],
  ['INVOICE_ISSUED', 'Phát hành hóa đơn'], ['PAYMENT_RECORDED', 'Ghi nhận thanh toán'],
] as const
const labels = new Map<string, string>(actions)

function localDate(value: Date) {
  return `${value.getFullYear()}-${String(value.getMonth() + 1).padStart(2, '0')}-${String(value.getDate()).padStart(2, '0')}`
}
function initialRange() {
  const to = new Date(); const from = new Date(to)
  from.setDate(from.getDate() - 6)
  return { from: localDate(from), to: localDate(to) }
}
function message(error: unknown) {
  if (!(error instanceof ApiClientError)) return 'Không thể kết nối hệ thống nhật ký.'
  if (error.status === 403) return 'Bạn chưa được cấp quyền xem nhật ký của chi nhánh này.'
  return error.message
}
function eventTime(event: AuditEvent, timeZone: string | undefined) {
  return new Intl.DateTimeFormat('vi-VN', { dateStyle: 'short', timeStyle: 'medium', timeZone: normalizePrintTimeZone(timeZone) })
    .format(new Date(event.occurredAtUtc))
}

export function AuditPage() {
  const [range, setRange] = useState(initialRange)
  const [actionCode, setActionCode] = useState('')
  const [page, setPage] = useState(1)
  const branches = useQuery({ queryKey: ['audit-branches'], queryFn: () => apiClient.audit.branches() })
  const [branchId, setBranchId] = useWorkingBranch(branches.data?.data)
  const selectedBranchId = branches.data?.data.some((branch) => branch.publicId === branchId)
    ? branchId : branches.data?.data[0]?.publicId ?? ''
  const selectedBranch = branches.data?.data.find((branch) => branch.publicId === selectedBranchId)
  const days = (Date.parse(`${range.to}T00:00:00Z`) - Date.parse(`${range.from}T00:00:00Z`)) / 86_400_000
  const validRange = Number.isFinite(days) && days >= 0 && days <= 30
  const events = useQuery({
    queryKey: ['audit-events', selectedBranchId, range.from, range.to, actionCode, page],
    queryFn: () => apiClient.audit.events({ branchPublicId: selectedBranchId, ...range,
      ...(actionCode ? { actionCode } : {}), page, pageSize: 50 }),
    enabled: Boolean(selectedBranchId) && validRange,
  })
  const data = events.data?.data
  const totalPages = Math.min(100, Math.max(1, Math.ceil((data?.total ?? 0) / 50)))

  return <><header><div><span className="eyebrow">GIÁM SÁT VẬN HÀNH</span><h1>Nhật ký vận hành</h1>
    <p>Tra cứu ai đã thực hiện thao tác, trên đối tượng nào và vào thời điểm nào. Nội dung hồ sơ và lý do chi tiết không hiển thị ở đây.</p>
  </div></header>
    {branches.isLoading ? <div className="page-state panel">Đang tải phạm vi nhật ký…</div>
      : branches.error ? <div className="page-state error-state">{message(branches.error)}</div>
        : !branches.data?.data.length ? <div className="page-state panel">Tài khoản chưa được cấp quyền xem nhật ký chi nhánh.</div>
          : <><section className="panel audit-filters" aria-label="Bộ lọc nhật ký">
            <label>Chi nhánh<select value={selectedBranchId} onChange={(event) => { setBranchId(event.target.value); setPage(1) }}>
              {branches.data.data.map((branch) => <option key={branch.publicId} value={branch.publicId}>
                {branch.name}{branch.isActive ? '' : ' (đã ngừng hoạt động)'}</option>)}</select></label>
            <label>Từ ngày<input type="date" value={range.from} onChange={(event) => { setRange({ ...range, from: event.target.value }); setPage(1) }} /></label>
            <label>Đến ngày<input type="date" value={range.to} onChange={(event) => { setRange({ ...range, to: event.target.value }); setPage(1) }} /></label>
            <label>Hoạt động<select value={actionCode} onChange={(event) => { setActionCode(event.target.value); setPage(1) }}>
              <option value="">Tất cả</option>{actions.map(([code, label]) => <option key={code} value={code}>{label}</option>)}
            </select></label>
            <p>Khoảng ngày theo múi giờ chi nhánh ({selectedBranch?.timezoneName}); thời điểm trong bảng hiển thị theo giờ chi nhánh.</p>
            {!validRange && <div className="form-error" role="alert">Chọn khoảng ngày hợp lệ, tối đa 31 ngày.</div>}
          </section>
          {validRange && (events.isLoading ? <div className="page-state panel">Đang tải nhật ký…</div>
            : events.error ? <div className="page-state error-state">{message(events.error)}</div>
              : data && <CollapsiblePanel title="Hoạt động đã ghi nhận" detail={`${data.total.toLocaleString('vi-VN')} sự kiện trong khoảng đã chọn`} className="audit-results" scrollable>
                {data.total > 5_000 && <p className="audit-limit-note">Chỉ duyệt được 5.000 sự kiện mới nhất. Thu hẹp khoảng ngày hoặc chọn hoạt động để xem sự kiện cũ hơn.</p>}
                {data.items.length ? <div className="audit-table-wrap"><table className="audit-table"><thead><tr>
                  <th scope="col">Thời điểm</th><th scope="col">Thao tác</th><th scope="col">Người thực hiện</th>
                  <th scope="col">Đối tượng</th><th scope="col">Mã truy vết</th>
                </tr></thead><tbody>{data.items.map((event) => <tr key={event.id}>
                  <td><time dateTime={event.occurredAtUtc} title={`UTC: ${event.occurredAtUtc}`}>{eventTime(event, selectedBranch?.timezoneName)}</time></td><td><strong>{labels.get(event.actionCode) ?? event.actionCode}</strong>
                    {labels.has(event.actionCode) && <small>{event.actionCode}</small>}</td>
                  <td>{event.actorName ?? 'Hệ thống'}</td><td><span>{event.entityType}</span><code>{event.entityId}</code></td>
                  <td><code>{event.requestId ?? '—'}</code></td>
                </tr>)}</tbody></table></div> : <div className="empty-column">Không có sự kiện trong bộ lọc này.</div>}
                <div className="audit-pagination"><span>Trang {page} / {totalPages}</span>
                  <button type="button" className="secondary" disabled={page <= 1} onClick={() => setPage(page - 1)}>Trang trước</button>
                  <button type="button" className="secondary" disabled={page >= totalPages || page >= 100}
                    onClick={() => setPage(page + 1)}>Trang sau</button></div>
              </CollapsiblePanel>)}</>}
  </>
}
