# Hệ thống quản lý phòng khám tư nhân

Monorepo cho hệ thống quản lý phòng khám gồm cổng quản trị, ứng dụng đặt lịch,
API gateway, các dịch vụ nghiệp vụ và SQL Server.

## Thành phần

- `fe/admin-web`: React 19 + Vite dành cho quản trị viên và nhân viên.
- `fe/user-web`: React 19 + Vite, cổng web riêng dành cho bệnh nhân.
- `fe/mobile`: Expo/React Native dành cho bệnh nhân.
- `be/gateway`: ASP.NET Core + Ocelot, cổng vào duy nhất tại cổng `5000`.
- `be/services/auth-service`: xác thực và phân quyền, cổng `4001`.
- `be/services/clinic-service`: nghiệp vụ phòng khám, cổng `4002`.
- `be/workers/scheduler-worker`: tác vụ nền, cổng kiểm tra sức khỏe `4010`.
- `quan_ly_phong_kham.sql`: cơ sở dữ liệu SQL Server hiện tại.
- `PROJECT_PLAN.md`: kiến trúc, chức năng và lộ trình triển khai chi tiết.

## Yêu cầu môi trường

- Node.js 24 và npm 11.
- .NET SDK 10.
- SQL Server Developer/Express và `sqlcmd`.
- Android Studio hoặc thiết bị có Expo Go nếu chạy mobile Android.

## Khởi tạo lần đầu

```powershell
Copy-Item .env.example .env
npm install
dotnet restore be/gateway/ClinicGateway.csproj
```

Sửa `.env` bằng bí mật cục bộ; tuyệt đối không commit file này. Tạo cơ sở dữ liệu:

```powershell
sqlcmd -S localhost -E -C -i .\quan_ly_phong_kham.sql
```

Tạo quản trị viên đầu tiên (chỉ chạy được khi bảng tài khoản còn trống):

```powershell
$env:BOOTSTRAP_ADMIN_USERNAME = 'admin'
$env:BOOTSTRAP_ADMIN_DISPLAY_NAME = 'Quản trị viên'
$securePassword = Read-Host 'Mật khẩu admin (tối thiểu 12 ký tự)' -AsSecureString
$env:BOOTSTRAP_ADMIN_PASSWORD = [Net.NetworkCredential]::new('', $securePassword).Password
npm run bootstrap:admin -w @clinic/auth-service
Remove-Item Env:BOOTSTRAP_ADMIN_USERNAME, Env:BOOTSTRAP_ADMIN_DISPLAY_NAME, Env:BOOTSTRAP_ADMIN_PASSWORD
```

Script băm mật khẩu bằng Argon2id trước khi gọi stored procedure; dự án không có mật
khẩu admin mặc định. Có thể đặt thêm `BOOTSTRAP_ADMIN_EMAIL` trước khi chạy.

### Tài khoản mẫu cho môi trường development

Sau khi áp dụng schema, có thể tạo bộ tài khoản mẫu bằng lệnh:

```powershell
npm run seed:demo-accounts -w @clinic/auth-service
```

Script tạo `manager.demo`, `doctor.demo`, `nurse.demo`, `receptionist.demo`,
`pharmacist.demo`, `cashier.demo`, `lab.demo` và `patient.demo`. Nếu database
hoàn toàn trống, script tạo thêm `admin.demo`; nếu không, script dùng Admin toàn
cục đang hoạt động để cấp quyền. Mật khẩu chung mặc định là `ClinicDemo@2026!`;
có thể truyền mật khẩu khác qua biến `DEMO_ACCOUNT_PASSWORD`. Script chỉ chạy ở
development, có thể chạy lại mà không tạo trùng và không ghi đè tài khoản đã có.

Hai tài khoản bác sĩ mẫu dùng để thử ca X-quang và xét nghiệm (`d26.doctor.08`,
`d26.doctor.30`) ban đầu không có mật khẩu đăng nhập được công bố. Chỉ trên
database development, cấp mật khẩu thử nghiệm cho đúng hai tài khoản này bằng:

```powershell
npm run enable:showcase-doctor-logins -w @clinic/auth-service
```

