# Kịch bản kiểm thử lịch khám 13–19/10/2026

## Dữ liệu đã tạo trong SQL Server local

- Chi nhánh `MAIN`, dịch vụ **Khám đa khoa** (`CONSULT_GENERAL`), bác sĩ **Trần An** (`doctor.demo`), phòng `CONSULT-01`.
- Mỗi ngày có ca **08:00–12:00**, đã được bác sĩ xác nhận và Admin công bố. Ca sinh **8 slot, mỗi slot 30 phút**. Tổng cộng **7 ca, 56 slot**.
- Mỗi ngày có lịch **ONLINE 09:00** của `patient.demo` (Nguyễn An Bình) và lịch **COUNTER 10:00** của một bệnh nhân mẫu; tất cả đã `CONFIRMED`. Còn **6 slot trống/ngày**: 08:00, 08:30, 09:30, 10:30, 11:00, 11:30, tùy thời điểm và chính sách đặt chỗ khi thao tác.
- Có sẵn danh mục thuốc mẫu `D26-MED-01` đến `D26-MED-40` và lô/tồn kho mẫu từ seed showcase hiện tại. Thuốc chỉ phục vụ kiểm thử local.
- Ba yêu cầu báo bận thử ngày **13/10, 08:00–14:00** của `d26.doctor.03` (Lê Thu Hà),
  `d26.doctor.04` (Phạm Đức Long) và `d26.doctor.05` (Võ Thanh Tâm) đang **Chờ duyệt**,
  mỗi yêu cầu có **0 lịch hẹn trùng**. `admin.demo` có thể tự bấm **Duyệt nghỉ** trên màn **Ca và khung giờ**.

| Ngày | ONLINE 09:00 — `patient.demo` | COUNTER 10:00 — bệnh nhân mẫu |
| --- | --- | --- |
| 13/10 | `LH-20261013-000001-1` | `LH-20261013-000002-1` — Võ Bảo Ngọc |
| 14/10 | `LH-20261014-000001-1` | `LH-20261014-000002-1` — Đặng Nhật Hào |
| 15/10 | `LH-20261015-000001-1` | `LH-20261015-000002-1` — Bùi Mỹ Duyên |
| 16/10 | `LH-20261016-000001-1` | `LH-20261016-000002-1` — Hoàng Quốc Việt |
| 17/10 | `LH-20261017-000001-1` | `LH-20261017-000002-1` — Đỗ Thị Kim Chi |
| 18/10 | `LH-20261018-000001-1` | `LH-20261018-000002-1` — Ngô Hoài Nam |
| 19/10 | `LH-20261019-000001-1` | `LH-20261019-000002-1` — Nguyễn Phương Uyên |

Các mã lịch trên là kết quả đã kiểm tra ở database local này. Khi seed ở database mới, số thứ tự trong mã có thể khác; tìm theo ngày, bệnh nhân và giờ là chắc chắn hơn.

## Khởi động hoặc tạo lại bộ dữ liệu

Ở thư mục gốc dự án, chạy `npm run dev`. Admin Web ở `http://localhost:5173`, User Web ở `http://localhost:5174`. Mật khẩu mặc định của các tài khoản `.demo` là `ClinicDemo@2026!` nếu chưa đặt `DEMO_ACCOUNT_PASSWORD` khác.

