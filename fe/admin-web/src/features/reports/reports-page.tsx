import { useWorkingBranch } from '../../shared/use-working-branch'
import { ApiClientError } from '@clinic/generated-api-client'
import type { InventoryReport, OperationsReport, ReportBranch, RevenueReport } from '@clinic/generated-api-types'
import { useQuery } from '@tanstack/react-query'
import { useState, type ReactNode } from 'react'
import { apiClient } from '../../shared/api/client'
import { downloadExcelCsv, type CsvColumn } from '../../shared/printing'
import { CollapsiblePanel } from '../../shared/ui/collapsible-panel'
import { DailyReportChart, SummaryBars } from './report-charts'
import './reports-page.css'

type ExportMetadata = {
  rowType: string
  item?: string
  value?: string | number
}

type OperationsExportRow = ExportMetadata & {
  date?: string
  appointmentCount?: number
  arrivedCount?: number
  completedCount?: number
  noShowCount?: number
  cancelledCount?: number
}

type RevenueExportRow = ExportMetadata & {
  date?: string
  method?: string
  methodCode?: string
  collectedAmount?: number | string
  refundedAmount?: number | string
  netCollectedAmount?: number | string
}

type InventoryExportRow = ExportMetadata & {
  category?: string
  code?: string
  name?: string
  batchNumber?: string
  expiryDate?: string
  quantity?: number | string
  amount?: number | string
  reorderLevel?: number | string
  daysToExpiry?: number
}

const operationsColumns: readonly CsvColumn<OperationsExportRow>[] = [
  { header: 'Loại dòng', value: 'rowType' },
  { header: 'Chỉ tiêu', value: 'item' },
  { header: 'Giá trị', value: 'value' },
  { header: 'Ngày', value: 'date' },
  { header: 'Lịch hẹn', value: 'appointmentCount' },
  { header: 'Lượt đến', value: 'arrivedCount' },
  { header: 'Hoàn tất', value: 'completedCount' },
  { header: 'Không đến', value: 'noShowCount' },
  { header: 'Đã hủy', value: 'cancelledCount' },
]

const revenueColumns: readonly CsvColumn<RevenueExportRow>[] = [
  { header: 'Loại dòng', value: 'rowType' },
  { header: 'Chỉ tiêu', value: 'item' },
  { header: 'Giá trị', value: 'value' },
  { header: 'Ngày', value: 'date' },
  { header: 'Phương thức', value: 'method' },
  { header: 'Mã phương thức', value: 'methodCode' },
  { header: 'Thu (VND)', value: 'collectedAmount' },
  { header: 'Hoàn (VND)', value: 'refundedAmount' },
  { header: 'Thu ròng (VND)', value: 'netCollectedAmount' },
]

const inventoryColumns: readonly CsvColumn<InventoryExportRow>[] = [
  { header: 'Loại dòng', value: 'rowType' },
  { header: 'Chỉ tiêu', value: 'item' },
  { header: 'Giá trị', value: 'value' },
  { header: 'Nhóm chi tiết', value: 'category' },
  { header: 'Mã', value: 'code' },
  { header: 'Tên', value: 'name' },
  { header: 'Số lô', value: 'batchNumber' },
  { header: 'Ngày hết hạn', value: 'expiryDate' },
  { header: 'Số lượng', value: 'quantity' },
  { header: 'Thành tiền (VND)', value: 'amount' },
  { header: 'Mức đặt hàng', value: 'reorderLevel' },
  { header: 'Số ngày còn lại', value: 'daysToExpiry' },
]