Mật khẩu mặc định là `ClinicDemo@2026!`; có thể thay bằng `DEMO_ACCOUNT_PASSWORD`.

Kịch bản dữ liệu lịch khám 13–19/10/2026 cho `admin.demo`, `doctor.demo`,
`receptionist.demo` và `patient.demo`: xem
[hướng dẫn ca, slot, đặt lịch online/tại quầy và khám bệnh](be/database/seeds/DEMO_APPOINTMENT_WEEK_2026-10-13.md).

## Chạy dự án

```powershell
# Gateway, API, worker, Admin Web và User Web
npm run dev

# Mobile chạy ở terminal riêng
npm run dev:mobile

# Hoặc chỉ chạy cổng web bệnh nhân
npm run dev:user
```

Ở chế độ development qua LAN, mobile tự thay `localhost` trong địa chỉ API bằng
địa chỉ LAN của máy chạy Expo. Chỉ dùng gateway HTTP này với dữ liệu demo trên
mạng riêng đáng tin cậy; điện thoại và máy tính cần ở cùng mạng và Windows
Firewall chỉ nên cho phép cổng `5000` trên mạng Private/LocalSubnet. Có thể đặt
`EXPO_PUBLIC_API_BASE_URL` trong `fe/mobile/.env.local` để dùng API khác (ví dụ
`http://10.0.2.2:5000/api/v1` cho Android Emulator). Expo Tunnel không chuyển
tiếp cổng gateway; trường hợp đó cần một API HTTPS truy cập được từ Internet.
Bản preview/production bắt buộc cấu hình `EXPO_PUBLIC_API_BASE_URL` dùng HTTPS.

- Admin Web: `http://localhost:5173`
- User Web: `http://localhost:5174`
- Gateway: `http://localhost:5000`
- Kiểm tra gateway: `http://localhost:5000/health/live`
- Kiểm tra toàn bộ dependency: `http://localhost:5000/health/ready`
- JWKS xác minh access token: `http://localhost:5000/.well-known/jwks.json`

User Web có các luồng bệnh nhân trên trình duyệt: khám phá danh sách và trang chi tiết
chi nhánh, chuyên khoa, bác sĩ, dịch vụ và giá; đăng ký OTP, đăng nhập, khôi phục
mật khẩu bằng liên kết hoặc mã; đặt/đổi/hủy lịch; liên kết hồ sơ; xem kết quả đã
công bố, quản lý tài khoản và đổi mật khẩu. Nếu API không ở
`localhost:5000`, đặt `VITE_API_BASE_URL` trong `fe/user-web/.env.local` và thêm
origin của User Web vào `WEB_ALLOWED_ORIGINS` cùng `Cors:AllowedOrigins` của Gateway.

Sau khi đăng nhập bằng Admin hoặc Manager, mở mục **Nhân sự** để tạo/cập nhật
nhân viên, hồ sơ bác sĩ, khóa/mở tài khoản và quản lý role theo chi nhánh. Manager
chỉ thao tác trong chi nhánh được phân quyền; quản lý role yêu cầu Admin toàn cục.
Các cập nhật hồ sơ dùng `ETag`/`If-Match` để không ghi đè thay đổi đồng thời.

Admin toàn cục có thể mở **Bệnh nhân**, chọn hồ sơ nguồn rồi dùng **Gộp hồ sơ
trùng** để tìm hồ sơ chuẩn, xem dữ liệu liên quan và nhập lý do đối chiếu. Hệ thống
chặn gộp khi định danh không tương thích, còn công việc hoặc liên kết chờ xử lý,
quyền truy cập xung đột, hoặc cả hai hồ sơ đều có liên hệ khẩn cấp đang dùng.
Hồ sơ nguồn trở thành bí danh tra cứu;
lượt khám đã ký, đơn thuốc và hóa đơn giữ khóa bệnh nhân gốc để bảo toàn lịch sử
và dấu SHA-256. Liên kết tài khoản đang hoạt động được chuyển sang hồ sơ chuẩn,
dị ứng và bệnh nền của cả hai hồ sơ được đọc chung, và thao tác có lịch sử audit.