Nếu dùng database local khác, áp dụng schema, chạy `npm run seed:demo-accounts -w @clinic/auth-service`, rồi chạy seed showcase hiện có để có bệnh nhân và thuốc D26. Sau đó chạy **theo thứ tự**:

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\be\database\seeds\demo-appointment-week-2026-10-13-schedules.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\be\database\seeds\demo-appointment-week-2026-10-13-bookings.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -f 65001 -i .\be\database\seeds\demo-time-off-approval-2026-10-13.sql
```

Hai script giữ nguyên ca, slot và lịch phù hợp khi chạy lại. Script lịch dừng nếu slot đã có lịch khác; sau khi có check-in/khám, nó không đặt lại những lịch đã chuyển trạng thái. Không dùng seed để xóa dữ liệu bệnh nhân hay lượt khám đã phát sinh.

## Đi theo từng màn hình

### 1. Admin kiểm tra ca và slot đã có

1. Đăng nhập **Admin Web** bằng `admin.demo` → menu **Ca và khung giờ** (`/schedules`). Chọn chi nhánh `MAIN`. Tìm bác sĩ **Trần An** trong **Ca làm việc và đề xuất**. Mỗi ca 08:00–12:00 phải là **Đã công bố** và có **8 slot đã tạo**.
2. Ở **Lịch trực đã công bố**, nhập **Từ ngày = 2026-10-13**, lọc bác sĩ **Trần An**. Kiểm tra cả 7 ngày đến 19/10. Bấm liên kết **Lịch hẹn** ở ca để chuyển sang danh sách lịch/slot tương ứng.
3. Để thử tự tạo một ca *khác* qua giao diện: tại **Đề xuất ca làm việc**, chọn bác sĩ, phòng, thứ, thời lượng slot, giờ bắt đầu/kết thúc và ngày hiệu lực tương lai không trùng ca đã seed → lưu đề xuất. Đăng nhập `doctor.demo` → **Lịch của tôi** (`/my-schedules`) → **Xác nhận ca**. Trở lại `admin.demo` → **Ca và khung giờ** → **Công bố ca** → nhập ngày ở **Từ/Đến** → **Sinh slot**. Không tạo lại ca trùng 13–19/10.

### 2. Bệnh nhân xem và thử đặt online

1. Đăng nhập **User Web** bằng `patient.demo` → **Lịch khám** (`/booking`) → **Lịch của bạn**. Bảy lịch 09:00 phải hiện **Đã xác nhận**. Chọn ngày 13/10 để đi tiếp luồng tiếp nhận bên dưới.
2. Để kiểm tra thao tác đặt mới: trong **Thông tin đặt lịch**, chọn **Hồ sơ đi khám = Nguyễn An Bình**, **Chi nhánh = MAIN**, **Dịch vụ = Khám đa khoa**, **Bác sĩ = Trần An**, **Ngày bắt đầu tìm = 2026-10-14**; nhập **Lý do khám = Kiểm thử đặt lịch online** → **Tìm trong ngày** → chọn một slot trống, ví dụ **11:00**, rồi **Giữ chỗ**.
3. Lịch mới ở trạng thái **Chờ xác nhận** trong thời gian giữ chỗ 15 phút. Đăng nhập `receptionist.demo` hoặc `admin.demo` ở **Admin Web** → **Lịch hẹn** (`/appointments`) → **Ngày khám = 2026-10-14**, **Trạng thái = Chờ xác nhận** → tìm **Nguyễn An Bình** → **Xác nhận**. Quay lại User Web → **Tải lại** để thấy **Đã xác nhận**. Có thể thử **Đổi lịch** hoặc **Hủy lịch** trên lịch mới này; không sửa lịch 09:00 nếu còn dùng kịch bản tiếp nhận.

### 3. Lễ tân xem lịch tại quầy và đặt thêm lịch offline

1. Đăng nhập **Admin Web** bằng `receptionist.demo` → **Lịch hẹn** → **Chi nhánh = MAIN**, **Ngày khám = 2026-10-13**, **Trạng thái = Tất cả**. Thấy lịch 09:00 **Nguyễn An Bình** và 10:00 **Võ Bảo Ngọc** của **Trần An**; dùng **In phiếu hẹn** nếu muốn kiểm tra bản in. Đổi ngày lần lượt 14–19/10 để xem từng cặp lịch.
2. Để thử đặt thêm tại quầy: bấm **Tạo lịch** trong **Đặt lịch tại quầy** → **Tìm bệnh nhân** bằng `D26-PAT-022` hoặc tên bệnh nhân mẫu khác → **Tìm** → chọn hồ sơ → **Dịch vụ = Khám đa khoa**, **Lý do khám = Kiểm thử đặt tại quầy** → đặt **Ngày khám = 2026-10-15** ở thanh lọc → **Tìm slot 2026-10-15** → chọn slot trống có bác sĩ **Trần An**, ví dụ **11:30**. Lịch COUNTER được xác nhận ngay.

### 4. Đúng ngày hẹn: phát số, tiếp nhận và thu phí

Các bước này thực hiện **trong ngày nghiệp vụ 13/10** (hoặc ngày tương ứng 14–19/10), không làm trước ngày hẹn. Chi nhánh MAIN hiện cho check-in từ **120 phút trước** đến **180 phút sau** giờ hẹn; walk-in chỉ hiện slot có thể phục vụ trong khoảng chờ **45 phút**.

1. `receptionist.demo` → **Tiếp nhận** (`/reception`) → chi nhánh `MAIN`. Trong **Người đến khám**, chọn **Đã đặt online** → **Lịch đã xác nhận = 09:00 · Nguyễn An Bình** → đối chiếu CCCD demo, nhập **4 số cuối = 0001** → **Phát số & in phiếu**. Mã `LH-...` là mã giữ lịch, số vừa in mới là số gọi ở quầy.
2. Ở **Hàng chờ đăng ký** bấm **Gọi số kế tiếp** → trên số vừa gọi bấm **Làm hồ sơ**. Hồ sơ online đã gắn sẵn; chọn **Ưu tiên = Thường**, **Thu tiền bằng = Tiền mặt** → đánh dấu **Đã nhận tiền khám...** (chỉ sau khi giả lập thu tiền trong môi trường test) → **Hoàn tất & in phiếu khám**. Sau bước này lượt khám và hàng đợi phòng khám mới xuất hiện.
3. Để thử người **đến trực tiếp**, chọn **Đến trực tiếp** → **Tên trên giấy tờ = Lê Khánh Ngân** (`D26-PAT-023`, chưa có lịch mẫu trong tuần) → để trống 4 số cuối vì hồ sơ mẫu này không có CCCD → **Phát số & in phiếu** → **Gọi số kế tiếp** → **Làm hồ sơ** → tìm `D26-PAT-023` và chọn hồ sơ. Có thể dùng **Tạo hồ sơ mới** với dữ liệu giả để thử nhánh tạo mới riêng. Chọn **Dịch vụ = Khám đa khoa**, **Bác sĩ = Trần An**, **Phòng = CONSULT-01** khi các lựa chọn còn slot trong 45 phút; nhập **Lý do khám = Kiểm thử walk-in** → chọn ưu tiên/phương thức thu → đánh dấu đã thu → **Hoàn tất & in phiếu khám**.
4. Lịch COUNTER 10:00 đã đặt sẵn có thể mở ở **Lịch hẹn → Mở tại tiếp nhận**, hoặc tìm tại **Lịch chờ check-in** trên màn **Tiếp nhận** rồi bấm **Check-in** theo luồng tiếp nhận lịch hẹn. Không tạo thêm lịch trùng slot 10:00.
5. Trong **Hàng đợi hiện tại**, lễ tân bấm **Gọi bệnh nhân kế tiếp** để gọi vào phòng; có thể **In phiếu**. Bác sĩ chỉ bắt đầu khám bình thường sau khi số chuyển sang trạng thái đã gọi.

### 5. Bác sĩ khám và kê đơn

1. Đăng nhập **Admin Web** bằng `doctor.demo` → **Khám bệnh** (`/clinical`) → `MAIN` → **Lượt khám của tôi** → chọn Nguyễn An Bình hoặc bệnh nhân walk-in vừa tiếp nhận. Khi số đã được gọi, bấm **Bắt đầu khám**.
2. Ở **Sinh hiệu**, nhập dữ liệu mô phỏng hợp lệ (ví dụ nhiệt độ `36.5`, mạch `72`) → **Ghi lần đo**. Ở **Nội dung khám**, nhập `Dữ liệu khám thử nghiệm` vào trường phù hợp → **Lưu nội dung khám**. Ở **Chẩn đoán**, nhập **Mã chẩn đoán = DEMO-01**, **Tên chẩn đoán = Tình huống mô phỏng**, **Loại = Cuối cùng**, đánh dấu **Chẩn đoán chính** → **Ghi chẩn đoán**.
3. Khi lượt còn **Đang khám**, bấm **Kê đơn thuốc** để chuyển sang **Nhà thuốc** (`/pharmacy`) với lượt khám đã chọn → **Hiệu lực (ngày) = 1** → **Tạo đơn DRAFT**. Trong **Thêm thuốc**, chọn một thuốc mẫu `D26-MED-*`, nhập **Số lượng = 1**, **Liều/Tần suất/Hướng dẫn = DỮ LIỆU THỬ — KHÔNG SỬ DỤNG** (chỉ trong local test), **Số ngày = 1** → **Thêm vào đơn** → **Phát hành đơn**. Không dùng đơn demo cho người bệnh thật.
4. Quay lại **Khám bệnh** → chọn đúng lượt → **Hoàn tất** → **Ký hồ sơ** → **Công bố cho bệnh nhân**. `patient.demo` vào **User Web → Kết quả** (`/records`) → **Tải lại** để thấy hồ sơ 09:00 sau khi công bố.
5. Nếu muốn thử cấp phát và hóa đơn: đăng nhập `pharmacist.demo` → **Nhà thuốc** → chọn đơn đã phát hành → mở quầy cấp, chọn lô và số lượng → **Cấp thuốc**; `cashier.demo` → **Thu ngân** → chọn lượt khám → **Tạo hóa đơn**, kiểm tra khoản phí khám đã thu được đối trừ, rồi phát hành và ghi nhận phần còn lại theo màn hình. Hai vai trò này tách khỏi bốn tài khoản chính vì quyền cấp thuốc/thu ngân không thuộc bác sĩ hoặc lễ tân.

## Kiểm tra nhanh bằng SQL

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -W -Q "SELECT CONVERT(char(10),s.service_date_local,23) AS ngay,COUNT(*) AS slot FROM dbo.appointment_slots s JOIN dbo.doctors d ON d.doctor_id=s.doctor_id JOIN dbo.employees e ON e.employee_id=d.employee_id WHERE e.employee_code='DEMO-DOCTOR' AND s.service_date_local BETWEEN '20261013' AND '20261019' GROUP BY s.service_date_local ORDER BY ngay;"
```

Trước khi thao tác tiếp nhận, kết quả phải là **8 slot/ngày**, gồm **2 lịch đã xác nhận** và **6 slot trống/ngày**. Trạng thái lịch/slot sẽ đổi khi chạy kịch bản từ 13/10 trở đi.
