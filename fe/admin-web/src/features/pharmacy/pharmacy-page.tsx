import { usePendingOperations } from '../../shared/api/use-pending-operations'
import { PendingOperationPanel } from '../../shared/ui/pending-operation-panel'
import { useWorkingBranch } from '../../shared/use-working-branch'
import { ApiClientError } from '@clinic/generated-api-client'
import { medicineDirections } from '@clinic/patient-appointments'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useEffect, useLayoutEffect, useRef, useState, type FormEvent } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { useAuth } from '../auth/auth-context'
import { getAdminAccess } from '../auth/admin-access'
import { apiClient } from '../../shared/api/client'
import { clearPendingOperation, executeIdempotent, verifyPendingOperation, type PendingOperation } from '../../shared/api/idempotent-operation'
import { openPrintDocument, prescriptionPrintDocument } from '../../shared/printing'
import { CollapsiblePanel } from '../../shared/ui/collapsible-panel'
import { WorkListLimit, WorkListSearch } from '../../shared/ui/work-list-search'
import { hidesOpenWork, useWorkListQuery } from '../../shared/work-list'
import { workflowUrl } from '../../shared/workflow-url'
import { dispensingLots, dispensingLimit } from './dispensing-rules'
import { MedicineHandoverPanel } from './medicine-handover-panel'
import { MedicineReturnForm } from './medicine-return-form'

function message(error: unknown) {
  if (!(error instanceof ApiClientError)) return error instanceof Error ? error.message : 'Không thể kết nối hệ thống. Hãy thử lại.'
  if (error.status === 403) return 'Bạn không có quyền thực hiện thao tác này tại chi nhánh.'
  if (error.status === 409 && error.code === 'PHARMACY_ALLERGY_CONFLICT') return error.message
  if (error.status === 409) return error.code === 'PHARMACY_CONFLICT'
    ? `${error.message} Kiểm tra dị ứng, lô FEFO hoặc lượng tồn trước khi thử lại.` : error.message
  return error.message
}
const amount = (value: string | number) => Number(value).toLocaleString('vi-VN')
const prescriptionStatuses = { DRAFT: 'Đơn nháp', ISSUED: 'Chờ soạn thuốc', PARTIALLY_DISPENSED: 'Đã soạn một phần',
  DISPENSED: 'Đã soạn đủ thuốc', CANCELLED: 'Đã hủy', EXPIRED: 'Đã hết hạn' }

