import { ApiClientError } from '@clinic/generated-api-client'
import type { DeliveryItem } from '@clinic/generated-api-types'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useState } from 'react'
import { apiClient } from '../../shared/api/client'
import { CollapsiblePanel } from '../../shared/ui/collapsible-panel'
import { useAuth } from '../auth/auth-context'
import { getAdminAccess } from '../auth/admin-access'

type Kind = 'OUTBOX' | 'NOTIFICATION'
type State = 'DEAD' | 'RETRYING'
type Action = 'RETRY' | 'RESOLVE'
const eventLabels: Record<string, string> = {
  APPOINTMENT_CREATED: 'Lịch hẹn được tạo', APPOINTMENT_CONFIRMED: 'Lịch hẹn được xác nhận',
  APPOINTMENT_CANCELLED: 'Lịch hẹn bị hủy', APPOINTMENT_RESCHEDULED: 'Lịch hẹn được đổi',
  APPOINTMENT_REMINDER_DUE: 'Nhắc lịch hẹn',
}
function time(value: string | null) {
  return value ? `${new Intl.DateTimeFormat('vi-VN', { dateStyle: 'short', timeStyle: 'medium', timeZone: 'UTC' })
    .format(new Date(value))} UTC` : '—'
}
function errorMessage(error: unknown) {
  if (!(error instanceof ApiClientError)) return 'Không thể kết nối hệ thống xử lý nền.'
  if (error.status === 403) return 'Bạn chưa được cấp quyền cho thao tác này.'
  if (error.code === 'DELIVERY_NOTIFICATION_STALE') return 'Thông báo không còn phù hợp với lịch hẹn hoặc liên hệ hiện tại. Không thể gửi lại.'
  if (error.status === 409) return 'Trạng thái tác vụ đã thay đổi. Hãy tải lại danh sách.'
  return error.message
}