Ở môi trường development, liên kết quên mật khẩu được ghi ra terminal của Auth
Service với cờ `developmentOnly`. Khi chạy production phải cấu hình adapter gửi:

```dotenv
PASSWORD_RESET_DELIVERY_MODE=webhook
PASSWORD_RESET_URL=https://admin.example.com/reset-password
PASSWORD_RESET_WEBHOOK_URL=https://notification.example.com/password-reset
PASSWORD_RESET_WEBHOOK_BEARER_TOKEN=replace-with-a-long-random-secret
```

Webhook nhận JSON gồm `type`, `channel`, `recipient`, `displayName`, `resetUrl` và
`expiresAtUtc`. Auth Service từ chối khởi động production nếu URL không dùng HTTPS,
thiếu bearer secret hoặc vẫn dùng console delivery.

Mobile hiện có luồng đăng ký bệnh nhân bằng email hoặc SMS, xác minh OTP rồi đăng
nhập. Development ghi OTP ra terminal Auth Service với cờ `developmentOnly`.
Production phải dùng HMAC secret riêng và webhook HTTPS:

```dotenv
PATIENT_REGISTRATION_BRANCH_CODE=MAIN
AUTH_OTP_HASH_SECRET=replace-with-at-least-32-random-characters
AUTH_OTP_DELIVERY_MODE=webhook
AUTH_OTP_WEBHOOK_URL=https://notification.example.com/auth-otp
AUTH_OTP_WEBHOOK_BEARER_TOKEN=replace-with-a-long-random-secret
PATIENT_LINK_REQUEST_TTL_DAYS=7
PATIENT_LINK_MAX_REQUESTS_PER_DAY=5
```

Webhook OTP nhận `type=AUTH_OTP`, `channel`, `recipient`, `displayName`, `otp` và
`expiresAtUtc`. OTP mặc định hết hạn sau 10 phút, tối đa năm lần thử và ba yêu cầu
mỗi contact trong một giờ.

Sau khi đăng nhập, bệnh nhân mở **Hồ sơ được ủy quyền** để xem hồ sơ có thể đặt
lịch, gửi yêu cầu liên kết hồ sơ cũ/người thân bằng mã bệnh nhân + ngày sinh,
hủy yêu cầu đang chờ hoặc thu hồi quyền không còn dùng. API luôn tiếp nhận yêu
cầu theo cùng một cách dù thông tin có khớp hay không; chỉ yêu cầu khớp mới vào
hàng đợi nhân viên. Lễ tân/Manager có permission `PATIENT_PORTAL_LINK_MANAGE`
mở **Liên kết hồ sơ** trên Admin Web, đối chiếu giấy tờ rồi duyệt hoặc từ chối.
Yêu cầu mặc định hết hạn sau 7 ngày và tối đa 5 yêu cầu mỗi tài khoản trong 24 giờ.
Với liên kết `SELF` đã xác minh, bệnh nhân có thể mở **Liên hệ khẩn cấp** trong
Hồ sơ được ủy quyền trên Web hoặc Mobile để thêm, sửa, xóa tối đa 5 người và chọn
một người chính. Khi hồ sơ vừa được người khác cập nhật, ứng dụng yêu cầu tải lại
trước khi lưu để tránh ghi đè. Liên kết người thân không có quyền sửa mục này.

Admin/Manager có permission `MASTER_DATA_MANAGE` mở **Danh mục** để quản lý phòng,
giá và khả dụng dịch vụ theo chi nhánh. Chỉ Admin toàn cục được tạo, sửa hoặc
ngừng định nghĩa dịch vụ dùng chung. Giá mới có ngày hiệu lực, lịch sử không chồng
nhau và giá giao dịch cũ không bị sửa ngược. Các directory công khai tại
`/api/v1/public/branches`, `/specialties`, `/services` và `/doctors` chỉ trả dữ
liệu đang hoạt động, bác sĩ nhận lịch online và giá VND đang có hiệu lực.