function localDate(value: Date) {
  const year = value.getFullYear()
  const month = String(value.getMonth() + 1).padStart(2, '0')
  const day = String(value.getDate()).padStart(2, '0')
  return `${year}-${month}-${day}`
}
function initialRange() {
  const to = new Date(); const from = new Date(to)
  from.setDate(from.getDate() - 29)
  return { from: localDate(from), to: localDate(to) }
}
function message(error: unknown) {
  if (!(error instanceof ApiClientError)) return 'Không thể kết nối hệ thống báo cáo. Hãy thử lại.'
  if (error.status === 403) return 'Bạn không có quyền xem nhóm báo cáo này tại chi nhánh đã chọn.'
  return error.message
}
const money = (value: string | number) => `${Number(value).toLocaleString('vi-VN')} ₫`
const quantity = (value: string | number) => Number(value).toLocaleString('vi-VN', { maximumFractionDigits: 3 })
const dateName = (value: string) => new Intl.DateTimeFormat('vi-VN').format(new Date(`${value}T00:00:00`))
const methods: Record<string, string> = {
  CASH: 'Tiền mặt', CARD: 'Thẻ', BANK_TRANSFER: 'Chuyển khoản', EWALLET: 'Ví điện tử', OTHER: 'Khác',
}

function exportNumber(value: string | number) {
  const number = Number(value)
  return Number.isFinite(number) ? number : String(value)
}

function safeFilenamePart(value: string) {
  const part = value.trim().toLocaleLowerCase('vi-VN').normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/đ/g, 'd')
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
  return part.slice(0, 48) || 'khong-xac-dinh'
}

function reportFilename(kind: string, branchCode: string, from: string, to: string) {
  return [
    'bao-cao',
    safeFilenamePart(kind),
    safeFilenamePart(branchCode),
    safeFilenamePart(from),
    safeFilenamePart(to),
  ].join('-')
}

function reportMetadata(title: string, branch: ReportBranch, from: string, to: string): ExportMetadata[] {
  return [
    { rowType: 'Thông tin báo cáo', item: 'Báo cáo', value: title },
    { rowType: 'Thông tin báo cáo', item: 'Chi nhánh', value: branch.name },
    { rowType: 'Thông tin báo cáo', item: 'Mã chi nhánh', value: branch.code },
    { rowType: 'Thông tin báo cáo', item: 'Từ ngày', value: from },
    { rowType: 'Thông tin báo cáo', item: 'Đến ngày', value: to },
    { rowType: 'Thông tin báo cáo', item: 'Múi giờ', value: branch.timezoneName },
  ]
}

function exportOperationsReport(report: OperationsReport, branch: ReportBranch, from: string, to: string) {
  const rows: OperationsExportRow[] = [
    ...reportMetadata('Vận hành lịch hẹn và lượt khám', branch, from, to),
    { rowType: 'Tổng quan', item: 'Lịch hẹn', value: report.summary.appointmentCount },
    { rowType: 'Tổng quan', item: 'Lịch hẹn đã xác nhận', value: report.summary.confirmedCount },
    { rowType: 'Tổng quan', item: 'Lượt đến', value: report.summary.encounterCount },
    { rowType: 'Tổng quan', item: 'Lượt khám hoàn tất', value: report.summary.completedEncounterCount },
    { rowType: 'Tổng quan', item: 'Không đến', value: report.summary.noShowCount },
    { rowType: 'Tổng quan', item: 'Đã hủy', value: report.summary.cancelledCount },
    { rowType: 'Tổng quan', item: 'Thời gian chờ trung bình (phút)', value: report.summary.averageWaitMinutes ?? '' },
    { rowType: 'Tổng quan', item: 'Thời gian chờ P90 (phút)', value: report.summary.p90WaitMinutes ?? '' },
    { rowType: 'Tổng quan', item: 'Lượt đến trực tiếp', value: report.summary.walkInEncounterCount },
    ...report.daily.map((row) => ({
      rowType: 'Chi tiết theo ngày',
      date: row.date,
      appointmentCount: row.appointmentCount,
      arrivedCount: row.arrivedCount,
      completedCount: row.completedCount,
      noShowCount: row.noShowCount,
      cancelledCount: row.cancelledCount,
    })),
  ]

  downloadExcelCsv(reportFilename('van-hanh', branch.code, from, to), operationsColumns, rows)
}

