# Database

## Sửa và xóa dòng thuốc trong đơn nháp

Áp dụng sau `20261222_patient_record_prescriptions.sql` và trước khi chạy bản API mới; thiếu migration này, API mới không mở được đơn có thuốc. Baseline đã chứa thay đổi.

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -I -f 65001 -i .\be\database\migrations\20261222_prescription_item_edit.sql
npx tsx be/database/tests/prescription-item-edit.test.mts
```

- Chỉ bác sĩ kê đơn được sửa/xóa, và chỉ khi đơn còn `DRAFT`. Sau phát hành, nội dung vẫn bị khóa.
- Mỗi lần sửa/xóa phải gửi phiên bản dòng đang xem; dòng đã đổi ở nơi khác thì bị từ chối thay vì ghi đè.
- Mỗi lần sửa đều kiểm tra lại dị ứng, kể cả khi không đổi thuốc. Hết xung đột thì lý do xác nhận dị ứng cũ được xóa khỏi dòng.
- Nhật ký giữ nội dung trước/sau khi sửa và nội dung dòng đã xóa.

`PREVIEW_MIGRATION=1` nạp thử migration trong transaction rồi rollback. Trước khi chạy file rollback, triển khai lại API và Admin Web bản cũ.

## Đơn thuốc trong hồ sơ bệnh nhân

Áp dụng sau `20261222_work_list_limits.sql` và trước khi chạy bản API mới; thiếu migration này, API mới hiển thị hồ sơ như không có đơn thuốc. Baseline đã chứa thay đổi.

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -I -f 65001 -i .\be\database\migrations\20261222_patient_record_prescriptions.sql
npx tsx be/database/tests/patient-record-prescriptions.test.mts
```

- Hồ sơ đã ký và công bố trả kèm đơn đã phát hành, gồm cả đơn đã hủy (đánh dấu rõ) và số lượng đã giao, đã trả lại. Áp dụng cho cả hồ sơ công bố trước đây.
- Không trả đơn nháp, ghi chú chuyên môn, lý do hủy, lý do bỏ qua cảnh báo dị ứng, lô hay vị trí kho.
- Chỉ thuốc đã xác nhận giao mới tính là đã giao; thuốc mới soạn thì chưa.

`PREVIEW_MIGRATION=1` nạp thử migration trong transaction rồi rollback. Trước khi chạy file rollback, triển khai lại API bản cũ.

## Giới hạn danh sách công việc

Áp dụng sau `20261222_medicine_returns.sql` và trước khi chạy bản API mới, vì API gửi thêm tham số tìm kiếm. Baseline đã chứa thay đổi.

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -I -f 65001 -i .\be\database\migrations\20261222_work_list_limits.sql
npx tsx be/database/tests/work-list-limits.test.mts
```

- Lượt khám (100), phiếu chỉ định chờ thu (200), đơn thuốc (150), lượt khám và hóa đơn ở thu ngân (300): việc chưa xong xếp trước lịch sử. Thủ tục trả dư một dòng để API báo còn dữ liệu.
- Tham số `@query` tìm theo tên, mã bệnh nhân hoặc mã chứng từ, kể cả mục ngoài giới hạn. `@encounter_public_id` giữ lượt khám đang mở ở đầu danh sách nhà thuốc và thu ngân.
- Danh mục thuốc và lô còn tồn hoặc còn hạn không bị cắt. Lô vừa hết hạn vừa hết tồn không còn trong danh sách lô.

`PREVIEW_MIGRATION=1` nạp thử migration trong transaction rồi rollback. Trước khi chạy file rollback, triển khai lại API bản cũ.

## Trả thuốc sau khi giao và hoàn tiền

Áp dụng sau `20261222_service_result_correction.sql` và trước khi chạy bản API mới, vì API gọi các thủ tục mới. Baseline đã chứa thay đổi.

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -I -f 65001 -i .\be\database\migrations\20261222_medicine_returns.sql
npx tsx be/database/tests/medicine-returns.test.mts
```

