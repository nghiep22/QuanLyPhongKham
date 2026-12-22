import { useWorkingBranch } from '../../shared/use-working-branch'
import { ApiClientError } from '@clinic/generated-api-client'
import type { PatientLinkRequestStatus, StaffPatientLinkRequest } from '@clinic/generated-api-types'
import { useRef, useState } from 'react'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { patientLinkRequestsQuery, refreshPatientLinkRequests } from './patient-link-queries'
import { apiClient } from '../../shared/api/client'
import { CollapsiblePanel } from '../../shared/ui/collapsible-panel'

const statusLabels: Record<PatientLinkRequestStatus, string> = {
  PENDING: 'Đang chờ', APPROVED: 'Đã duyệt', REJECTED: 'Đã từ chối',
  CANCELLED: 'Đã hủy', EXPIRED: 'Hết hạn',
}
const relationshipLabels = {
  SELF: 'Bản thân', CHILD: 'Con', SPOUSE: 'Vợ/chồng', PARENT: 'Cha/mẹ',
  GUARDIAN: 'Người giám hộ', OTHER: 'Khác',
} as const

function errorMessage(error: unknown) {
  if (!(error instanceof ApiClientError)) return 'Không thể kết nối hệ thống. Vui lòng thử lại.'
  if (error.code === 'PATIENT_LINK_VERSION_CONFLICT') return 'Yêu cầu đã được người khác xử lý. Danh sách đã được tải lại.'
  if (error.code === 'PATIENT_LINK_STATE_CONFLICT') return 'Yêu cầu không còn ở trạng thái chờ xử lý.'
  if (error.code === 'FORBIDDEN') return 'Bạn không có quyền duyệt liên kết tại chi nhánh này.'
  return error.message || 'Không thể xử lý yêu cầu.'
}