function exportRevenueReport(report: RevenueReport, branch: ReportBranch, from: string, to: string) {
  const rows: RevenueExportRow[] = [
    ...reportMetadata('Doanh thu thu tiền ròng', branch, from, to),
    { rowType: 'Tổng quan', item: 'Đã phát hành (VND)', value: exportNumber(report.summary.invoicedAmount) },
    { rowType: 'Tổng quan', item: 'Đã thu (VND)', value: exportNumber(report.summary.collectedAmount) },
    { rowType: 'Tổng quan', item: 'Đã hoàn (VND)', value: exportNumber(report.summary.refundedAmount) },
    { rowType: 'Tổng quan', item: 'Thu ròng (VND)', value: exportNumber(report.summary.netCollectedAmount) },
    ...report.daily.map((row) => ({
      rowType: 'Chi tiết theo ngày và phương thức',
      date: row.date,
      method: methods[row.method] ?? row.method,
      methodCode: row.method,
      collectedAmount: exportNumber(row.collectedAmount),
      refundedAmount: exportNumber(row.refundedAmount),
      netCollectedAmount: exportNumber(row.netCollectedAmount),
    })),
  ]

  downloadExcelCsv(reportFilename('doanh-thu', branch.code, from, to), revenueColumns, rows)
}

function exportInventoryReport(report: InventoryReport, branch: ReportBranch, from: string, to: string) {
  const rows: InventoryExportRow[] = [
    ...reportMetadata('Sử dụng dịch vụ, thuốc và cảnh báo tồn', branch, from, to),
    { rowType: 'Tổng quan', item: 'Lượt dịch vụ', value: exportNumber(report.summary.serviceQuantity) },
    { rowType: 'Tổng quan', item: 'Thuốc đã cấp', value: exportNumber(report.summary.medicineQuantity) },
    { rowType: 'Tổng quan', item: 'Thuốc tồn thấp', value: report.summary.lowStockCount },
    { rowType: 'Tổng quan', item: 'Lô sắp hết hạn', value: report.summary.expiringBatchCount },
    ...report.services.map((item) => ({
      rowType: 'Chi tiết', category: 'Dịch vụ sử dụng', code: item.code, name: item.name,
      quantity: exportNumber(item.quantity), amount: exportNumber(item.amount),
    })),
    ...report.medicines.map((item) => ({
      rowType: 'Chi tiết', category: 'Thuốc đã cấp', code: item.code, name: item.name,
      quantity: exportNumber(item.quantity), amount: exportNumber(item.amount),
    })),
    ...report.lowStock.map((item) => ({
      rowType: 'Chi tiết', category: 'Tồn thấp', code: item.code, name: item.name,
      quantity: exportNumber(item.availableQuantity), reorderLevel: exportNumber(item.reorderLevel),
    })),
    ...report.expiringBatches.map((item) => ({
      rowType: 'Chi tiết', category: 'Lô hết hạn trong 90 ngày', code: item.medicineCode,
      name: item.medicineName, batchNumber: item.batchNumber, expiryDate: item.expiryDate,
      quantity: exportNumber(item.availableQuantity), daysToExpiry: item.daysToExpiry,
    })),
  ]

  downloadExcelCsv(reportFilename('kho', branch.code, from, to), inventoryColumns, rows)
}

type ReportKind = 'operations' | 'revenue' | 'inventory'

function ReportKpis({ items }: { items: { label: string; value: number | string }[] }) {
  return <dl className="report-kpis">
    {items.map(({ label, value }) => <div key={label}><dt>{label}</dt><dd>{value}</dd></div>)}
  </dl>
}

function ReportSection({ title, group, download, children }: {
  title: string
  group: string
  download: () => void
  children: ReactNode
}) {
  return <section className="report-section" aria-labelledby="report-section-title">
    <div className="report-section-heading">
      <h2 id="report-section-title">{title}</h2>
      <button type="button" className="secondary stats-action" aria-label={'Xuất báo cáo ' + group + ' ra CSV'}
        onClick={download}>Xuất Excel (.csv)</button>
    </div>
    {children}
  </section>
}