Admin/Manager/Lễ tân có permission `PATIENTS_MANAGE` mở **Bệnh nhân** trên Admin
Web để tra cứu theo chi nhánh, kiểm tra hồ sơ có thể trùng, tạo hồ sơ hành chính
và cập nhật với `ETag`. Hồ sơ có thể trùng cần lý do xác nhận trước khi cấp mã
mới; số định danh đã dùng ở chi nhánh khác sẽ bị từ chối mà không trả thông tin
chi nhánh đó. Hồ sơ hành chính có thể lưu tối đa 5 liên hệ khẩn cấp, với đúng một
liên hệ chính; thay đổi dùng `If-Match`, giữ bản cũ ngừng hiệu lực và ghi audit.
API lâm sàng `/api/v1/patients/{patientId}/clinical-summary` chỉ trả dị ứng/bệnh nền
cho bác sĩ hoặc điều dưỡng có lượt chăm sóc đang mở, và audit mỗi lần đọc. Cùng
phạm vi này được ghi dị ứng/bệnh nền và ngừng hiệu lực hoặc giải quyết với lý do;
dị ứng thuốc được nối với danh mục dị nguyên dùng khi kê/cấp thuốc.
Patient/guardian không dùng endpoint nội bộ này; họ chỉ đọc hồ sơ
đã ký và công bố qua tab **Kết quả** cùng liên kết hồ sơ còn hiệu lực.

Bệnh nhân mở **Đặt lịch khám** trên Mobile để chọn hồ sơ được ủy quyền, chi nhánh,
dịch vụ, ngày và slot còn trống; sau đó có thể xem, đổi hoặc hủy lịch. Admin/Manager/
Lễ tân có permission phù hợp mở **Lịch hẹn** để đặt lịch tại quầy, xác nhận, hủy và
ghi no-show. Admin/Manager mở **Ca & slot** để tạo ca có khoảng nghỉ và sinh slot.
Booking/reschedule yêu cầu idempotency key; hệ thống khóa slot trong SQL để chống
double-booking. Worker tự hết hạn hold/đơn thuốc, sinh trước slot và lập lịch
reminder theo chu kỳ cấu hình bởi `APPOINTMENT_HOLD_SWEEP_MS`,
`PRESCRIPTION_EXPIRY_SWEEP_MS`, `SLOT_GENERATION_SWEEP_MS` và
`APPOINTMENT_REMINDER_SWEEP_MS`. Mỗi lượt quét đơn dùng tối đa
`PRESCRIPTION_EXPIRY_BATCH_SIZE` bản ghi.

Worker publish outbox và gửi notification theo batch bằng lease trong SQL, vì vậy
nhiều instance không xử lý đồng thời cùng một bản ghi. Lỗi được retry exponential
rồi chuyển dead-letter sau `DELIVERY_MAX_ATTEMPTS`; delivery là at-least-once và
consumer outbox phải dedupe theo `eventId`. Chế độ `console` chỉ dùng development
và không ghi payload/người nhận vào log. Production bắt buộc cấu hình hai webhook
HTTPS có bearer token và login SQL riêng chỉ thuộc `clinic_job_executor`:

Webhook nhận thêm header `Idempotency-Key`: `eventId` cho outbox và mã thông báo
cho notification. Bên nhận cần dùng khóa này để chống gửi trùng khi worker tự
thử lại hoặc Admin đưa dead-letter vào hàng chờ. Trong **Xử lý nền**, Admin có
thể xem tác vụ lỗi và gửi lại sau khi đối chiếu với bên nhận; thông báo về lịch
hẹn cũ, quá giờ hoặc đã đổi địa chỉ nhận sẽ bị từ chối khi gửi lại. Mỗi lần gửi
lại cần lý do và được ghi audit. Admin cũng có thể đóng thông báo dead-letter
sau khi đối chiếu và xác nhận không cần gửi lại; thao tác này không gọi webhook,
giữ số lần thử cũ và được ghi audit riêng.