export function DeliveryPage() {
  const { user } = useAuth()
  const { canRetryDelivery, canResolveDelivery } = getAdminAccess(user)
  const queryClient = useQueryClient()
  const [kind, setKind] = useState<Kind>('OUTBOX')
  const [state, setState] = useState<State>('DEAD')
  const [page, setPage] = useState(1)
  const [selected, setSelected] = useState<DeliveryItem | null>(null)
  const [selectedAction, setSelectedAction] = useState<Action>('RETRY')
  const [reason, setReason] = useState('')
  const [verified, setVerified] = useState(false)
  const [success, setSuccess] = useState('')
  const workspace = useQuery({
    queryKey: ['delivery-workspace', kind, state, page],
    queryFn: () => apiClient.delivery.workspace({ kind, state, page, pageSize: 25 }),
    refetchInterval: 30_000,
  })
  const retry = useMutation({
    mutationFn: async (input: { id: string; kind: Kind; action: Action; reason: string }) => {
      if (input.action === 'RESOLVE') {
        const response = await apiClient.delivery.resolveNotification(input.id, { reason: input.reason })
        return response.data
      }
      const response = input.kind === 'OUTBOX'
        ? await apiClient.delivery.retryOutbox(input.id, { reason: input.reason })
        : await apiClient.delivery.retryNotification(input.id, { reason: input.reason })
      return response.data
    },
    onSuccess: async (response, input) => {
      setSelected(null); setReason(''); setVerified(false)
      setSuccess(input.action === 'RESOLVE'
        ? `Đã đóng thông báo ${response.id}. Lý do được lưu trong audit.`
        : `Đã đưa tác vụ ${response.id} vào hàng xử lý. Trạng thái sẽ được cập nhật khi worker chạy.`)
      await queryClient.invalidateQueries({ queryKey: ['delivery-workspace'] })
    },
  })
  const data = workspace.data?.data
  const totalPages = Math.min(100, Math.max(1, Math.ceil((data?.total ?? 0) / 25)))
  const chooseKind = (value: Kind) => { setKind(value); setPage(1); setSelected(null); setSuccess('') }
  const chooseState = (value: State) => { setState(value); setPage(1); setSelected(null); setSuccess('') }
  const startAction = (item: DeliveryItem, action: Action) => {
    retry.reset(); setSelected(item); setSelectedAction(action); setReason(''); setVerified(false); setSuccess('')
  }

  return <><header><div><span className="eyebrow">GIÁM SÁT VẬN HÀNH</span><h1>Xử lý nền</h1>
    <p>Theo dõi sự kiện đồng bộ và thông báo đang thử lại hoặc đã dừng sau nhiều lần lỗi. Danh sách không chứa nội dung gửi và thông tin người nhận.</p>
  </div></header>
    {workspace.isLoading ? <div className="page-state panel">Đang tải trạng thái xử lý nền…</div>
      : workspace.error ? <div className="page-state error-state">{errorMessage(workspace.error)}</div>
        : data && <>
          <section className="panel delivery-overview" aria-label="Tổng hợp xử lý nền">
            <div><span>Sự kiện chờ xử lý</span><strong>{data.counts.outboxPending.toLocaleString('vi-VN')}</strong>
              <small>{data.counts.outboxRetrying} đang thử lại · {data.counts.outboxDead} đã dừng</small></div>
            <div><span>Thông báo chờ gửi</span><strong>{data.counts.notificationPending.toLocaleString('vi-VN')}</strong>
              <small>{data.counts.notificationRetrying} đang thử lại · {data.counts.notificationDead} đã dừng</small></div>
          </section>
          <section className="panel audit-results">
            <div className="detail-heading"><div><h2>Việc cần theo dõi</h2><p>{data.total.toLocaleString('vi-VN')} mục trong bộ lọc.</p></div></div>
            <div className="delivery-filters" aria-label="Bộ lọc xử lý nền">
              <label>Loại<select value={kind} disabled={retry.isPending} onChange={(event) => chooseKind(event.target.value as Kind)}>
                <option value="OUTBOX">Sự kiện đồng bộ</option><option value="NOTIFICATION">Thông báo</option>
              </select></label>
              <label>Trạng thái<select value={state} disabled={retry.isPending} onChange={(event) => chooseState(event.target.value as State)}>
                <option value="DEAD">Đã dừng</option><option value="RETRYING">Đang thử lại</option>
              </select></label>
              <button type="button" className="secondary" onClick={() => void workspace.refetch()} disabled={workspace.isFetching}>
                {workspace.isFetching ? 'Đang cập nhật…' : 'Làm mới'}</button>
            </div>
            {success && <div className="form-success" role="status">{success}</div>}
            {data.total > 2_500 && <p className="audit-limit-note">Chỉ duyệt được 2.500 mục mới nhất. Hãy xử lý các mục gần đây trước.</p>}
            {data.items.length ? <div className="audit-table-wrap"><table className="audit-table"><thead><tr>
              <th scope="col">Mã truy vết</th><th scope="col">Loại</th><th scope="col">Tạo lúc</th>
              <th scope="col">Số lần thử</th><th scope="col">{state === 'DEAD' ? 'Dừng lúc' : 'Thử lại lúc'}</th><th scope="col">Thao tác</th>
            </tr></thead><tbody>{data.items.map((item) => <tr key={item.id}>
              <td><code>{item.id}</code></td><td><strong>{eventLabels[item.category] ?? item.category}</strong>
                {eventLabels[item.category] && <small>{item.category}</small>}</td>
              <td>{time(item.createdAtUtc)}</td><td>{item.attemptCount}</td>
              <td>{time(state === 'DEAD' ? item.deadLetteredAtUtc : item.nextAttemptAtUtc)}</td>
              <td>{state === 'DEAD' && (canRetryDelivery || (kind === 'NOTIFICATION' && canResolveDelivery))
                ? <div className="delivery-row-actions">
                  {canRetryDelivery && <button type="button" className="secondary" disabled={retry.isPending}
                    onClick={() => startAction(item, 'RETRY')}>Gửi lại</button>}
                  {kind === 'NOTIFICATION' && canResolveDelivery && <button type="button" className="secondary"
                    disabled={retry.isPending} onClick={() => startAction(item, 'RESOLVE')}>Đóng mục</button>}
                </div> : '—'}</td>
            </tr>)}</tbody></table></div> : <div className="empty-column">Không có mục nào trong bộ lọc này.</div>}
            <div className="audit-pagination"><span>Trang {page} / {totalPages}</span>
              <button type="button" className="secondary" disabled={page <= 1} onClick={() => setPage(page - 1)}>Trang trước</button>
              <button type="button" className="secondary" disabled={page >= totalPages} onClick={() => setPage(page + 1)}>Trang sau</button></div>
          </section>
          {selected && <section className="panel delivery-retry" aria-label="Xử lý tác vụ">
            <h2>{selectedAction === 'RESOLVE' ? 'Đóng thông báo' : `Gửi lại ${kind === 'OUTBOX' ? 'sự kiện' : 'thông báo'}`}</h2>
            <p><code>{selected.id}</code></p>
            <p>{selectedAction === 'RESOLVE'
              ? 'Đóng mục này sau khi xác nhận không cần gửi lại. Thông báo sẽ rời danh sách lỗi và không được worker lấy để gửi; lịch sử xử lý vẫn được lưu.'
              : kind === 'OUTBOX'
              ? 'Sự kiện có thể đã tới hệ thống nhận trước khi lần xử lý cuối báo lỗi. Hãy đối chiếu mã truy vết ở hệ thống nhận để tránh tạo tác động trùng.'
              : 'Thông báo có thể đã được nhà cung cấp gửi trước khi báo lỗi. Hãy đối chiếu mã thông báo với nhà cung cấp; hệ thống sẽ kiểm tra lại lịch hẹn và địa chỉ nhận trước khi đưa vào hàng.'}</p>
            <form onSubmit={(event) => { event.preventDefault(); if (verified && reason.trim().length >= 10)
              retry.mutate({ id: selected.id, kind, action: selectedAction, reason: reason.trim() }) }}>
              <label>Lý do xử lý<input value={reason} onChange={(event) => setReason(event.target.value)}
                maxLength={500} minLength={10} required placeholder={selectedAction === 'RESOLVE'
                  ? 'Ví dụ: Lịch hẹn đã hủy, không còn cần gửi thông báo' : 'Ví dụ: Đã đối chiếu, bên nhận chưa ghi nhận tác vụ'} /></label>
              <label className="delivery-confirm"><input type="checkbox" checked={verified}
                onChange={(event) => setVerified(event.target.checked)} />{selectedAction === 'RESOLVE'
                  ? 'Đã đối chiếu và xác nhận không gửi lại thông báo này.'
                  : `Đã kiểm tra trạng thái ở ${kind === 'OUTBOX' ? 'hệ thống nhận' : 'nhà cung cấp thông báo'}.`}</label>
              {retry.error && <div className="form-error" role="alert">{errorMessage(retry.error)}</div>}
              <div className="delivery-actions"><button type="submit" disabled={!verified || reason.trim().length < 10 || retry.isPending}>
                {retry.isPending ? 'Đang xử lý…' : selectedAction === 'RESOLVE' ? 'Xác nhận đóng' : 'Xác nhận gửi lại'}</button>
                <button type="button" className="secondary" disabled={retry.isPending} onClick={() => setSelected(null)}>Hủy</button></div>
            </form>
          </section>}
          <CollapsiblePanel title="Xử lý gần đây" detail={`${data.recentActions.length} thao tác mới nhất`} defaultOpen={false} className="delivery-history" scrollable>
            {data.recentActions.length ? <div className="audit-table-wrap"><table className="audit-table"><thead><tr>
              <th scope="col">Thời điểm</th><th scope="col">Loại</th><th scope="col">Người thực hiện</th><th scope="col">Mã truy vết</th>
            </tr></thead><tbody>{data.recentActions.map((entry) => <tr key={entry.id}>
              <td>{time(entry.occurredAtUtc)}</td>
              <td>{entry.actionCode === 'OUTBOX_EVENT_RETRIED' ? 'Gửi lại sự kiện'
                : entry.actionCode === 'NOTIFICATION_RETRIED' ? 'Gửi lại thông báo' : 'Đóng thông báo'}</td>
              <td>{entry.actorName ?? 'Không xác định'}</td><td><code>{entry.targetId}</code></td>
            </tr>)}</tbody></table></div> : <div className="empty-column">Chưa có thao tác xử lý.</div>}
          </CollapsiblePanel>
          {kind === 'NOTIFICATION' && <p className="delivery-note">Các thông báo về lịch hẹn đã thay đổi, quá giờ hoặc đổi địa chỉ nhận sẽ bị chặn khi gửi lại.</p>}
        </>}
  </>
}