function OperationsContent({ report, branch, from, to }: {
  report: OperationsReport; branch: ReportBranch; from: string; to: string
}) {
  const summary = report.summary
  return <ReportSection title="Vận hành lịch hẹn & lượt khám" group="vận hành"
    download={() => exportOperationsReport(report, branch, from, to)}>
    <ReportKpis items={[
      { label: 'Lịch hẹn', value: quantity(summary.appointmentCount) },
      { label: 'Lượt đến', value: quantity(summary.encounterCount) },
      { label: 'Hoàn tất', value: quantity(summary.completedEncounterCount) },
      { label: 'Chờ trung bình', value: summary.averageWaitMinutes == null ? '—' : summary.averageWaitMinutes + ' phút' },
    ]} />
    <DailyReportChart title="Lịch hẹn và lượt khám" from={from} to={to}
      rows={report.daily.map((row) => ({ date: row.date, values: [row.appointmentCount, row.arrivedCount, row.completedCount] }))}
      series={[{ label: 'Lịch hẹn', tone: 'blue' }, { label: 'Lượt đến', tone: 'sky' }, { label: 'Hoàn tất', tone: 'navy' }]}
      formatValue={quantity} empty="Không có hoạt động trong khoảng đã chọn." />
    <CollapsiblePanel title="Số liệu chi tiết theo ngày" className="report-details" defaultOpen={false}>
      <ReportKpis items={[
        { label: 'Không đến', value: quantity(summary.noShowCount) },
        { label: 'Đã hủy', value: quantity(summary.cancelledCount) },
        { label: 'Chờ P90', value: summary.p90WaitMinutes == null ? '—' : summary.p90WaitMinutes + ' phút' },
        { label: 'Khách đến trực tiếp', value: quantity(summary.walkInEncounterCount) },
      ]} />
      {report.daily.length ? <div className="report-table-wrap" role="region" aria-label="Bảng vận hành theo ngày" tabIndex={0}>
        <table className="report-table"><thead><tr><th>Ngày</th><th>Lịch hẹn</th><th>Lượt đến</th>
          <th>Hoàn tất</th><th>Không đến</th><th>Đã hủy</th></tr></thead>
          <tbody>{report.daily.map((row) => <tr key={row.date}>
            <th scope="row">{dateName(row.date)}</th><td>{row.appointmentCount}</td><td>{row.arrivedCount}</td>
            <td>{row.completedCount}</td><td>{row.noShowCount}</td><td>{row.cancelledCount}</td>
          </tr>)}</tbody>
        </table>
      </div> : <p>Không có hoạt động trong khoảng đã chọn.</p>}
    </CollapsiblePanel>
  </ReportSection>
}

function RevenueContent({ report, branch, from, to }: {
  report: RevenueReport; branch: ReportBranch; from: string; to: string
}) {
  const summary = report.summary
  return <ReportSection title="Doanh thu thu tiền ròng" group="doanh thu"
    download={() => exportRevenueReport(report, branch, from, to)}>
    <ReportKpis items={[
      { label: 'Đã phát hành', value: money(summary.invoicedAmount) },
      { label: 'Đã thu', value: money(summary.collectedAmount) },
      { label: 'Đã hoàn', value: money(summary.refundedAmount) },
      { label: 'Thu ròng', value: money(summary.netCollectedAmount) },
    ]} />
    <DailyReportChart title="Thu, hoàn và thu ròng" from={from} to={to}
      rows={report.daily.map((row) => ({
        date: row.date, values: [Number(row.collectedAmount), Number(row.refundedAmount), Number(row.netCollectedAmount)],
      }))}
      series={[{ label: 'Đã thu', tone: 'blue' }, { label: 'Đã hoàn', tone: 'amber' }, { label: 'Thu ròng', tone: 'navy' }]}
      formatValue={money} empty="Không có giao dịch trong khoảng đã chọn." />
    <CollapsiblePanel title="Chi tiết theo ngày và phương thức" className="report-details" defaultOpen={false}>
      {report.daily.length ? <div className="report-table-wrap" role="region" aria-label="Bảng doanh thu theo phương thức" tabIndex={0}>
        <table className="report-table"><thead><tr><th>Ngày</th><th>Phương thức</th><th>Thu</th><th>Hoàn</th><th>Thu ròng</th></tr></thead>
          <tbody>{report.daily.map((row) => <tr key={row.date + '-' + row.method}><th scope="row">{dateName(row.date)}</th>
            <td>{methods[row.method] ?? row.method}</td><td>{money(row.collectedAmount)}</td><td>{money(row.refundedAmount)}</td>
            <td>{money(row.netCollectedAmount)}</td></tr>)}</tbody>
        </table>
      </div> : <p>Không có giao dịch trong khoảng đã chọn.</p>}
    </CollapsiblePanel>
  </ReportSection>
}