```dotenv
SQL_TRUSTED_CONNECTION=false
SQL_WORKER_USER=clinic_job_user
SQL_WORKER_PASSWORD=replace-with-a-secret
OUTBOX_PUBLISH_MODE=webhook
OUTBOX_WEBHOOK_URL=https://events.example.com/outbox
OUTBOX_WEBHOOK_BEARER_TOKEN=replace-with-a-long-random-secret
NOTIFICATION_DELIVERY_MODE=webhook
NOTIFICATION_WEBHOOK_URL=https://notification.example.com/deliver
NOTIFICATION_WEBHOOK_BEARER_TOKEN=replace-with-a-long-random-secret
```

Trong **Phát số**, nhân viên chọn nhóm **Đến trực tiếp** hoặc **Đã có lịch hẹn**,
rồi bấm **Phát số và in phiếu**. Khách trực tiếp nhận phiếu trước khi khai hồ sơ.
Với khách có lịch, nhân viên chọn lịch `CONFIRMED` và đối chiếu giấy tờ theo lịch.
Số trực tiếp dùng dãy `D0001…`, số theo lịch dùng dãy `H0001…`. Cả hai màn hình
dùng chung dữ liệu hàng chờ của chi nhánh, theo thứ tự riêng trong mỗi nhóm.
Trong **Tiếp nhận**, nhân viên chọn nhóm và bấm **Gọi số tiếp theo**. Lượt
vắng mặt có thể được gọi lại hoặc đưa xuống cuối hàng của chính quầy đó. Mã lịch
online chỉ giữ khung giờ, không phải số gọi. Màn hình gọi số đầu tiên mời khách đến
quầy làm hồ sơ. Lễ tân đối chiếu thông tin người bệnh, tìm/tạo hồ sơ và chọn dịch vụ
cho khách trực tiếp. Hệ thống
xếp phòng theo ánh xạ dịch vụ, bác sĩ đang phụ trách và số lượt đang chờ, không
phụ thuộc slot lịch hẹn. Quầy có ô và nút tìm dịch vụ theo tên/mã/nhóm, hỗ trợ
gõ không dấu; chọn dịch vụ tự hiện phòng, bác sĩ và giá. Sau đó thu phí dịch vụ
và in phiếu khám. Số trên phiếu khám giữ nguyên số đã phát;
màn hình tiếp tục gọi chính số đó vào phòng khi đến lượt bác sĩ. Giao dịch đăng ký
tạo Encounter + dịch vụ ban đầu + QueueTicket + khoản thu trong một transaction,
có idempotency key. Phí đã thu được đối trừ tự động khi phát hành hóa đơn cuối lượt.
Quầy đăng ký và thu tiền chỉ định giữ thông tin retry qua lần tải lại trang trong
cùng tab. Nếu mất phản hồi, giữ nguyên thông tin để thử lại hoặc dùng **Tải lại để
đối chiếu** trước khi nhập lại giao dịch. Khi đăng ký đã thành công nhưng tải/in
phiếu thất bại, hệ thống vẫn báo đã thu tiền và hướng dẫn in lại tại hàng chờ khám.
Database đã có dữ liệu cần áp dụng
[migration sửa retry khoản thu](be/database/migrations/20261127_service_prepayment_retry.sql)
sau migration thu trước ngày 06/11; baseline candidate đã chứa bản sửa.

Hủy lượt đã thu phí cần hoàn khoản thu trước. Khách online đến ngoài cửa sổ check-in
được hướng dẫn xử lý ngoại lệ tại quầy, không phát số không thể đăng ký.

