import { useQuery } from '@tanstack/react-query'
import { useParams } from 'react-router-dom'
import { apiClient } from '../../shared/api/client'

const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i
const deskName = (number: string) => number.startsWith('H') ? 'Quầy online'
  : number.startsWith('D') ? 'Quầy trực tiếp' : 'Quầy đăng ký'

export function QueueDisplayPage() {
  const { branchId = '' } = useParams()
  const validBranch = uuid.test(branchId)
  const board = useQuery({
    queryKey: ['public-queue-board', branchId],
    queryFn: () => apiClient.publicCatalog.queueBoard(branchId),
    enabled: validBranch,
    retry: false,
    refetchInterval: 10_000,
    refetchIntervalInBackground: true,
  })
  const data = board.data?.data
  const called = data?.tickets.filter((ticket) => ticket.status === 'CALLED') ?? []
  const serving = data?.tickets.filter((ticket) => ticket.status === 'SERVING') ?? []
  const waiting = data?.tickets.filter((ticket) => ticket.status === 'WAITING') ?? []

  return <main className="queue-display">
    <header className="queue-display-header">
      <div className="queue-display-brand"><span aria-hidden="true">✚</span><div><strong>AN TÂM</strong><small>BẢNG GỌI SỐ KHÁM BỆNH</small></div></div>
      {data && <div className="queue-display-branch"><strong>{data.branch.name}</strong><span>Ngày {data.branch.businessDate.split('-').reverse().join('/')}</span></div>}
    </header>
    {!validBranch ? <section className="queue-display-state" role="alert">Đường dẫn bảng gọi số không hợp lệ.</section>
      : board.isLoading ? <section className="queue-display-state" role="status">Đang tải số gọi…</section>
        : board.error ? <section className="queue-display-state" role="alert">Chưa tải được bảng gọi số mới. Vui lòng kiểm tra kết nối.</section>
          : data && <div className="queue-display-content">
            <section className="queue-display-section" aria-labelledby="queue-display-called">
              <h1 id="queue-display-called">Đang gọi</h1>
              {called.length ? <div className="queue-display-grid">
                {called.map((ticket, index) => <article className={`queue-display-card${index === 0 ? ' queue-display-card-primary' : ''}`}
                  key={ticket.displayNumber}>
                  <span>SỐ THỨ TỰ</span><strong>{ticket.displayNumber}</strong>
                  <div>{ticket.stage === 'RECEPTION' ? deskName(ticket.displayNumber)
                    : ticket.roomName ?? 'Phòng khám'}</div>
                </article>)}
              </div> : <p className="queue-display-empty">{waiting.length
                ? 'Chưa có số nào được gọi. Các số đang chờ hiển thị bên dưới.'
                : 'Hiện chưa có số mới được gọi. Vui lòng chờ thông báo.'}</p>}
            </section>
            {serving.length > 0 && <section className="queue-display-section queue-display-serving" aria-labelledby="queue-display-serving">
              <h2 id="queue-display-serving">Đang phục vụ</h2>
              <div className="queue-display-serving-list">{serving.map((ticket) => <article key={ticket.displayNumber}>
                <strong>{ticket.displayNumber}</strong><span>{ticket.roomName ?? 'Đang phục vụ'}</span>
              </article>)}</div>
            </section>}
            {waiting.length > 0 && <section className="queue-display-section queue-display-waiting" aria-labelledby="queue-display-waiting">
              <h2 id="queue-display-waiting">Đang chờ</h2>
              <div className="queue-display-waiting-list">{waiting.map((ticket) => <article key={`${ticket.stage}-${ticket.displayNumber}`}>
                <strong>{ticket.displayNumber}</strong>
                <span>{ticket.stage === 'RECEPTION' ? `Chờ ${deskName(ticket.displayNumber)}` : 'Chờ khám'}</span>
              </article>)}</div>
            </section>}
          </div>}
    <footer className="queue-display-footer"><span>Vui lòng theo dõi số thứ tự trên phiếu tiếp nhận</span>
      <span>{board.isFetching ? 'Đang cập nhật…' : 'Tự động cập nhật mỗi 10 giây'}</span></footer>
  </main>
}