export function PharmacyPage() {
  const { user } = useAuth()
  const { canUseBilling, canUseClinical } = getAdminAccess(user)
  const [params] = useSearchParams()
  const requestedBranchId = params.get('branchId') ?? ''
  const requestedEncounterId = params.get('encounterId') ?? ''
  const queryClient = useQueryClient()
  const [selectedOverrideId, setSelectedId] = useState('')
  const [busy, setBusy] = useState('')
  const [error, setError] = useState<unknown>(null)
  const [notice, setNotice] = useState('')
  const [now, setNow] = useState(() => Date.now())
  useEffect(() => { const timer = window.setInterval(() => setNow(Date.now()), 30_000); return () => window.clearInterval(timer) }, [])
  const [reconciledScope, setReconciledScope] = useState('')
  const [reconciling, setReconciling] = useState(false)
  const canPrescribe = Boolean(user?.permissions.includes('PRESCRIPTIONS_WRITE'))
  const canDispense = Boolean(user?.permissions.includes('PHARMACY_DISPENSE'))
  const canInventory = Boolean(user?.permissions.includes('INVENTORY_MANAGE'))
  const canCatalog = Boolean(user?.roles.some((role) => role.code === 'ADMIN'))
  const branches = useQuery({ queryKey: ['pharmacy-branches'], queryFn: () => apiClient.pharmacy.branches() })
  const [branchId, setBranchId] = useWorkingBranch(branches.data?.data)
  const selectedBranch = branches.data?.data.some((branch) => branch.publicId === branchId)
    ? branchId : branches.data?.data[0]?.publicId || ''
  const [listQuery, setListQuery] = useWorkListQuery(selectedBranch)
  const listFilter = { ...(listQuery ? { query: listQuery } : {}), ...(requestedEncounterId ? { encounterPublicId: requestedEncounterId } : {}) }
  const workspaceKey = ['pharmacy-workspace', selectedBranch, listFilter]
  const workspace = useQuery({ queryKey: workspaceKey,
    queryFn: () => apiClient.pharmacy.workspace(selectedBranch, listFilter), enabled: Boolean(selectedBranch),
    // Giữ màn đang mở trong lúc tìm; không mượn dữ liệu của chi nhánh khác.
    placeholderData: (previous, previousQuery) => previousQuery?.queryKey[1] === selectedBranch ? previous : undefined })
  const selectedId = selectedOverrideId || (requestedEncounterId
    && (!requestedBranchId || requestedBranchId === selectedBranch)
    ? workspace.data?.data.prescriptions.find((item) => item.encounterPublicId === requestedEncounterId)?.publicId ?? ''
    : '')
  const currentContext = useRef<{ userId: string; branchId: string; entityId: string } | null>(null)
  useLayoutEffect(() => {
    currentContext.current = { userId: user?.publicId ?? '', branchId: selectedBranch, entityId: selectedId }
    return () => { currentContext.current = null }
  }, [user?.publicId, selectedBranch, selectedId])
  const prescription = useQuery({ queryKey: ['pharmacy-prescription', selectedId],
    queryFn: () => apiClient.pharmacy.getPrescription(selectedId), enabled: Boolean(selectedId) })
  const pendingState = usePendingOperations(user?.publicId ?? '', 'pharmacy', [
    ...(branches.data?.data ?? []).map((entry): PendingOperation => ({
      scope: `${user?.publicId}:pharmacy:receive:${entry.publicId}`,
      context: { userId: user?.publicId ?? '', branchId: entry.publicId, entityId: entry.publicId, kind: 'pharmacy-receipt' },
    })),
    ...(prescription.data?.data.dispensations ?? []).map((entry): PendingOperation => ({
      scope: `${user?.publicId}:pharmacy:dispense:${entry.publicId}`,
      context: { userId: user?.publicId ?? '', branchId: selectedBranch, entityId: selectedId, kind: 'pharmacy-dispense' },
    })),
  ])
  const reconcile = useQuery({ queryKey: ['pharmacy-reconciliation', selectedBranch],
    queryFn: () => apiClient.pharmacy.reconcile(selectedBranch), enabled: Boolean(selectedBranch && canInventory) })
  const [encounterId, setEncounterId] = useState(requestedEncounterId)
  const [validDays, setValidDays] = useState('7')
  const [medicineId, setMedicineId] = useState('')
  const [prescribedQuantity, setPrescribedQuantity] = useState('1')
  const [dose, setDose] = useState('')
  const [frequency, setFrequency] = useState('')
  const [durationDays, setDurationDays] = useState('')
  const [usageInstruction, setUsageInstruction] = useState('')
  const [allergyReason, setAllergyReason] = useState('')
  const [locationId, setLocationId] = useState('')
  const [batchId, setBatchId] = useState('')
  const [stockQuantity, setStockQuantity] = useState('')
  const [dispenseItemId, setDispenseItemId] = useState('')
  const [dispenseBatchId, setDispenseBatchId] = useState('')
  const [dispenseQuantity, setDispenseQuantity] = useState('')
  const [dispenseAllergyReason, setDispenseAllergyReason] = useState('')
  const [reason, setReason] = useState('')
  const [medicineCode, setMedicineCode] = useState('')
  const [genericName, setGenericName] = useState('')
  const [activeIngredient, setActiveIngredient] = useState('')
  const [medicineAllergens, setMedicineAllergens] = useState('')
  const [strength, setStrength] = useState('')
  const [dosageForm, setDosageForm] = useState('')
  const [route, setRoute] = useState('')
  const [baseUnit, setBaseUnit] = useState('viên')
  const [salePrice, setSalePrice] = useState('0')
  const [newBatchMedicine, setNewBatchMedicine] = useState('')
  const [batchNumber, setBatchNumber] = useState('')
  const [expiryDate, setExpiryDate] = useState('')
  const [purchasePrice, setPurchasePrice] = useState('0')
  const [batchSalePrice, setBatchSalePrice] = useState('0')
  const [locationCode, setLocationCode] = useState('')
  const [locationName, setLocationName] = useState('')
  const [locationType, setLocationType] = useState<'WAREHOUSE' | 'PHARMACY' | 'CABINET' | 'QUARANTINE'>('WAREHOUSE')

  const rx = prescription.data?.data
  const openSession = rx?.dispensations.find((session) => session.status === 'DRAFT')
  const openSessionId = openSession?.publicId ?? ''
  const selectedLocation = openSession?.locationPublicId
  const selectedRxItem = rx?.items.find((item) => item.publicId === dispenseItemId)
  const canLoadBatches = Boolean(canDispense && rx?.branch.publicId === selectedBranch && openSession && selectedRxItem
    && Number(selectedRxItem.dispensedQuantity) < Number(selectedRxItem.prescribedQuantity))
  const batchQueryPrefix = ['pharmacy-dispensing-batches', selectedBranch]
  const dispensingBatches = useQuery({ queryKey: [...batchQueryPrefix, openSessionId, dispenseItemId],
    queryFn: ({ signal }) => apiClient.pharmacy.listDispensingBatches(openSessionId, dispenseItemId, signal),
    enabled: canLoadBatches })
  const batchesReady = canLoadBatches && dispensingBatches.isSuccess && !dispensingBatches.isFetching

  const refresh = () => {
    void queryClient.invalidateQueries({ queryKey: ['medicine-handover', selectedBranch] })
    void queryClient.invalidateQueries({ queryKey: ['medicine-payments', selectedBranch] })
    void queryClient.invalidateQueries({ queryKey: ['pharmacy-workspace', selectedBranch] })
    void queryClient.invalidateQueries({ queryKey: ['pharmacy-reconciliation', selectedBranch] })
    void queryClient.invalidateQueries({ queryKey: batchQueryPrefix })
    if (selectedId) void queryClient.invalidateQueries({ queryKey: ['pharmacy-prescription', selectedId] })
  }
  const run = async (label: string, operation: () => Promise<unknown>) => {
    setBusy(label); setError(null); setNotice(''); setReconciledScope('')
    try { await operation(); refresh()
      setNotice(`${label} thành công.`); return true }
    catch (cause) {
      setError(cause)
      if (cause instanceof ApiClientError && ['PHARMACY_BATCH_UNAVAILABLE', 'PHARMACY_BATCH_EXPIRED', 'PHARMACY_STOCK_CHANGED',
        'PHARMACY_FEFO_REQUIRED', 'PHARMACY_PRESCRIPTION_EXPIRED'].includes(cause.code)) refresh()
      return false
    }
    finally { setBusy('') }
  }
  const selectPrescription = (id: string) => {
    setSelectedId(id); setReconciledScope('')
    setDispenseItemId(''); setDispenseBatchId(''); setDispenseQuantity(''); setDispenseAllergyReason('')
  }
  const selectBranch = (id: string) => {
    setBranchId(id); selectPrescription('')
    setEncounterId('')
    setLocationId(''); setBatchId(''); setStockQuantity(''); setReason('')
    setNewBatchMedicine(''); setBatchNumber(''); setExpiryDate('')
    setLocationCode(''); setLocationName('')
  }
  const stillCurrent = (operation: PendingOperation) => operation.context.userId === currentContext.current?.userId
    && operation.context.branchId === currentContext.current?.branchId
    && (operation.context.kind === 'pharmacy-receipt' || operation.context.entityId === currentContext.current?.entityId)
  const pendingMatches = (operation: PendingOperation) => operation.context.userId === user?.publicId
    && operation.context.branchId === selectedBranch && (operation.context.kind === 'pharmacy-receipt' || operation.context.entityId === selectedId)
  const reconcilePending = async (pending: PendingOperation) => {
    if (busy || reconciling || !pendingMatches(pending)) return
    setReconciling(true); setReconciledScope(''); setError(null)
    const { branchId, entityId, kind } = pending.context
    try {
      const verified = await verifyPendingOperation(pending.scope, () => stillCurrent(pending), async () => {
        await queryClient.cancelQueries({ queryKey: ['pharmacy-workspace', branchId] })
        if (kind === 'pharmacy-dispense') await queryClient.cancelQueries({ queryKey: ['pharmacy-prescription', entityId], exact: true })
        const workspaceResult = await apiClient.pharmacy.workspace(branchId, listFilter)
        const prescriptionResult = kind === 'pharmacy-dispense' ? await apiClient.pharmacy.getPrescription(entityId) : null
        if (!stillCurrent(pending)) return
        queryClient.setQueryData(workspaceKey, workspaceResult)
        if (prescriptionResult) queryClient.setQueryData(['pharmacy-prescription', entityId], prescriptionResult)
        void queryClient.invalidateQueries({ queryKey: ['pharmacy-dispensing-batches', branchId] })
      })
      if (verified) setReconciledScope(pending.scope)
    } catch (cause) { setError(cause) }
    finally { setReconciling(false) }
  }
  const createPrescription = async (event: FormEvent) => {
    event.preventDefault()
    let created = ''
    if (await run('Tạo đơn nháp', async () => { const result = await apiClient.pharmacy.createPrescription(encounterId,
      { validDays: Number(validDays) }); created = result.data.publicId })) {
      selectPrescription(created); setEncounterId('')
    }
  }
  const addItem = async (event: FormEvent) => {
    event.preventDefault()
    if (!selectedId) return
    if (await run('Thêm thuốc', () => apiClient.pharmacy.addItem(selectedId, {
      medicinePublicId: medicineId, prescribedQuantity: Number(prescribedQuantity), dose: dose.trim(),
      frequency: frequency.trim(), durationDays: durationDays ? Number(durationDays) : null,
      usageInstruction: usageInstruction.trim(), allergyOverrideReason: allergyReason.trim() || null,
    }))) { setMedicineId(''); setDose(''); setFrequency(''); setDurationDays(''); setUsageInstruction(''); setAllergyReason('') }
  }
  const receive = async (event: FormEvent) => {
    event.preventDefault()
    const currentWorkspace = workspace.data?.data
    if (!currentWorkspace?.locations.some((item) => item.publicId === locationId)
      || !currentWorkspace.batches.some((item) => item.publicId === batchId)) {
      setError(new Error('Chọn vị trí và lô thuộc chi nhánh đang xem trước khi nhập kho.'))
      return
    }
    const body = { locationPublicId: locationId, batchPublicId: batchId,
      quantity: Number(stockQuantity), reason: reason.trim() || null }
    const scope = `${user?.publicId}:pharmacy:receive:${selectedBranch}`
    if (await run('Nhập kho', () => executeIdempotent(scope, body,
      (key) => apiClient.pharmacy.receive(body, key), { userId: user!.publicId, branchId: selectedBranch, entityId: selectedBranch, kind: 'pharmacy-receipt' }))) {
      setBatchId(''); setStockQuantity(''); setReason('')
    }
  }
  const addMedicine = async (event: FormEvent) => {
    event.preventDefault()
    if (await run('Tạo danh mục thuốc', () => apiClient.pharmacy.createMedicine({ code: medicineCode.trim(),
      genericName: genericName.trim(), activeIngredient: activeIngredient.trim(), strength: strength.trim(),
      dosageForm: dosageForm.trim(), route: route.trim(), baseUnit: baseUnit.trim(), salePrice: Number(salePrice),
      allergenNames: medicineAllergens.split(/[,;\n]/).map((name) => name.trim()).filter(Boolean) }))) {
      setMedicineCode(''); setGenericName(''); setActiveIngredient(''); setMedicineAllergens('')
      setStrength(''); setDosageForm(''); setRoute('')
    }
  }
  const addBatch = async (event: FormEvent) => {
    event.preventDefault()
    if (await run('Đăng ký lô', () => apiClient.pharmacy.createBatch({ branchPublicId: selectedBranch,
      medicinePublicId: newBatchMedicine, batchNumber: batchNumber.trim(), expiryDate,
      purchasePrice: Number(purchasePrice), salePrice: Number(batchSalePrice) }))) {
      setNewBatchMedicine(''); setBatchNumber(''); setExpiryDate('')
    }
  }
  const addLocation = async (event: FormEvent) => {
    event.preventDefault()
    if (await run('Tạo vị trí kho', () => apiClient.pharmacy.createLocation({ branchPublicId: selectedBranch,
      code: locationCode.trim(), name: locationName.trim(), type: locationType,
      isDispensing: locationType === 'PHARMACY' }))) { setLocationCode(''); setLocationName('') }
  }
  const dispense = async (event: FormEvent) => {
    event.preventDefault()
    if (!openSession) return
    if (!batchesReady || prescription.isFetching || busy || reconciling) {
      setError(new Error('Cần tải danh sách lô và đơn thuốc hiện tại trước khi cấp.')); return
    }
    const item = selectedRxItem
    const candidates = dispensingLots(dispensingBatches.data?.data ?? [], item?.medicinePublicId,
      openSession.locationPublicId, rx?.branch.timezoneName)
    const batch = candidates.find((lot) => lot.publicId === dispenseBatchId && lot.expiryDate === candidates[0]?.expiryDate)
    const quantity = Number(dispenseQuantity)
    if (!item || !batch || !Number.isFinite(quantity) || quantity <= 0
      || quantity > dispensingLimit(item.prescribedQuantity, item.dispensedQuantity, batch.availableQuantity)) {
      setError(new Error('Chọn lô còn hạn theo FEFO, đúng quầy và số lượng không vượt lượng còn kê hoặc tồn khả dụng.'))
      return
    }
    const body = {
      prescriptionItemPublicId: dispenseItemId, batchPublicId: dispenseBatchId, quantity,
      allergyOverrideReason: dispenseAllergyReason.trim() || null,
    }
    const scope = `${user?.publicId}:pharmacy:dispense:${openSession.publicId}`
    if (await run('Cấp thuốc', () => executeIdempotent(scope, body,
      (key) => apiClient.pharmacy.dispense(openSession.publicId, body, key), { userId: user!.publicId, branchId: selectedBranch, entityId: selectedId, kind: 'pharmacy-dispense' }))) {
      setDispenseItemId(''); setDispenseBatchId(''); setDispenseQuantity(''); setDispenseAllergyReason('')
    }
  }

  if (branches.isLoading) return <div className="page-state">Đang tải phạm vi nhà thuốc…</div>
  if (branches.error) return <div className="page-state error-state">{message(branches.error)}</div>
  if (!branches.data?.data.length) return <div className="panel page-state">Tài khoản chưa có quyền nhà thuốc tại chi nhánh nào.</div>
  const data = workspace.data?.data
  const availableBatches = canLoadBatches && !dispensingBatches.isError ? dispensingBatches.data?.data ?? [] : []
  const eligibleBatches = dispensingLots(availableBatches, selectedRxItem?.medicinePublicId, selectedLocation, rx?.branch.timezoneName, now)
  const firstExpiry = eligibleBatches[0]?.expiryDate
  const uniqueBatches = [...new Map(data?.batches.map((lot) => [lot.publicId, lot]) ?? []).values()]
  const selectedBatch = eligibleBatches.find((lot) => lot.publicId === dispenseBatchId && lot.expiryDate === firstExpiry)
  const maxDispenseQuantity = selectedRxItem && selectedBatch
    ? dispensingLimit(selectedRxItem.prescribedQuantity, selectedRxItem.dispensedQuantity, selectedBatch.availableQuantity) : 0
  const quarantineId = data?.locations.find((location) => location.type === 'QUARANTINE')?.publicId
  const reverseToSellable = (line: NonNullable<typeof rx>['dispensedItems'][number]) => {
    const session = rx?.dispensations.find((item) => item.publicId === line.dispensationPublicId)
    if (!session || !window.confirm('Xác nhận thuốc còn nguyên vẹn, được bảo quản đúng và đã qua kiểm tra chất lượng để trở lại kho bán?')) return
    const why = window.prompt('Ghi kết quả kiểm tra và lý do hoàn về kho bán (tối thiểu 5 ký tự)')
    if (why?.trim()) void run('Hoàn về kho bán', () => apiClient.pharmacy.reverse(line.publicId, {
      returnLocationPublicId: session.locationPublicId, disposition: 'SELLABLE', reason: why.trim(),
      sellableInspectionConfirmed: true,
    }))
  }

  return <>
    <header><div><span className="eyebrow">QUẢN LÝ NHÀ THUỐC</span><h1>Đơn thuốc & nhà thuốc</h1>
      <p>Kê đơn, nhập lô, cấp thuốc FEFO và đối soát tồn theo chi nhánh.</p></div></header>
    <section className="panel clinical-toolbar"><label>Chi nhánh<select value={selectedBranch}
      disabled={Boolean(busy) || reconciling} onChange={(event) => selectBranch(event.target.value)}>
      {branches.data.data.map((branch) => <option key={branch.publicId} value={branch.publicId}>{branch.name}</option>)}</select></label>
      <button type="button" className="secondary" onClick={refresh}>Tải lại</button>
      <WorkListSearch key={selectedBranch} label="Tìm đơn theo bệnh nhân hoặc mã đơn" query={listQuery}
        disabled={Boolean(busy) || reconciling} onSearch={(next) => {
          if (selectedId) setSelectedId(selectedId) // Giữ đơn đang mở dù không khớp từ khóa.
          setListQuery(next)
        }} /></section>
    {notice && <div className="form-success" role="status">{notice}</div>}
    {Boolean(error) && <div className="form-error" role="alert">{message(error)}</div>}
    <PendingOperationPanel operations={pendingState.operations} legacyCount={pendingState.legacyCount} branches={branches.data.data}
      working={Boolean(busy) || reconciling} reconciledScope={reconciledScope} matches={pendingMatches}
      describe={(operation) => operation.context.kind === 'pharmacy-receipt' ? 'Kiểm tra phiếu nhập và tồn kho trước khi gửi giao dịch mới.' : workspace.data?.data.prescriptions.find((item) => item.publicId === operation.context.entityId)?.code ?? 'Mở đơn thuốc gốc để kiểm tra lịch sử cấp.'}
      open={(operation) => { selectBranch(operation.context.branchId); if (operation.context.kind === 'pharmacy-dispense') selectPrescription(operation.context.entityId) }}
      reconcile={(operation) => void reconcilePending(operation)}
      startNew={(operation) => {
        if (busy || reconciling || !pendingMatches(operation) || reconciledScope !== operation.scope) return
        if (!window.confirm('Bạn đã đối chiếu giao dịch thực tế, xác nhận kết quả và muốn bắt đầu giao dịch mới?')) return
        clearPendingOperation(operation.scope); setReconciledScope(''); setError(null)
      }} />
    {workspace.isLoading ? <section className="panel page-state">Đang tải danh mục và đơn thuốc…</section>
      : workspace.error ? <section className="panel error-state page-state">{message(workspace.error)}</section>
        : data && <>
          {requestedEncounterId && encounterId === requestedEncounterId
            && (!requestedBranchId || requestedBranchId === selectedBranch)
            && <div className="panel workflow-context">
            <strong>Lượt khám đã được chuyển từ màn Khám bệnh</strong>
            <span>Đơn hiện có của lượt khám sẽ được mở tự động; nếu chưa có, tạo đơn nháp bên dưới.</span>
          </div>}
          {canPrescribe && <CollapsiblePanel title="Tạo đơn từ lượt khám" defaultOpen={Boolean(requestedEncounterId)}>
            <form className="clinical-form-grid" onSubmit={(event) => void createPrescription(event)}>
              <label>Mã public ID lượt khám<input required value={encounterId}
                onChange={(event) => setEncounterId(event.target.value)} placeholder="Mở từ màn Khám bệnh" /></label>
              <label>Hiệu lực (ngày)<input type="number" required min="1" max="90" value={validDays}
                onChange={(event) => setValidDays(event.target.value)} /></label>
              <button type="submit" disabled={Boolean(busy)}>Tạo đơn DRAFT</button></form></CollapsiblePanel>}
          <div className="clinical-workspace"><CollapsiblePanel title="Đơn thuốc" detail={`${data.prescriptions.length} đơn`}
            scrollable className="compact-list-panel">
            <WorkListLimit truncated={data.prescriptionsTruncated} shown={data.prescriptions.length} noun="đơn thuốc" searching={Boolean(listQuery)}
              openHidden={hidesOpenWork(data.prescriptionsTruncated, data.prescriptions,
                (item) => ['DRAFT', 'ISSUED', 'PARTIALLY_DISPENSED'].includes(item.status))} />
            {!data.prescriptions.length && <p>{listQuery ? 'Không có đơn thuốc nào khớp từ khóa.' : 'Chưa có đơn thuốc trong phạm vi này.'}</p>}
            {data.prescriptions.map((entry) => <button type="button" key={entry.publicId}
              className={`clinical-list-item ${selectedId === entry.publicId ? 'selected' : ''}`}
              disabled={Boolean(busy) || reconciling} onClick={() => selectPrescription(entry.publicId)}><span className="status">{prescriptionStatuses[entry.status]}</span>
              <strong>{entry.patientName}</strong><small>{entry.code} · {entry.patientCode}</small>
              <small>{entry.itemCount} thuốc · Hạn {entry.validUntil ?? 'chưa phát hành'}</small></button>)}</CollapsiblePanel>
            <div className="clinical-detail">{!selectedId ? <section className="panel page-state">Chọn đơn thuốc để xem chi tiết.</section>
              : prescription.isLoading ? <section className="panel page-state">Đang tải đơn thuốc…</section>
                : prescription.error ? <section className="panel error-state page-state">{message(prescription.error)}</section>
                  : rx && <>
                    <section className="panel"><div className="detail-heading"><div><h2>{rx.code}</h2>
                      <p>{rx.patientName} · {rx.patientCode} · Hạn {rx.validUntil ?? '—'}</p></div>
                      <div className="action-row"><span className="status">{prescriptionStatuses[rx.status]}</span>
                        {canUseBilling && <Link className="secondary workflow-link"
                          to={workflowUrl('/billing', { branchId: selectedBranch, encounterId: rx.encounterPublicId })}>
                          Mở tại thu ngân</Link>}
                        {['ISSUED', 'PARTIALLY_DISPENSED', 'DISPENSED'].includes(rx.status)
                          && <button type="button" className="secondary"
                            onClick={() => openPrintDocument(prescriptionPrintDocument(rx, user?.displayName ?? null))}>
                            In đơn thuốc</button>}</div></div>
                      {!!rx.drugAllergies.length && <div className="notice" role="alert">
                        Dị ứng thuốc: {rx.drugAllergies.map((allergy) => `${allergy.allergenName} (${allergy.severity})`).join(', ')}</div>}
                      {rx.items.map((item) => <article className="clinical-record" key={item.publicId}>
                        <strong>{item.medicineName} · {item.strength}</strong>
                        {medicineDirections(item).map((line) => <p key={line}>{line}</p>)}
                        <p>Số lượng: {amount(item.prescribedQuantity)} {data.medicines.find((medicine) =>
                            medicine.publicId === item.medicinePublicId)?.baseUnit ?? ''}</p>
                      </article>)}
                      {!rx.items.length && <p>Đơn chưa có thuốc.</p>}
                      {canPrescribe && rx.status === 'DRAFT' && <div className="action-row">
                        <button type="button" disabled={Boolean(busy) || !rx.items.length}
                          onClick={() => void run('Phát hành đơn', () => apiClient.pharmacy.issue(rx.publicId))}>Phát hành đơn</button>
                        <button type="button" className="secondary" disabled={Boolean(busy)}
                          onClick={() => { const why = window.prompt('Lý do hủy đơn thuốc');
                            if (why) void run('Hủy đơn', () => apiClient.pharmacy.cancelPrescription(rx.publicId, why)) }}>Hủy đơn</button></div>}
                      {canPrescribe && rx.status === 'ISSUED' && <button type="button" className="secondary" disabled={Boolean(busy)}
                        onClick={() => { const why = window.prompt('Lý do hủy đơn thuốc');
                          if (why) void run('Hủy đơn', () => apiClient.pharmacy.cancelPrescription(rx.publicId, why)) }}>Hủy đơn</button>}
                    </section>
                    {canPrescribe && rx.status === 'DRAFT' && <section className="panel"><h2>Thêm thuốc</h2>
                      <form className="clinical-form-grid" onSubmit={(event) => void addItem(event)}>
                        <label>Thuốc<select required value={medicineId} onChange={(event) => setMedicineId(event.target.value)}>
                          <option value="">Chọn thuốc</option>{data.medicines.map((med) => <option key={med.publicId} value={med.publicId}>
                            {med.genericName} · {med.strength}</option>)}</select></label>
                        <label>Số lượng<input type="number" required min="0.001" step="0.001" value={prescribedQuantity}
                          onChange={(event) => setPrescribedQuantity(event.target.value)} /></label>
                        <label>Liều<input required maxLength={100} value={dose} onChange={(event) => setDose(event.target.value)} /></label>
                        <label>Tần suất<input required maxLength={100} value={frequency} onChange={(event) => setFrequency(event.target.value)} /></label>
                        <label>Số ngày<input type="number" min="1" max="365" value={durationDays}
                          onChange={(event) => setDurationDays(event.target.value)} /></label>
                        <label>Hướng dẫn<input required maxLength={1000} value={usageInstruction}
                          onChange={(event) => setUsageInstruction(event.target.value)} /></label>
                        <label>Lý do override dị ứng (khi có quyền)<input minLength={10} maxLength={500} value={allergyReason}
                          onChange={(event) => setAllergyReason(event.target.value)} /></label>
                        <button type="submit" disabled={Boolean(busy)}>Thêm vào đơn</button></form></section>}
                    {canDispense && ['ISSUED', 'PARTIALLY_DISPENSED'].includes(rx.status) && <section className="panel"><h2>Soạn thuốc nội bộ</h2>
                      <p>Chuẩn bị thuốc theo lô để chốt số tiền cho lễ tân. Bước này chưa xác nhận đã giao thuốc cho bệnh nhân.</p>
                      {!openSession ? <div className="clinical-form-grid"><label>Quầy cấp<select value={locationId}
                        onChange={(event) => setLocationId(event.target.value)}><option value="">Chọn quầy</option>
                        {data.locations.filter((loc) => loc.isDispensing).map((loc) => <option key={loc.publicId} value={loc.publicId}>
                          {loc.name}</option>)}</select></label><button type="button" disabled={Boolean(busy) || !locationId}
                          onClick={() => void run('Mở phiên cấp', () => apiClient.pharmacy.openDispensation(rx.publicId, locationId))}>Mở phiên cấp</button></div>
                        : <><p>Phiên {openSession.code} · quầy {data.locations.find((loc) => loc.publicId === selectedLocation)?.name}</p>
                          <form className="clinical-form-grid" onSubmit={(event) => void dispense(event)}>
                            <label>Dòng kê<select required value={dispenseItemId} onChange={(event) => { setDispenseItemId(event.target.value); setDispenseBatchId('') }}>
                              <option value="">Chọn thuốc còn thiếu</option>{rx.items.filter((item) => Number(item.dispensedQuantity) < Number(item.prescribedQuantity))
                                .map((item) => <option key={item.publicId} value={item.publicId}>{item.medicineName} · còn {amount(Number(item.prescribedQuantity) - Number(item.dispensedQuantity))}</option>)}</select></label>
                            <label>Lô FEFO<select required value={dispenseBatchId} disabled={!batchesReady || Boolean(busy) || reconciling}
                              onChange={(event) => setDispenseBatchId(event.target.value)}>
                              <option value="">{dispensingBatches.isFetching ? 'Đang tải lô…' : 'Chọn lô'}</option>{eligibleBatches.map((lot) => <option key={lot.publicId} value={lot.publicId} disabled={lot.expiryDate !== firstExpiry}>
                                {lot.batchNumber} · hạn {lot.expiryDate} · tồn {amount(lot.availableQuantity)}{lot.expiryDate !== firstExpiry ? ' · Cấp lô hạn gần trước' : ' · FEFO'}</option>)}</select></label>
                            <label>Số lượng<input required type="number" min="0.001" max={maxDispenseQuantity} step="0.001" value={dispenseQuantity}
                              aria-describedby="dispense-quantity-limit"
                              onChange={(event) => setDispenseQuantity(event.target.value)} />
                              <small id="dispense-quantity-limit">{selectedRxItem && selectedBatch
                                ? `Tối đa ${amount(maxDispenseQuantity)} ${data.medicines.find((medicine) => medicine.publicId === selectedRxItem.medicinePublicId)?.baseUnit ?? ''}; còn trên đơn ${amount(dispensingLimit(selectedRxItem.prescribedQuantity, selectedRxItem.dispensedQuantity, selectedRxItem.prescribedQuantity))}, tồn lô ${amount(selectedBatch.availableQuantity)}.`
                                : 'Chọn dòng kê và lô để xem số lượng có thể cấp.'}</small></label>
                            <label>Lý do xác nhận lại dị ứng (nếu cảnh báo)<input minLength={10} maxLength={500}
                              value={dispenseAllergyReason} onChange={(event) => setDispenseAllergyReason(event.target.value)} /></label>
                            <button type="submit" disabled={Boolean(busy) || reconciling || !batchesReady || prescription.isFetching || maxDispenseQuantity <= 0}>Soạn thuốc vào phiếu</button>
                            {canLoadBatches && dispensingBatches.isError && <div className="form-error" role="alert">
                              <p>{message(dispensingBatches.error)}</p><button type="button" className="secondary"
                                disabled={dispensingBatches.isFetching} onClick={refresh}>Tải lại lô</button></div>}
                            {batchesReady && !eligibleBatches.length && <p role="status">Không có lô còn hạn và còn tồn tại quầy này. Kiểm tra hoặc bổ sung tồn kho.</p>}
                            {batchesReady && dispenseBatchId && !selectedBatch && <p role="alert">Lô đã chọn không còn đủ điều kiện FEFO. Chọn lại lô hạn gần còn khả dụng.</p>}
                            {selectedBatch && <p>Cấp hết lô có hạn gần trước khi chuyển sang lô hạn xa. Không cấp lô hết hạn trong ngày.</p>}
                          </form>
                          <div className="action-row"><button type="button" disabled={Boolean(busy)}
                            onClick={() => void run('Chốt phiếu soạn để lễ tân thu tiền', () => apiClient.pharmacy.completeDispensation(openSession.publicId))}>Chốt phiếu soạn & chờ thanh toán</button>
                            <button type="button" className="secondary" disabled={Boolean(busy)}
                              onClick={() => { const why = window.prompt('Lý do hủy phiên');
                                if (why) void run('Hủy phiên cấp', () => apiClient.pharmacy.cancelDispensation(openSession.publicId, why)) }}>Hủy phiên</button></div></>}
                    </section>}
                    {canDispense && <MedicineHandoverPanel key={rx.publicId} branchId={selectedBranch} prescriptionId={rx.publicId} busy={busy} run={run} />}
                    {!!rx.dispensedItems.length && <CollapsiblePanel title="Lịch sử soạn thuốc" detail={`${rx.dispensedItems.length} dòng soạn`} defaultOpen={false} scrollable>
                      {rx.dispensedItems.map((line) => { const returned = Number(line.returnedQuantity)
                        const held = Math.round((Number(line.quantity) - returned) * 1000) / 1000
                        const handedOver = Boolean(rx.dispensations.find((session) => session.publicId === line.dispensationPublicId)?.handedOverAtUtc)
                        const item = rx.items.find((entry) => entry.publicId === line.prescriptionItemPublicId)
                        const medicineName = item ? `${item.medicineName} · ${item.strength}` : 'Thuốc không còn trong đơn'
                        const unit = data.medicines.find((medicine) => medicine.publicId === item?.medicinePublicId)?.baseUnit ?? ''
                        return <article className="clinical-record" key={line.publicId}>
                        <strong>{medicineName}</strong>
                        <p>Lô {line.batchNumber} · {amount(line.quantity)} {unit} × {amount(line.unitPrice)} ₫</p>
                        <p>{line.reversed ? 'Đã đảo' : handedOver ? 'Đã giao cho bệnh nhân' : 'Đang hiệu lực'}{returned > 0 && ` · Đã trả lại ${amount(returned)}`}</p>
                        {line.allergyOverrideReason && <small>Đã xác nhận dị ứng lúc cấp: {line.allergyOverrideReason}</small>}
                        {canDispense && user && handedOver && held > 0 && <MedicineReturnForm itemId={line.publicId} medicineName={medicineName} unit={unit} userId={user.publicId} held={held}
                          quarantineId={quarantineId} busy={Boolean(busy)} run={run} reload={() => prescription.refetch({ throwOnError: true })} />}
                        {canDispense && !line.reversed && !handedOver && <div className="action-row">
                          <button type="button" className="secondary" disabled={Boolean(busy)}
                            onClick={() => reverseToSellable(line)}>Hoàn về kho bán sau kiểm tra</button>
                          {quarantineId && <button type="button" className="secondary" disabled={Boolean(busy)}
                            onClick={() => { const why = window.prompt('Lý do đảo cấp phát vào cách ly');
                              if (why) void run('Đảo vào cách ly', () => apiClient.pharmacy.reverse(line.publicId,
                                { returnLocationPublicId: quarantineId, disposition: 'QUARANTINE', reason: why,
                                  sellableInspectionConfirmed: false })) }}>Đảo vào cách ly</button>}
                        </div>}
                      </article> })}</CollapsiblePanel>}
                  </>}</div></div>
          {canInventory && <><CollapsiblePanel title="Nhập kho" defaultOpen={false}>
            <form className="clinical-form-grid" onSubmit={(event) => void receive(event)}>
              <label>Vị trí<select required value={locationId} onChange={(event) => setLocationId(event.target.value)}>
                <option value="">Chọn kho</option>{data.locations.map((loc) => <option key={loc.publicId} value={loc.publicId}>{loc.name}</option>)}</select></label>
              <label>Lô<select required value={batchId} onChange={(event) => setBatchId(event.target.value)}>
                <option value="">Chọn lô</option>{uniqueBatches.map((lot) => <option key={lot.publicId} value={lot.publicId}>{lot.batchNumber}</option>)}</select></label>
              <label>Số lượng<input required type="number" min="0.001" step="0.001" value={stockQuantity}
                onChange={(event) => setStockQuantity(event.target.value)} /></label>
              <label>Ghi chú<input maxLength={500} value={reason} onChange={(event) => setReason(event.target.value)} /></label>
              <button type="submit" disabled={Boolean(busy)}>Ghi nhập kho</button></form></CollapsiblePanel>
            <CollapsiblePanel title="Tồn tại chi nhánh" detail={`${data.batches.length} lô tại vị trí`} defaultOpen={false} scrollable>
            {data.batches.map((lot) => <p className="clinical-record" key={`${lot.publicId}-${lot.locationPublicId}`}>
              {data.medicines.find((med) => med.publicId === lot.medicinePublicId)?.genericName} · {lot.batchNumber} · hạn {lot.expiryDate}
              {' · '}{data.locations.find((loc) => loc.publicId === lot.locationPublicId)?.name}: {amount(lot.availableQuantity)}</p>)}
            {!data.batches.length && <p>Chưa có lô nhập kho.</p>}</CollapsiblePanel>
            <section className="panel">{!!data.lowStock.length && <div className="notice" role="status">Tồn thấp: {data.lowStock.map((item) => item.medicineName).join(', ')}</div>}
            <h3>Đối soát ledger</h3>{reconcile.isLoading ? <p>Đang đối soát…</p>
              : reconcile.error ? <div className="form-error">{message(reconcile.error)}</div>
                : reconcile.data?.data.length ? reconcile.data.data.map((diff) => <p className="form-error" key={`${diff.locationPublicId}-${diff.batchPublicId}`}>
                  Lô {diff.batchNumber}: balance {diff.balanceQuantity}, ledger {diff.ledgerQuantity}</p>)
                  : <p>Balance khớp ledger.</p>}
          </section>
            <CollapsiblePanel title="Vị trí kho và quầy" defaultOpen={false}><form className="clinical-form-grid" onSubmit={(event) => void addLocation(event)}>
              <label>Mã vị trí<input required maxLength={30} value={locationCode} onChange={(event) => setLocationCode(event.target.value)} /></label>
              <label>Tên vị trí<input required maxLength={150} value={locationName} onChange={(event) => setLocationName(event.target.value)} /></label>
              <label>Loại<select value={locationType} onChange={(event) => setLocationType(event.target.value as typeof locationType)}>
                <option value="WAREHOUSE">Kho</option><option value="PHARMACY">Quầy cấp</option>
                <option value="CABINET">Tủ thuốc</option><option value="QUARANTINE">Cách ly</option></select></label>
              <button type="submit" disabled={Boolean(busy)}>Tạo vị trí</button></form></CollapsiblePanel>
            <CollapsiblePanel title="Đăng ký lô mới" defaultOpen={false}><form className="clinical-form-grid" onSubmit={(event) => void addBatch(event)}>
              <label>Thuốc<select required value={newBatchMedicine} onChange={(event) => setNewBatchMedicine(event.target.value)}>
                <option value="">Chọn thuốc</option>{data.medicines.map((med) => <option key={med.publicId} value={med.publicId}>{med.genericName}</option>)}</select></label>
              <label>Số lô<input required maxLength={80} value={batchNumber} onChange={(event) => setBatchNumber(event.target.value)} /></label>
              <label>Hạn dùng<input required type="date" value={expiryDate} onChange={(event) => setExpiryDate(event.target.value)} /></label>
              <label>Giá nhập<input required type="number" min="0" step="0.01" value={purchasePrice} onChange={(event) => setPurchasePrice(event.target.value)} /></label>
              <label>Giá bán<input required type="number" min="0" step="0.01" value={batchSalePrice} onChange={(event) => setBatchSalePrice(event.target.value)} /></label>
              <button type="submit" disabled={Boolean(busy)}>Tạo lô</button></form></CollapsiblePanel></>}
          {canCatalog && <CollapsiblePanel title="Danh mục thuốc cấp tổ chức" defaultOpen={false}>
            <form className="clinical-form-grid" onSubmit={(event) => void addMedicine(event)}>
              <label>Mã thuốc<input required maxLength={30} value={medicineCode} onChange={(event) => setMedicineCode(event.target.value)} /></label>
              <label>Tên thuốc<input required maxLength={250} value={genericName} onChange={(event) => setGenericName(event.target.value)} /></label>
              <label>Hoạt chất<input required maxLength={500} value={activeIngredient} onChange={(event) => setActiveIngredient(event.target.value)} /></label>
              <label>Dị nguyên chuẩn hóa<input required maxLength={1000} value={medicineAllergens}
                onChange={(event) => setMedicineAllergens(event.target.value)}
                placeholder="Mỗi hoạt chất cách nhau bởi dấu phẩy" /></label>
              <label>Hàm lượng<input required maxLength={100} value={strength} onChange={(event) => setStrength(event.target.value)} /></label>
              <label>Dạng bào chế<input required maxLength={100} value={dosageForm} onChange={(event) => setDosageForm(event.target.value)} /></label>
              <label>Đường dùng<input required maxLength={100} value={route} onChange={(event) => setRoute(event.target.value)} /></label>
              <label>Đơn vị<input required maxLength={30} value={baseUnit} onChange={(event) => setBaseUnit(event.target.value)} /></label>
              <label>Giá bán tham chiếu<input required type="number" min="0" step="0.01" value={salePrice} onChange={(event) => setSalePrice(event.target.value)} /></label>
              <button type="submit" disabled={Boolean(busy)}>Tạo thuốc</button></form></CollapsiblePanel>}
          {canUseClinical && <p><Link className="secondary workflow-link" to={workflowUrl('/clinical', {
            branchId: selectedBranch, encounterId: rx?.encounterPublicId || encounterId, clinicalStep: 'FINISH',
          })}>Quay lại lượt khám & hoàn tất</Link></p>}
        </>}
  </>
}