Walk-in chỉ được nhận khi còn slot đúng
nhân sự, loại phòng, dịch vụ và bắt đầu trong ngưỡng chờ của chi nhánh (mặc định 45
phút, chỉnh tại **Danh mục → Chi nhánh**); lượt này giữ slot nhưng không tạo
appointment giả. Online, điện thoại và tại quầy cùng dùng số slot còn lại.
Dịch vụ dài hơn slot không hiển thị để đặt. Tại quầy, nhân viên chọn dịch vụ,
xem phòng và giờ được xếp; khi xác nhận, SQL kiểm tra lại sức chứa và loại phòng.
Đặt online chọn chi nhánh, dịch vụ, ngày và giờ; chọn bác sĩ là bộ lọc tùy chọn
chỉ với dịch vụ khám. Với X-quang, xét nghiệm và thủ thuật, lịch hiển thị phòng
chuyên môn phù hợp. Lịch online vẫn gắn nhân sự phụ trách ở phía hệ thống.
Cửa sổ check-in lấy từ cấu hình chi
nhánh; số đến quầy tăng đơn điệu theo ngày trong từng dãy. Khi bệnh nhân đã check-in,
quầy có thể gọi số vào phòng ngay theo mức ưu tiên, loại lịch và thứ tự hàng đợi. Call-next
khóa ticket để hai quầy không gọi cùng một bệnh nhân. Ngay trên bảng hàng đợi,
nhân viên có thể bỏ qua số đã gọi và gọi lại số đã bỏ qua; mỗi bước cần lý do
và được ghi audit. Nhân viên cũng có thể hủy lượt đang chờ/đang khám với lý do
bắt buộc, kể cả khi số đã bỏ qua; hệ thống đóng
đồng bộ ticket, dịch vụ và chứng từ nháp nhưng chặn hủy khi còn thuốc đã cấp chưa
đảo hoặc đã phát sinh thanh toán.
Phòng có `capacity` lớn hơn 1 có thể xếp nhiều bác sĩ cùng giờ và phục vụ đồng
thời tối đa bằng sức chứa đã cấu hình.

Bác sĩ được phân công mở **Khám bệnh** sau khi số đã được gọi để bắt đầu lượt.
Người có `ENCOUNTERS_QUEUE_BYPASS` thấy hành động ngoại lệ cho ticket còn
`WAITING`; lý do tối thiểu 10 ký tự là bắt buộc và SQL chỉ cho phép lượt đã đến
giờ, đứng đầu theo thứ tự hàng đợi, đồng thời ghi audit và outbox metadata-only. Sau đó
bác sĩ ghi sinh hiệu, bệnh sử, khám thực thể, chẩn đoán và chỉ định. Kết quả FINAL cần
có nội dung và khớp schema đã chụp khi chỉ định; hệ thống yêu cầu một chẩn đoán chính và không
còn dịch vụ bắt buộc đang mở. Sau khi ký, hồ sơ được khóa; nội dung bổ sung được
ghi bằng phụ lục nối hash. Bác sĩ phụ trách dùng **Công bố cho bệnh nhân** sau
khi ký; thao tác idempotent tạo trạng thái append-only, audit và outbox mà không
sửa cây hồ sơ đã khóa.

Bệnh nhân/người giám hộ mở tab **Kết quả** trên Mobile để chọn một hồ sơ đã được
xác minh và xem lịch sử khám, chẩn đoán, sinh hiệu, dặn dò, kết quả FINAL cùng
dấu vết SHA-256. Chỉ hồ sơ đã được bác sĩ công bố mới xuất hiện; kết quả nội bộ
chưa công bố không được trả về API và quyền đọc mất hiệu lực ngay khi liên kết
hồ sơ bị thu hồi. Khi mở chi tiết, backend recompute manifest canonical theo
version và trả `isVerified`; Web/Mobile cảnh báo nếu nội dung hiện tại không khớp
dấu đã lưu. Manifest V3 ký snapshot kê đơn nhưng loại trạng thái và lượng đã cấp
có thể đổi, nên cấp/đảo thuốc hợp lệ không làm sai dấu. SHA-256 này vẫn là bằng
chứng toàn vẹn nội bộ, không được mô tả như chữ ký số đã xác minh chứng thư.