- Nhà thuốc nhận trả theo từng dòng đã giao, trả được nhiều lần nhưng không quá số bệnh nhân còn giữ. Thuốc luôn vào khu cách ly. Trước khi giao vẫn dùng đảo cấp phát; sau khi giao thì đảo bị chặn.
- Chưa có hóa đơn: hóa đơn sau này chỉ tính số còn giữ. Đang nháp: dòng thuốc giảm ngay. Đã phát hành: hóa đơn giữ nguyên, phần trả ghi giảm trong `medicine_returns`.
- Thu ngân hoàn tiền ở bước riêng, cần quyền `PAYMENT_REFUND`. Số phải hoàn tính từ số dư thật và phải khớp khi ghi nhận.
- Hóa đơn đã phát hành có phần bảo hiểm bị chặn nhận trả, vì hệ thống chưa lưu phần bảo hiểm của từng thuốc.
- Nhận trả không mở lại đơn để cấp tiếp. Báo cáo doanh thu trừ phần ghi giảm vào ngày trả.

`PREVIEW_MIGRATION=1` nạp thử migration trong transaction rồi rollback. File rollback từ chối chạy khi đã có phiếu trả.

## Đính chính kết quả dịch vụ

Áp dụng sau `20261222_service_order_cancellation.sql` và trước khi chạy bản API mới, vì API đọc các cột mới. Baseline đã chứa thay đổi.

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -I -f 65001 -i .\be\database\migrations\20261222_service_result_correction.sql
npx tsx be/database/tests/service-result-correction.test.mts
```

- Mỗi lần đính chính thêm một phiên bản `AMENDED` kèm lý do; phiên bản cũ giữ nguyên và vẫn nằm trong nội dung ký.
- Bác sĩ phụ trách đính chính được mọi kết quả của lượt; kỹ thuật viên chỉ đính chính kết quả do mình nhập.
- Chỉ đính chính khi lượt đang khám. Sau khi ký, bác sĩ bổ sung bằng phụ lục.

`PREVIEW_MIGRATION=1` nạp thử migration trong transaction rồi rollback. Rollback giữ cột `correction_reason` và các phiên bản đã có.

## Hủy riêng một chỉ định và hoàn tiền chỉ định

Áp dụng sau `20261222_insurance_and_cancelled_prescriptions.sql`. Baseline đã chứa thay đổi.

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -I -f 65001 -i .\be\database\migrations\20261222_service_order_cancellation.sql
npx tsx be/database/tests/service-order-cancellation.test.mts
```

- Bác sĩ phụ trách hủy được từng chỉ định chưa có kết quả khi đang khám, bắt buộc lý do và If-Match. Công khám không hủy riêng.
- Tiền đã thu của chỉ định đã hủy được hoàn đủ một lần tại Thu ngân, cần quyền `PAYMENT_REFUND`.
- Khoản chưa hoàn chặn hủy lượt khám. Khi phát hành hóa đơn, khoản đó được đối trừ vào các chi phí khác; nếu vượt tiền phải trả thì phải hoàn trước.
- Dịch vụ thu cùng phí tiếp nhận phải hoàn phí tiếp nhận trước khi hủy.

Đặt `PREVIEW_MIGRATION=1` khi chạy test để nạp thử migration trong transaction rồi rollback, không thay đổi database.
Dùng `20261222_service_order_cancellation.rollback.sql` để khôi phục.

## Hóa đơn có bảo hiểm và đơn thuốc của lượt khám đã hủy

