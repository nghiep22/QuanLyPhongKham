import type { PendingOperation } from '../api/idempotent-operation'

const labels = {
  'billing-issue': 'Phát hành hóa đơn',
  'billing-payment': 'Thu tiền hóa đơn', 'billing-refund': 'Hoàn tiền hóa đơn',
  'pharmacy-receipt': 'Nhập kho', 'pharmacy-dispense': 'Cấp thuốc',
}

export function PendingOperationPanel({ operations, legacyCount, branches, working, reconciledScope, matches, describe, open, reconcile, startNew }: {
  operations: PendingOperation[]; legacyCount: number; branches: readonly { publicId: string; name: string }[]
  working: boolean; reconciledScope: string
  matches: (operation: PendingOperation) => boolean; describe: (operation: PendingOperation) => string
  open: (operation: PendingOperation) => void; reconcile: (operation: PendingOperation) => void
  startNew: (operation: PendingOperation) => void
}) {
  if (!operations.length && !legacyCount) return null
  return <section className="panel" aria-label="Giao dịch cần đối chiếu">
    <h2>Giao dịch cần đối chiếu</h2>
    <p>Giao dịch đang gửi hoặc chưa rõ kết quả. Tải lại trang vẫn giữ cảnh báo và khóa gửi lại của từng giao dịch.</p>
    {legacyCount > 0 && <p role="alert">Có {legacyCount} giao dịch cần xác định hồ sơ gốc. Mở hóa đơn hoặc đơn thuốc vừa xử lý để khôi phục đối chiếu; kiểm tra giao dịch thực tế trước khi thu hoặc cấp lại.</p>}
    {operations.map((operation) => {
      const branch = branches.find((item) => item.publicId === operation.context.branchId)
      const current = matches(operation)
      return <article className="clinical-record" key={operation.scope}>
        <strong>{labels[operation.context.kind]} · {branch?.name ?? 'Chi nhánh chưa được cấp quyền'}</strong>
        <p>{describe(operation)}</p>
        {!branch && <p>Không thể đối chiếu tại chi nhánh này bằng tài khoản hiện tại. Liên hệ quản lý để kiểm tra giao dịch.</p>}
        <div className="action-row">
          {!current && <button type="button" className="secondary" disabled={working || !branch}
            onClick={() => open(operation)}>Mở đúng hồ sơ để đối chiếu</button>}
          <button type="button" className="secondary" disabled={working || !branch || !current}
            onClick={() => reconcile(operation)}>Tải lại để đối chiếu</button>
          {reconciledScope === operation.scope && current && !working && <button type="button" className="secondary"
            onClick={() => startNew(operation)}>Đã đối chiếu, bắt đầu giao dịch mới</button>}
        </div>
      </article>
    })}
  </section>
}