function InventoryContent({ report, branch, from, to }: {
  report: InventoryReport; branch: ReportBranch; from: string; to: string
}) {
  const summary = report.summary
  const topItems = (items: InventoryReport['services']) => [...items]
    .sort((a, b) => Number(b.quantity) - Number(a.quantity)).slice(0, 4)
    .map((item) => ({ label: item.name + ' · ' + item.code, value: Number(item.quantity), tone: 'blue' as const }))
  return <ReportSection title="Sử dụng dịch vụ, thuốc & cảnh báo tồn" group="kho"
    download={() => exportInventoryReport(report, branch, from, to)}>
    <ReportKpis items={[
      { label: 'Lượt dịch vụ', value: quantity(summary.serviceQuantity) },
      { label: 'Thuốc đã cấp', value: quantity(summary.medicineQuantity) },
      { label: 'Thuốc tồn thấp', value: quantity(summary.lowStockCount) },
      { label: 'Lô sắp hết hạn', value: quantity(summary.expiringBatchCount) },
    ]} />
    <div className="report-columns">
      <section className="stats-chart"><h3>Dịch vụ sử dụng nhiều</h3>
        {report.services.length ? <SummaryBars items={topItems(report.services)} formatValue={quantity} />
          : <p className="stats-chart-empty">Chưa có dịch vụ hoàn tất.</p>}
      </section>
      <section className="stats-chart"><h3>Thuốc cấp nhiều</h3>
        {report.medicines.length ? <SummaryBars items={topItems(report.medicines)} formatValue={quantity} />
          : <p className="stats-chart-empty">Chưa có thuốc được cấp.</p>}
      </section>
    </div>
    <CollapsiblePanel title="Chi tiết sử dụng và cảnh báo kho" className="report-details" defaultOpen={false}>
      <div className="report-columns">
        <div><h3>Dịch vụ sử dụng</h3>{report.services.map((item) => <article className="report-row" key={item.code}>
          <span><strong>{item.name}</strong><small>{item.code}</small></span><span>{quantity(item.quantity)} · {money(item.amount)}</span>
        </article>)}{!report.services.length && <p>Chưa có dịch vụ hoàn tất.</p>}</div>
        <div><h3>Thuốc đã cấp</h3>{report.medicines.map((item) => <article className="report-row" key={item.code}>
          <span><strong>{item.name}</strong><small>{item.code}</small></span><span>{quantity(item.quantity)} · {money(item.amount)}</span>
        </article>)}{!report.medicines.length && <p>Chưa có thuốc được cấp.</p>}</div>
        <div><h3>Tồn thấp</h3>{report.lowStock.map((item) => <article className="report-row report-alert-row" key={item.code}>
          <span><strong>{item.name}</strong><small>{item.code}</small></span><span>{quantity(item.availableQuantity)} / mức {quantity(item.reorderLevel)}</span>
        </article>)}{!report.lowStock.length && <p>Không có thuốc dưới mức đặt hàng.</p>}</div>
        <div><h3>Lô hết hạn trong 90 ngày</h3>{report.expiringBatches.map((item) => <article className="report-row report-alert-row" key={item.medicineCode + '-' + item.batchNumber}>
          <span><strong>{item.medicineName}</strong><small>Lô {item.batchNumber} · {dateName(item.expiryDate)}</small></span>
          <span>{quantity(item.availableQuantity)} · còn {item.daysToExpiry} ngày</span>
        </article>)}{!report.expiringBatches.length && <p>Không có lô sắp hết hạn.</p>}</div>
      </div>
    </CollapsiblePanel>
  </ReportSection>
}