Áp dụng sau `20261215_separate_reception_number_issue.sql`. Chạy từ thư mục gốc dự án; baseline đã chứa thay đổi.

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -I -f 65001 -i .\be\database\migrations\20261222_insurance_and_cancelled_prescriptions.sql
npx tsx be/database/tests/insurance-and-cancelled-prescriptions.test.mts
```

- Đồng bộ và phát hành hóa đơn giữ nguyên phần bảo hiểm. Nếu phần bảo hiểm lớn hơn tổng tiền mới, hệ thống từ chối và không tự giảm.
- Hủy lượt khám sẽ hủy luôn đơn thuốc chưa cấp và phiên cấp rỗng. Còn tiền thuốc chưa hoàn thì không hủy được lượt.
- Nhà thuốc không mở được phiên cấp cho lượt đã hủy, kể cả đơn còn sót từ trước migration. Migration không sửa dữ liệu cũ.

Dùng `20261222_insurance_and_cancelled_prescriptions.rollback.sql` để khôi phục các thủ tục trước đó.

## Tách màn hình Phát số và Tiếp nhận

Database đã cài cần migration sau để cấp số trực tiếp trước khi nhập hồ sơ bệnh nhân.
Chạy từ thư mục gốc dự án. File baseline đã chứa thay đổi.

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\be\database\migrations\20261215_separate_reception_number_issue.sql
```

Dùng `20261215_separate_reception_number_issue.rollback.sql` để khôi phục yêu cầu
nhập tên khi phát số. Cần xử lý các số chưa có tên đang chờ hoặc đã gọi trước khi rollback.

## Ảnh hồ sơ bác sĩ

Với database đã cài, chạy từ thư mục gốc của dự án:

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\be\database\migrations\20261201_doctor_portraits.sql
```

Admin lưu ảnh trong hồ sơ nhân sự. Cổng bệnh nhân chỉ đọc ảnh của bác sĩ đang có trong danh mục công khai. Baseline gốc đã có thay đổi này. Script rollback `20261201_doctor_portraits.rollback.sql` khôi phục giao diện SQL trước đó và giữ lại ảnh đã lưu.

## Thanh toán tại lễ tân và đối chiếu dấu đỏ trước khi khám/nhận thuốc

Database đã cài trước 01/12/2026 cần áp dụng sau các migration ngày 30/11:

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\migrations\20261201_reception_paid_handover.sql
npx tsx be/database/tests/reception-paid-handover.test.mts
```

Lệnh test chạy từ gốc repository, dùng dữ liệu tổng hợp và rollback từng ca. Baseline gốc đã chứa migration.

Nhà thuốc soạn nội bộ bằng quy trình FEFO hiện có và chốt phiếu; đây là xuất tồn vào phiếu chuẩn bị, chưa phải xác nhận giao cho bệnh nhân. Lễ tân mở **Tiếp nhận → Thanh toán thuốc & đóng dấu**, đối chiếu số tiền theo giá lô thực tế, ghi nhận khoản thu và in phiếu để ký/đóng dấu đỏ. Nhà thuốc kiểm tra đúng bệnh nhân, số phiếu và dấu đỏ rồi mới **Xác nhận giao thuốc**. API kiểm tra khoản thu ròng, hoàn tiền, trạng thái phiên, hạn đơn, hạn/trạng thái lô và dị ứng hiện tại; thao tác giao lặp lại không tạo lần giao mới.

`dispensation_prepayments` nối các phiếu thu với payment ledger. Hóa đơn cuối lượt tự đối trừ các khoản thuốc này đúng một lần; khoản thu đã phân bổ sang hóa đơn được hoàn theo luồng hóa đơn. Trước khi giao và trước khi phân bổ, lễ tân có thể hoàn khoản thuốc với lý do và khóa thử lại. Soạn/hủy/đảo thuốc tiếp tục tuân thủ sổ kho hiện có; sau khi đảo phải đối chiếu khoản thu trước khi giao hoặc thu thêm. Dịch vụ không thu phí vẫn cần xác nhận quầy, không tạo payment có số tiền bằng 0.

Khám tiếp được đăng ký/thu phí tại lễ tân như trước. API bắt đầu khám nay yêu cầu `paymentReceiptChecked=true` và kiểm tra đủ tiền dịch vụ ban đầu, kể cả khi dùng quyền gọi khám ngoại lệ. Chỉ định có giá dương luôn yêu cầu thu trước, không cho caller tắt cờ thu tiền. Dấu đỏ là kiểm tra vật lý của nhân viên, không được suy ra chỉ từ việc in đơn/phiếu chỉ định.