export function PatientLinksPage() {
  const queries = useQueryClient()
  const references = useQuery({ queryKey: ['patient-link-references'], queryFn: () => apiClient.patientLinkAdmin.references() })
  const branches = references.data?.data.branches ?? []
  const [branchPublicId, setBranchPublicId] = useWorkingBranch(branches)
  const [status, setStatus] = useState<PatientLinkRequestStatus | ''>('PENDING')
  const [page, setPage] = useState(1)
  const requests = useQuery(patientLinkRequestsQuery(branchPublicId, status, page))
  const items = requests.data?.data ?? []
  const total = requests.data?.meta.total ?? 0
  const loading = references.isLoading || Boolean(branchPublicId && requests.isPending)
  const submittingRef = useRef(false)
  const [selectedId, setSelectedId] = useState<string | null>(null)
  const [reason, setReason] = useState('')
  const [submitting, setSubmitting] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [success, setSuccess] = useState<string | null>(null)

  const decide = async (item: StaffPatientLinkRequest, decision: 'APPROVE' | 'REJECT') => {
    if (submittingRef.current) return
    if (reason.trim().length < 3) {
      setError('Nhập căn cứ đã đối chiếu hoặc lý do từ chối (ít nhất 3 ký tự).')
      return
    }
    submittingRef.current = true
    setSubmitting(true)
    setError(null)
    setSuccess(null)
    try {
      await apiClient.patientLinkAdmin.decide(item.publicId, { decision, reason: reason.trim() }, item.rowVersion)
      setSelectedId(null)
      setReason('')
      setSuccess(decision === 'APPROVE' ? 'Đã duyệt và kích hoạt quyền truy cập.' : 'Đã từ chối yêu cầu.')
      await refreshPatientLinkRequests(queries)
    } catch (cause) {
      setError(errorMessage(cause))
      if (cause instanceof ApiClientError && ['PATIENT_LINK_VERSION_CONFLICT', 'PATIENT_LINK_STATE_CONFLICT'].includes(cause.code)) {
        await refreshPatientLinkRequests(queries)
      }
    } finally {
      submittingRef.current = false
      setSubmitting(false)
    }
  }

  return <>
    <header><div>
      <span className="eyebrow">CỔNG BỆNH NHÂN</span>
      <h1>Duyệt liên kết hồ sơ</h1>
      <p>Đối chiếu giấy tờ ngoài hệ thống trước khi cấp quyền đặt lịch cho hồ sơ có sẵn.</p>
    </div></header>

    <section className="patient-link-toolbar panel">
      <label>Chi nhánh
        <select value={branchPublicId} onChange={(event) => {
          setBranchPublicId(event.target.value); setPage(1); setSelectedId(null); setReason('')
        }}>
          {branches.map((branch) => <option key={branch.publicId} value={branch.publicId}>{branch.name}</option>)}
        </select>
      </label>
      <label>Trạng thái
        <select value={status} onChange={(event) => {
          const nextStatus = event.target.value as PatientLinkRequestStatus | ''
          setStatus(nextStatus); setPage(1); setSelectedId(null); setReason('')
        }}>
          <option value="">Tất cả</option>
          {Object.entries(statusLabels).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
        </select>
      </label>
      <button className="secondary" type="button" disabled={loading || !branchPublicId}
        onClick={() => void requests.refetch()}>Tải lại</button>
    </section>

    {(error || references.error || requests.error) && <div className="form-error" role="alert">{error ?? errorMessage(references.error ?? requests.error)}</div>}
    {success && <div className="form-success" role="status">{success}</div>}
    {loading ? <div className="page-state">Đang tải yêu cầu liên kết…</div>
      : !branches.length ? <div className="page-state error-state">Không có chi nhánh được phép duyệt liên kết.</div>
        : !items.length ? <div className="page-state">Không có yêu cầu phù hợp bộ lọc.</div>
          : <CollapsiblePanel title="Yêu cầu liên kết hồ sơ" detail={`${total} yêu cầu`} scrollable>
            <div className="patient-link-list">
            {items.map((item) => <article className="patient-link-card" key={item.publicId}>
              <div className="detail-heading">
                <div><span className="status">{statusLabels[item.status]}</span>
                  <h2>{item.patient.fullName}</h2>
                  <p>{item.patient.code} · Sinh ngày {item.patient.dateOfBirth}</p>
                </div>
                <strong>{relationshipLabels[item.relationshipType]}</strong>
              </div>
              <dl className="patient-link-details">
                <div><dt>Người yêu cầu</dt><dd>{item.requester.displayName}</dd></div>
                <div><dt>Liên hệ</dt><dd>{item.requester.email ?? item.requester.phone ?? 'Không có'}</dd></div>
                <div><dt>Gửi lúc</dt><dd>{new Date(item.createdAtUtc).toLocaleString('vi-VN')}</dd></div>
                <div><dt>Hết hạn</dt><dd>{new Date(item.expiresAtUtc).toLocaleString('vi-VN')}</dd></div>
              </dl>
              {item.requestNote && <p className="request-note"><strong>Giấy tờ/ghi chú:</strong> {item.requestNote}</p>}
              {item.decisionReason && <p className="request-note"><strong>Kết quả:</strong> {item.decisionReason}</p>}
              {item.status === 'PENDING' && (selectedId === item.publicId
                ? <div className="decision-box">
                  <label>Căn cứ duyệt hoặc lý do từ chối
                    <textarea value={reason} maxLength={500} rows={3} autoFocus
                      onChange={(event) => setReason(event.target.value)} />
                  </label>
                  <div className="action-row">
                    <button type="button" disabled={submitting} onClick={() => void decide(item, 'APPROVE')}>Duyệt liên kết</button>
                    <button className="danger-button" type="button" disabled={submitting}
                      onClick={() => void decide(item, 'REJECT')}>Từ chối</button>
                    <button className="secondary" type="button" disabled={submitting}
                      onClick={() => { setSelectedId(null); setReason('') }}>Đóng</button>
                  </div>
                </div>
                : <button type="button" disabled={submitting} onClick={() => { setSelectedId(item.publicId); setReason('') }}>Xử lý yêu cầu</button>)}
            </article>)}
          </div></CollapsiblePanel>}
    {total > 0 && <nav className="action-row" aria-label="Phân trang yêu cầu liên kết">
      <button type="button" className="secondary" disabled={loading || page <= 1} onClick={() => {
        const next = page - 1; setPage(next); setSelectedId(null); setReason('')
      }}>Trang trước</button>
      <span>Trang {page}/{Math.ceil(total / 50)} · {total} yêu cầu</span>
      <button type="button" className="secondary" disabled={loading || page * 50 >= total} onClick={() => {
        const next = page + 1; setPage(next); setSelectedId(null); setReason('')
      }}>Trang sau</button>
    </nav>}
  </>
}