export function ReportsPage() {
  const [range, setRange] = useState(initialRange)
  const { from, to } = range
  const [preferredKind, setPreferredKind] = useState<ReportKind>('operations')
  const branches = useQuery({ queryKey: ['report-branches'], queryFn: () => apiClient.reports.branches() })
  const [branchId, setBranchId] = useWorkingBranch(branches.data?.data)
  const branch = branches.data?.data.find((item) => item.publicId === branchId) ?? branches.data?.data[0]
  const selectedBranch = branch?.publicId ?? ''
  const kinds = ([
    { id: 'operations', label: 'Vận hành', allowed: branch?.canViewOperations },
    { id: 'revenue', label: 'Doanh thu', allowed: branch?.canViewRevenue },
    { id: 'inventory', label: 'Kho & sử dụng', allowed: branch?.canViewInventory },
  ] satisfies { id: ReportKind; label: string; allowed?: boolean }[]).filter(({ allowed }) => allowed)
  const activeKind = kinds.find(({ id }) => id === preferredKind)?.id ?? kinds[0]?.id
  const validRange = Boolean(selectedBranch && from && to && from <= to)
  const operations = useQuery({ queryKey: ['report-operations', selectedBranch, from, to],
    queryFn: () => apiClient.reports.operations(selectedBranch, from, to), enabled: validRange && activeKind === 'operations' })
  const revenue = useQuery({ queryKey: ['report-revenue', selectedBranch, from, to],
    queryFn: () => apiClient.reports.revenue(selectedBranch, from, to), enabled: validRange && activeKind === 'revenue' })
  const inventory = useQuery({ queryKey: ['report-inventory', selectedBranch, from, to],
    queryFn: () => apiClient.reports.inventory(selectedBranch, from, to), enabled: validRange && activeKind === 'inventory' })
  const activeQuery = { operations, revenue, inventory }[activeKind ?? 'operations']

  return <div className="reports-page">
    <header className="report-header">
      <div><h1>Báo cáo điều hành</h1><p>Theo dõi vận hành, doanh thu và tồn kho theo chi nhánh.</p></div>
    </header>
    {branches.isLoading ? <div className="page-state" role="status">Đang tải phạm vi báo cáo…</div>
      : branches.error ? <div className="page-state error-state" role="alert">{message(branches.error)}</div>
      : !branch || !activeKind ? <div className="page-state">Tài khoản chưa có nhóm báo cáo tại chi nhánh này.</div>
      : <>
        <section className="report-toolbar" aria-label="Bộ lọc báo cáo">
          <label>Chi nhánh<select value={selectedBranch} onChange={(event) => setBranchId(event.target.value)}>
            {branches.data?.data.map((item) => <option key={item.publicId} value={item.publicId}>{item.name}</option>)}
          </select></label>
          <label>Từ ngày<input type="date" value={from} onChange={(event) => setRange({ ...range, from: event.target.value })} /></label>
          <label>Đến ngày<input type="date" value={to} onChange={(event) => setRange({ ...range, to: event.target.value })} /></label>
          <button type="button" className="secondary stats-action stats-action-primary"
            disabled={!validRange || activeQuery.isFetching} onClick={() => void activeQuery.refetch()}>Làm mới</button>
        </section>
        <div className="report-switch" role="group" aria-label="Nhóm báo cáo">
          {kinds.map(({ id, label }) => <button key={id} type="button" className="secondary"
            aria-pressed={id === activeKind} onClick={() => setPreferredKind(id)}>{label}</button>)}
        </div>
        {!validRange ? <div className="form-error" role="alert">Chọn ngày bắt đầu và ngày kết thúc hợp lệ.</div>
          : activeQuery.isLoading ? <div className="page-state" role="status">Đang tổng hợp số liệu…</div>
          : activeQuery.error ? <div className="page-state error-state" role="alert">{message(activeQuery.error)}</div>
          : activeKind === 'operations' && operations.data ? <OperationsContent report={operations.data.data} branch={branch} from={from} to={to} />
          : activeKind === 'revenue' && revenue.data ? <RevenueContent report={revenue.data.data} branch={branch} from={from} to={to} />
          : activeKind === 'inventory' && inventory.data ? <InventoryContent report={inventory.data.data} branch={branch} from={from} to={to} />
          : null}
      </>}
  </div>
}