Rollback chỉ dùng trước khi phát sinh phiếu thu mới hoặc xác nhận giao thuốc, đồng thời quay lại bản ứng dụng tương ứng:

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\migrations\20261201_reception_paid_handover.rollback.sql
```

Script từ chối rollback nếu đã có lịch sử mới; khi đó dùng migration tiếp theo để bảo toàn payment ledger và audit.

File SQL hiện tại nằm ở thư mục gốc: `../../quan_ly_phong_kham.sql`.

## Tiếp nhận liên tục theo phòng và dịch vụ

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\migrations\20261127_walk_in_room_routing.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\seeds\continuous-reception-catalog.sql
```

Migration thêm `room_service_assignments` (dịch vụ được thực hiện ở phòng) và
`room_doctor_coverage` (bác sĩ phụ trách, trạng thái nhận bệnh). Khách trực tiếp
không cần ca/slot, không giữ slot và không làm giảm chỗ đặt hẹn. SQL chọn phòng
có ít lượt WAITING/IN_PROGRESS nhất khi đăng ký; kiểm tra giá, bác sĩ, giấy phép,
phân công chi nhánh và doctor_services. Retry trả lại lượt đã tạo trước khi xếp
phòng lại, nên thay đổi phân công sau giao dịch không tạo khoản thu trùng.

Seed chỉ dành cho development, cần bộ nhân sự D26 từ `clinic-showcase-data.sql`.
Thêm 7 nhóm, 22 dịch vụ, 21 phòng/khu vực mã `C247-*`, 22 ánh xạ và bác sĩ minh
họa phụ trách. X-quang và siêu âm đều thuộc IMAGING nhưng được ánh xạ riêng,
không suy ra phòng chỉ bằng loại IMAGING. Giá là số minh họa bằng VND. Seed chạy
lại không tạo trùng và không ghi đè giá, bác sĩ, phòng hoặc lịch sử có sẵn.

Baseline candidate đã chứa migration. Chạy regression trên database thử đã có
seed bằng `tests/continuous-reception.test.sql`; mỗi ca tự rollback.

Đối chiếu giấy tờ ngay khi lễ tân chọn hồ sơ (chỉ trả bốn ký tự cuối, giữ phạm vi
chi nhánh và permission hiện có):

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\migrations\20261127_reception_patient_identity.sql
```

SQL vẫn từ chối giấy tờ không khớp khi đăng ký; API ánh xạ mã lỗi sang thông báo
tiếng Việt, không chuyển nguyên văn thông báo ODBC ra giao diện. Bản sửa không
thay đổi số định danh bệnh nhân hay bốn số cuối đã ghi khi phát số.

Danh sách 74 bảng theo luồng và số lượng dữ liệu minh họa nằm trong [TABLE_USAGE.md](TABLE_USAGE.md).

Đây là baseline cần xử lý các mục P0 trong `PROJECT_PLAN.md` trước khi đóng băng
thành migration `V001`. Không sửa trực tiếp database production; mọi thay đổi sau
baseline phải là migration tăng dần và có script rollback phù hợp.

Chạy baseline và các regression test trên SQL Server:

```powershell
sqlcmd -S localhost -E -C -b -i ..\..\quan_ly_phong_kham.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\tests\auth-session.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\tests\staff-rbac.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\tests\staff-safety.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\tests\password-lifecycle.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\tests\patient-registration.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\tests\patient-link.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\tests\catalog-directory.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\tests\patient-registry.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\tests\patient-merge.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\tests\scheduling-appointments.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\tests\reception-queue.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\tests\registration-workflow.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\tests\audit-view.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\tests\delivery-operations.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\tests\clinical-core.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\tests\pharmacy-core.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\tests\pharmacy-fefo.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\tests\pharmacy-allergy.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\tests\billing-core.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\tests\reports-core.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\tests\notifications-outbox.test.sql
.\tests\reception-queue.concurrent.ps1
.\tests\billing-issuance.concurrent.ps1
.\tests\billing-payment.concurrent.ps1
.\tests\pharmacy-dispense.concurrent.ps1
```

Với database đã cài baseline trước đó, áp dụng thủ tục đọc slot theo ngày:

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\migrations\20261012_schedule_slots_by_date.sql
```