Bác sĩ chọn **Kê đơn thuốc** trong lượt đang khám để tạo đơn DRAFT, thêm thuốc,
liều và hướng dẫn rồi phát hành. Màn **Nhà thuốc** cho nhân viên có quyền tạo lô,
nhập kho, mở phiên cấp, chọn lô FEFO, đảo cấp vào cách ly hoặc hoàn về kho bán sau
khi xác nhận kiểm tra hàng trả, và đối soát ledger.
Nhập và cấp thuốc dùng `Idempotency-Key`. Thuốc ánh xạ tới catalog dị nguyên chuẩn
hóa; hệ thống kiểm tra chính xác khi kê và kiểm tra lại khi cấp. Bác sĩ/dược sĩ cần
quyền override riêng cùng lý do được lưu và audit. Sau phát hành không sửa nội dung đơn. Đơn quá ngày
hiệu lực theo chi nhánh được worker chuyển `EXPIRED`; nếu dược sĩ mở trước lượt
quét, command vẫn lưu trạng thái, audit và outbox rồi mới từ chối cấp. Cấp phát
khóa theo quầy + thuốc và khóa dòng đơn/tồn; harness hai phiên SQL thật xác minh
chỉ một phiên DRAFT được mở, retry đồng thời trả cùng resource, lô FEFO thắng race,
không cấp vượt đơn, không âm tồn và balance luôn khớp ledger.

Nhân viên có quyền mở **Thu ngân** để tạo hóa đơn DRAFT từ lượt khám, đồng bộ
dịch vụ hoàn tất và thuốc đã cấp, thêm khoản thu thủ công, ghi phần bảo hiểm rồi
phát hành. Bước phát hành khóa lượt khám và tự đồng bộ charge trong cùng
transaction để không bỏ sót. Có thể thu nhiều lần, hoàn theo đúng phân bổ gốc,
VOID sau khi số thu ròng về 0 và tạo hóa đơn thay thế. Phát hành, thu và hoàn đều
dùng `Idempotency-Key`; khóa ứng dụng trên hóa đơn chặn hai quầy thu vượt dư nợ.

Admin/Manager và nhân viên được cấp `REPORTS_VIEW` mở **Báo cáo** để xem số lịch,
lượt đến, no-show, thời gian chờ, thu tiền ròng, dịch vụ/thuốc sử dụng, tồn thấp
và lô hết hạn trong 90 ngày. Khoảng ngày được tính theo múi giờ nghiệp vụ của
chi nhánh và giới hạn tối đa 366 ngày. Cashier chỉ có nhóm doanh thu, Pharmacist
chỉ có nhóm sử dụng/tồn kho; Manager/Admin xem đủ ba nhóm trong đúng branch scope.
Clinic Service dùng pool báo cáo riêng; production phải cấu hình
`SQL_REPORT_USER`/`SQL_REPORT_PASSWORD` cho login chỉ thuộc role
`clinic_report_reader`, không dùng tài khoản mutation. Role này chỉ được gọi bốn
read procedure công khai và bị từ chối `SELECT` trực tiếp trên schema `dbo`, nên
mọi truy vấn đều đi qua kiểm tra actor, capability và phạm vi chi nhánh.

Nếu SQL Server local chưa bật TCP/IP và bạn dùng Windows Authentication, đặt
`SQL_SERVER=np:\\.\pipe\sql\query` trong `.env`. Xem thêm [be/README.md](./be/README.md).

## Kiểm tra trước khi commit

```powershell
npm run typecheck
npm run lint
npm run openapi:check
npm run build
npm test
npm run doctor:mobile
```

Kiểm thử hồi quy SQL Server:

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\be\database\tests\auth-session.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\be\database\tests\staff-rbac.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\be\database\tests\staff-safety.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\be\database\tests\password-lifecycle.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\be\database\tests\patient-registration.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\be\database\tests\patient-link.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\be\database\tests\catalog-directory.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\be\database\tests\patient-registry.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\be\database\tests\patient-merge.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\be\database\tests\scheduling-appointments.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\be\database\tests\reception-queue.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\be\database\tests\clinical-core.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\be\database\tests\pharmacy-core.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\be\database\tests\pharmacy-fefo.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\be\database\tests\pharmacy-allergy.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\be\database\tests\billing-core.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\be\database\tests\reports-core.test.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -i .\be\database\tests\notifications-outbox.test.sql
.\be\database\tests\reception-queue.concurrent.ps1
.\be\database\tests\billing-issuance.concurrent.ps1
.\be\database\tests\billing-payment.concurrent.ps1
.\be\database\tests\pharmacy-dispense.concurrent.ps1
```

Chi tiết nghiệp vụ và thứ tự phát triển nằm trong [PROJECT_PLAN.md](./PROJECT_PLAN.md).