Để bảng gọi số công khai hiển thị cả số đang chờ, áp dụng migration sau:

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\migrations\20261013_public_queue_board_waiting.sql
```

Để gọi ngay số khám của bệnh nhân đã check-in, kể cả trước giờ hẹn:

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\migrations\20261013_call_checked_in_early.sql
```

Để bác sĩ phụ trách xem trước số kế tiếp, bỏ qua hoặc gọi lại số khám ngay trên màn Khám bệnh:

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\migrations\20261019_doctor_queue_actions.sql
```

Để tách số và thứ tự gọi tại quầy trực tiếp (`D`) và quầy đặt online (`H`),
áp dụng migration sau trên database đã có luồng đăng ký khám:

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\migrations\20261106_reception_lanes.sql
```

Rollback chỉ thực hiện được trước khi phát số `D` hoặc `H` đầu tiên, vì sau đó
đổi lại số trên phiếu của bệnh nhân sẽ gây nhầm lẫn:

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\migrations\20261106_reception_lanes.rollback.sql
```

Để chỉ hiển thị và đặt lịch vào phòng phù hợp với loại dịch vụ (khám, xét nghiệm,
chẩn đoán hình ảnh, thủ thuật; tiêm chủng dùng phòng thủ thuật), áp dụng:

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\migrations\20261106_service_room_routing.sql
```

Migration này cũng kiểm tra lại loại phòng khi đặt hoặc đổi lịch và khi tiếp nhận
trực tiếp. Dịch vụ `OTHER` tiếp tục dùng phòng theo lịch đã cấu hình. Rollback:

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\migrations\20261106_service_room_routing.rollback.sql
```

Để bác sĩ tạo chỉ định cần thu trước, lễ tân xác nhận thu tiền và khoản thu được
đối trừ khi phát hành hóa đơn, áp dụng:

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\migrations\20261106_clinical_service_prepayment.sql
```

Kiểm thử giao dịch chỉ định, thu tiền idempotent và đối trừ hóa đơn:

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\tests\clinical-service-prepayment.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\tests\clinical-service-prepayment-gate.test.sql
```

Để sửa retry khoản thu dịch vụ, áp dụng migration sau cùng (sau migration thu
trước ngày 06/11). Migration kiểm tra khóa thanh toán trên toàn ledger, trả lại
đúng khoản thu khi retry và chặn cùng khóa nhưng khác chỉ định, người thu hoặc
thông tin thanh toán. Tham số OUTPUT được xóa trước khi xử lý để giá trị cũ không
làm bỏ qua việc ghi nhận tiền. Baseline candidate đã chứa cùng bản sửa.

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\migrations\20261127_service_prepayment_retry.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\tests\service-prepayment-retry.test.sql
```

Regression dùng seed `clinic-showcase-data.sql` và rollback từng ca, gồm retry sau
khi hoàn tất kết quả, tham số OUTPUT có sẵn giá trị, khóa bị dùng lại và hai quầy
khác người thu. Không có thay đổi dữ liệu hoặc cấu trúc bảng trong migration này.

Seed ba bộ dữ liệu development xuyên suốt mọi bảng nghiệp vụ (script idempotent,
không dùng cho production):

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\seeds\development-sample-data.sql
```

Các bản ghi bảo mật/hạ tầng trong seed đều ở trạng thái vô hiệu hoặc kết thúc để
không tạo thông tin đăng nhập và không bị worker xử lý như tác vụ thật.

Xóa riêng bộ dữ liệu `SAMPLE3` mà không ảnh hưởng dữ liệu khác:

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\seeds\remove-development-sample-data.sql
```

Mọi test dùng transaction và rollback; không để lại tài khoản, session hoặc
password reset/patient registration challenge hoặc patient link thử nghiệm.
Các harness concurrency tạo rồi xóa đúng dữ liệu fixture của chúng; audit record
queue, billing và pharmacy được giữ lại vì audit log là append-only theo thiết kế.
## Migration ngày 30/11/2026

Database đã có dữ liệu cần chạy các migration sau trước khi dùng bản web mới.

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\be\database\migrations\20261130_draft_invoice_prepayment.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\be\database\migrations\20261130_clinical_care_workspace.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -I -f 65001 -i .\be\database\migrations\20261130_appointment_overdue_range.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -I -f 65001 -i .\be\database\migrations\20261130_reception_payment_amount_guard.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -I -f 65001 -i .\be\database\migrations\20261130_dispensing_batches.sql
```

Lệnh trên chạy từ thư mục gốc dự án. Baseline đã chứa các thay đổi này. Migration đầu bổ sung dự kiến đối trừ tiền thu trước trên hóa đơn nháp. Migration sau thêm hàng chăm sóc của điều dưỡng và hàng kết quả của kỹ thuật viên theo chi nhánh công tác, với quyền execute riêng cho API.

Migration `20261130_appointment_overdue_range.sql` mở rộng tra cứu lịch theo khoảng tối đa 31 ngày và lọc CONFIRMED đã hết giờ tại SQL, giữ nguyên phạm vi chi nhánh/bác sĩ. API báo 422 nếu có hơn 200 lịch khớp để người dùng thu hẹp bộ lọc, tránh bỏ sót âm thầm. Chữ ký gọi cũ theo một ngày vẫn hoạt động.

Migration `20261130_reception_payment_amount_guard.sql` kiểm tra số tiền nhân viên đã xác nhận trong cùng transaction tiếp nhận/thu chỉ định. Khi số tiền thay đổi, trả lỗi 53824 (API 422/REGISTRATION_PRICE_CHANGED) và rollback trước khi trả lỗi. Caller cũ bỏ qua expectedAmount vẫn hoạt động; web mới luôn gửi số tiền đã hiển thị. Replay đúng giao dịch trả lại khoản thu cũ.

Migration `20261130_dispensing_batches.sql` thêm thủ tục đọc lô còn hạn, còn tồn theo dòng kê và quầy của phiên cấp. Áp dụng migration trước khi cập nhật Clinic Service và Admin Web. Clinic API có quyền thực thi thủ tục, còn quyền xem lô được kiểm tra theo quyền cấp thuốc và chi nhánh của phiên cấp.

Kiểm thử SQL với fixture được rollback sau mỗi lần chạy.

```powershell
npx tsx be/database/tests/clinical-care.test.mts
npx tsx be/database/tests/clinical-care.test.mts lab-vitals
npx tsx be/database/tests/appointment-overdue-range.test.mts
npx tsx be/database/tests/pharmacy-billing-guards.test.mts
npx tsx be/database/tests/pharmacy-dispensing-batches.test.mts
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -I -f 65001 -i .\be\database\tests\continuous-reception.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -I -f 65001 -i .\be\database\tests\service-prepayment-retry.test.sql
```

Test khoảng ngày lịch hẹn chỉ đọc dữ liệu demo local tháng 10/2026, đối chiếu đủ bản ghi, phạm vi bác sĩ/chi nhánh, chặn tài khoản bệnh nhân và tương thích truy vấn theo ngày.

Test `pharmacy-billing-guards.test.mts` dùng phần chuẩn bị fixture của `pharmacy-fefo.test.sql`, kiểm tra 10 ca điều kiện cấp thuốc/phát hành và rollback sau từng ca. Cần các danh mục và quầy MAIN-PH của seed development.

Test `pharmacy-dispensing-batches.test.mts` dùng cùng fixture FEFO và bổ sung 501 lô của thuốc khác, kiểm tra danh sách theo quầy, các lô cùng hạn, quyền dược sĩ ngoài chi nhánh và dòng kê sai. Tất cả dữ liệu thử nghiệm được rollback.
