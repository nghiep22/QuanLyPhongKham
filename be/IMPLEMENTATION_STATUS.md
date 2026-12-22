# Trạng thái triển khai backend

> Cập nhật: 2026-09-16

## DONE — Slice 01: Platform Foundation

- Ocelot Gateway route Auth/Clinic, live health và aggregated readiness.
- Auth Service, Clinic Service, Scheduler Worker và launcher tại root.
- Pino JSON logging; request ID và success/error envelope thống nhất.
- SQL pool/command runner, OpenAPI codegen, generated client và CI Windows.

## DONE — Slice 02: Admin Login & Session Security

Phạm vi đã hoàn thành:

- Bootstrap admin đầu tiên qua biến môi trường; mật khẩu được băm Argon2id và
  không có tài khoản/mật khẩu mặc định trong source.
- Đăng nhập bằng username, email hoặc số điện thoại; phản hồi sai thông tin không
  tiết lộ tài khoản có tồn tại hay không.
- Access token RS256 ngắn hạn có issuer, audience, public ID, session ID, token
  version, role và permission; public key công bố bằng JWKS có kid.
- Refresh token ngẫu nhiên chỉ lưu SHA-256 hash; rotation mỗi lần dùng. Dùng lại
  token cũ sẽ thu hồi mọi session và tăng token version.
- Web dùng cookie HttpOnly/SameSite; access token chỉ giữ trong memory. Mobile
  nhận refresh token trong body để lưu SecureStore.
- Logout phiên hiện tại và logout mọi thiết bị; access token cũ bị vô hiệu hóa.
- Khóa tạm thời sau ngưỡng đăng nhập sai cấu hình; thao tác Admin mở khóa được
  hoàn thiện trong Slice 03.
- CORS dùng allow-list tại Gateway và Auth Service; browser origin lạ bị từ chối.
- Admin Web có form validation/loading/error, khôi phục phiên, protected route,
  silent refresh và logout.
- SQL Server có public ID, token version, session metadata, năm auth command
  procedure và role auth_core_executor theo least privilege.
- OpenAPI 3.1 mô tả đầy đủ login/refresh/logout/logout-all/JWKS; types và SDK đã
  được sinh lại.

## DONE — Slice 03: Workforce & Branch-scoped RBAC

Phạm vi đã hoàn thành:

- Admin/Manager xem, tìm kiếm, tạo và sửa tài khoản nhân viên trong đúng phạm vi
  chi nhánh; mật khẩu tạm được băm Argon2id trước khi vào SQL Server.
- Tạo nhân viên là một transaction nguyên tử gồm `users`, `employees`, hồ sơ
  `doctors`, chi nhánh/chuyên khoa chính và role mặc định.
- Quản lý đủ hồ sơ bác sĩ: chứng chỉ, ngày cấp/hết hạn, học hàm, tiểu sử, thời
  lượng slot và trạng thái nhận lịch online.
- Khóa/kích hoạt/mở khóa tài khoản, đình chỉ/nghỉ việc và mọi thay đổi role đều
  tăng token version, thu hồi session còn hiệu lực và ghi audit.
- Gán/thu hồi role bằng public UUID, theo scope toàn cục/chi nhánh và thời hạn;
  Manager mặc định không có `ROLES_MANAGE`.
- Chặn tự vô hiệu hóa/tự thu hồi quyền, actor không phải Admin sửa Admin, khôi
  phục hồ sơ đã nghỉ việc và làm mất Admin toàn cục cuối cùng. Khóa ứng dụng SQL
  tuần tự hóa các thay đổi Admin nhạy cảm.
- Optimistic concurrency dùng strong `ETag`/`If-Match` chứa `rowversion` Base64;
  bản ghi cũ trả HTTP 409, thiếu precondition trả HTTP 428.
- Admin Web có route Nhân sự, danh sách/bộ lọc, form nhân viên/bác sĩ, cập nhật,
  quản lý trạng thái và role, cùng loading/empty/error/403/409 state.
- Gateway định tuyến `/api/v1/admin/*` đến Auth Service; OpenAPI và generated
  client/types đã đồng bộ chín operation quản trị nhân sự/RBAC.

## DONE — Slice 04: Password Lifecycle & Recovery

Phạm vi đã hoàn thành:

- Người dùng đã đăng nhập đổi mật khẩu bằng mật khẩu hiện tại; không cho dùng
  lại mật khẩu đang có và xử lý xung đột khi phiên khác vừa đổi mật khẩu.
- Quên mật khẩu luôn trả cùng HTTP 202 cho tài khoản tồn tại/không tồn tại;
  phản hồi có thời gian tối thiểu để giảm account enumeration qua timing.
- Reset token ngẫu nhiên 256-bit chỉ lưu SHA-256 hash, dùng đúng một lần, TTL 15
  phút, thay thế token cũ và giới hạn mặc định ba yêu cầu hợp lệ mỗi giờ.
- Đổi hoặc reset mật khẩu đều tăng token version, xóa trạng thái khóa, thu hồi
  toàn bộ session và challenge còn lại, đồng thời ghi audit trong transaction.
- Delivery tách qua adapter: console chỉ cho local development; production bắt
  buộc webhook HTTPS có bearer secret và reset URL HTTPS. Delivery lỗi sẽ hủy
  challenge mà vẫn giữ phản hồi chung cho người gọi.
- Admin Web có màn Quên mật khẩu, Đặt lại mật khẩu và Đổi mật khẩu. Token đi
  trong URL fragment, bị xóa khỏi lịch sử ngay khi nhận; Auth response dùng
  `Cache-Control: no-store`.
- OpenAPI/generated client đã đồng bộ ba operation password lifecycle.

## DONE — Slice 05: Patient Self-registration & OTP

Phạm vi đã hoàn thành:

- Guest đăng ký bằng email hoặc SMS với họ tên, ngày sinh, giới tính và mật khẩu
  mạnh; phản hồi 202 không tiết lộ contact đã có tài khoản hay chưa.
- `Idempotency-Key` UUID và request HMAC ngăn retry tạo challenge/user/patient
  trùng; dùng lại key với payload khác trả conflict rõ ràng.
- OTP ngẫu nhiên sáu số chỉ lưu HMAC-SHA256 có secret ngoài database, TTL mặc
  định 10 phút, tối đa năm lần thử và ba yêu cầu mỗi contact trong một giờ.
- OTP đúng tạo nguyên tử user ACTIVE có role PATIENT, patient có public UUID và
  liên kết SELF ACTIVE/verified/booking allowed; không tự claim hồ sơ cũ chỉ vì
  trùng contact. OTP sai, hết hạn, delivery lỗi và replay đều không tạo dữ liệu.
- OTP hash được cryptoshred khi challenge kết thúc; audit không chứa contact,
  password hoặc OTP. Production bắt buộc HMAC secret riêng và webhook HTTPS có
  bearer secret; console delivery chỉ dành cho development.
- Mobile có đăng ký hai bước, gửi lại OTP có cooldown, đăng nhập email/phone,
  logout, refresh phiên và lưu access/refresh token bằng Expo SecureStore.
- OpenAPI/generated client đã đồng bộ hai operation patient registration.

## DONE — Slice 06: Patient Portal Linking

Phạm vi đã hoàn thành:

- Bệnh nhân xem toàn bộ hồ sơ đã được ủy quyền và các tài khoản người thân đang
  được chia sẻ từ hồ sơ `SELF`; chỉ link `ACTIVE` mới xuất hiện để dùng đặt lịch.
- Bệnh nhân gửi yêu cầu claim hồ sơ có sẵn bằng mã bệnh nhân, ngày sinh, quan hệ
  và chi nhánh đối chiếu; liên kết người thân bắt buộc có ghi chú giấy tờ.
- `Idempotency-Key` + request HMAC chống retry trùng/thay payload; giới hạn mặc
  định 5 yêu cầu/tài khoản/24 giờ và thời hạn chờ 7 ngày.
- Yêu cầu không khớp vẫn trả 202 và lưu decoy không có `patient_id`; decoy không
  bao giờ xuất hiện trong hàng đợi nhân viên, tránh dò tồn tại hồ sơ.
- Permission `PATIENT_PORTAL_LINK_MANAGE` tách riêng cho Manager/Receptionist.
  Nhân viên chỉ thấy và xử lý yêu cầu tại chi nhánh có scope hiệu lực.
- Duyệt/từ chối dùng `rowversion` để chống hai nhân viên xử lý đồng thời. Duyệt
  kích hoạt hoặc phục hồi link nguyên tử; mọi quyết định và thu hồi đều có audit.
- Bệnh nhân có thể hủy request đang chờ, tự thu hồi link người thân của mình hoặc
  thu hồi người được chia sẻ từ hồ sơ `SELF`; không thể tự xóa link `SELF` chính.
- `sp_create_patient` không còn được ghi `user_patient_access`; portal command
  cũ và mới chỉ cấp cho `auth_core_executor`, Clinic bị thu hồi quyền thực thi.
- Mobile có màn quản lý hồ sơ/yêu cầu/thu hồi; Admin Web có hàng đợi lọc theo
  chi nhánh/trạng thái và form duyệt/từ chối; OpenAPI đồng bộ 9 operation.

## DONE — Slice 07: Organization Catalog & Public Directory

Phạm vi đã hoàn thành:

- Public directory cho chi nhánh, chuyên khoa, dịch vụ có giá/khả dụng đang hiệu
  lực và bác sĩ đang hoạt động, nhận lịch online; không lộ dữ liệu workforce riêng.
- Thêm public UUID cho phòng, nhóm dịch vụ và dịch vụ; API không dùng bigint nội bộ.
- Admin/Manager quản lý phòng theo đúng scope chi nhánh với `ETag`/`If-Match`;
  stale update trả conflict và mọi mutation được audit trong transaction.
- Định nghĩa dịch vụ là danh mục cấp tổ chức, chỉ assignment toàn cục được tạo/sửa;
  Branch Manager chỉ thiết lập giá và khả dụng tại chi nhánh của mình.
- Lịch sử giá VND có ngày hiệu lực, không cho hồi tố/chồng khoảng; khi lên lịch giá
  mới, khoảng trước được đóng tự động mà không sửa snapshot giao dịch cũ.
- Clinic Service xác minh JWT RS256 cục bộ bằng public key Auth và đối chiếu trạng
  thái/token version qua `v_clinic_principal_v1`, không gọi Auth cho từng request.
- Gateway ưu tiên route Admin Catalog sang Clinic Service; OpenAPI/generated client
  đồng bộ 12 operation; Admin Web có màn Danh mục responsive với trạng thái lỗi,
  rỗng, loading, forbidden, conflict và retry qua query invalidation.

## DONE — Slice 08: Patient Registry & Scoped Clinical Summary

Phạm vi đã hoàn thành:

- Admin/Manager/Lễ tân có `PATIENTS_MANAGE` tra cứu tối đa 50 hồ sơ theo chi nhánh,
  mã, tên, điện thoại chuẩn hóa, ngày sinh hoặc định danh. Từ khóa nhạy cảm đi
  trong POST body, không đi trong URL; danh sách chỉ hiện bốn số cuối định danh.
- Tạo hồ sơ hành chính có mã và public GUID, chi nhánh đăng ký; kiểm tra khả năng
  trùng theo tên/ngày sinh, điện thoại hoặc định danh. Tạo trùng trong cùng chi
  nhánh cần xác nhận và lý do tối thiểu 10 ký tự, được audit. Định danh trùng
  toàn hệ thống bị unique constraint từ chối mà không tiết lộ hồ sơ chi nhánh khác.
- Sửa hồ sơ dùng strong `ETag`/`If-Match` từ SQL rowversion; stale update trả 409.
  Các read/write procedure kiểm tra actor và quyền theo chi nhánh trong SQL.
- Bác sĩ chỉ đọc dị ứng/bệnh nền khi được phân công lượt khám đang mở; điều dưỡng
  chỉ đọc khi trực tiếp tạo lượt khám đó. Lễ tân, bác sĩ không liên quan và
  patient/guardian bị chặn. Mỗi lần đọc được audit; chưa xuất kết quả khám nội bộ.
- Hồ sơ cũ chỉ được backfill chi nhánh khi có bằng chứng từ lịch hẹn, lượt khám,
  portal link đã xác minh hoặc nhân viên tạo; bản ghi không xác định phạm vi
  không xuất hiện ở API chi nhánh.
- Gateway chuyển `/api/v1/admin/patients/*` sang Clinic; OpenAPI/generated client
  đồng bộ 7 operation; Admin Web có màn Bệnh nhân với tìm kiếm, cảnh báo trùng,
  mở hồ sơ và chỉnh sửa. SQL Server GUID từ `NEWSEQUENTIALID()` được nhận đúng
  theo định dạng hex; log Auth/Clinic che Authorization, Cookie và Set-Cookie.

## DONE — Slice 09: Scheduling & Appointments Core

Phạm vi đã hoàn thành:

- Bổ sung luồng chốt ca: Manager đề xuất, bác sĩ xác nhận hoặc từ chối có lý do,
  Manager công bố. Chỉ ca đã công bố mới sinh slot; ca cũ được giữ trạng thái
  công bố khi nâng cấp. Bác sĩ báo bận theo ngày/giờ địa phương của chi nhánh;
  Manager duyệt/từ chối và phải xử lý lịch hẹn xung đột trước khi duyệt. Duyệt
  nghỉ chặn slot trống; các quyết định có audit và giao diện cho hai vai trò.

- Ca làm việc có public UUID, khoảng nghỉ, hiệu lực và thời lượng slot; command
  kiểm tra bác sĩ đang hoạt động, phân công chi nhánh, phòng đúng chi nhánh và
  chặn ca chồng bác sĩ/phòng trước khi ghi nguyên tử.
- Slot được sinh idempotent theo múi giờ chi nhánh và chặn cả xung đột bác sĩ lẫn
  phòng. Availability công khai chỉ trả slot còn trong booking window, bác sĩ
  nhận lịch online, dịch vụ được phân công và giá/khả dụng chi nhánh còn hiệu lực.
- Bệnh nhân đặt, xem, đổi và hủy lịch cho hồ sơ có quyền `bookingAllowed`;
  booking online giữ slot ở `PENDING`, còn PHONE/COUNTER của nhân viên được xác
  nhận ngay. Booking và reschedule dùng `Idempotency-Key` chống retry trùng.
- Nhân viên xem lịch theo chi nhánh/ngày/trạng thái, đặt tại quầy, xác nhận, đổi,
  hủy và ghi no-show. SQL kiểm tra permission cùng branch scope, trạng thái hợp
  lệ và thời hạn booking/reschedule/cancel trước khi thay đổi dữ liệu.
- Mọi transition ghi `appointment_status_history`; booking/reschedule/cancel,
  no-show và hold expiry ghi audit/outbox bằng public ID trong cùng transaction.
- Scheduler Worker dùng system procedure được cấp riêng để hết hạn hold mỗi phút
  và sinh trước slot khi khởi động/mỗi sáu giờ; không giả danh Admin và không DML
  trực tiếp bảng domain. Readiness phụ thuộc SQL, liveness vẫn độc lập.
- Gateway, OpenAPI/generated client, Mobile và Admin Web đã đồng bộ. Mobile có
  tìm slot/đặt/xem/đổi/hủy; Admin có quản lý ca, sinh slot và vận hành lịch tại quầy.

## DONE — Slice 10: Reception & Queue

Phạm vi đã hoàn thành:

- Check-in chỉ nhận lịch `CONFIRMED` trong cửa sổ cấu hình của chi nhánh; một
  transaction tạo Encounter nguồn appointment, snapshot dịch vụ theo giá chi
  nhánh hiệu lực, cấp QueueTicket và chuyển appointment sang `CHECKED_IN`.
- Walk-in tìm bệnh nhân trong scope chi nhánh rồi tạo trực tiếp Encounter + dịch
  vụ đầu + QueueTicket, không tạo appointment giả. Check-in và walk-in đều dùng
  `Idempotency-Key`, retry trả đúng public resource cũ.
- Walk-in giữ một slot thực còn trống của đúng bác sĩ/phòng, đủ thời lượng dịch
  vụ và bắt đầu trong ngưỡng chờ của chi nhánh (mặc định 45 phút). Đặt online,
  điện thoại, tại quầy và walk-in không thể chiếm trùng; hủy lượt giải phóng slot.
  Danh mục chi nhánh cho chỉnh ngưỡng 15–180 phút. Public/admin availability và
  book/reschedule loại slot ngắn hơn dịch vụ.
- Điều kiện hành nghề được kiểm tra tại ngày nghiệp vụ: bác sĩ/nhân viên còn hoạt
  động, giấy phép còn hiệu lực, còn phân công chi nhánh và còn thực hiện dịch vụ;
  phòng, chi nhánh và bảng giá cũng phải đang hợp lệ.
- `encounters`, `queue_sessions`, `queue_tickets` có public UUID; API role chỉ
  được gọi wrapper public, không còn quyền ba command bigint nội bộ. Audit/outbox
  dùng public ID và nằm trong transaction nghiệp vụ.
- Bộ cấp số khóa theo chi nhánh/ngày/loại và tăng đơn điệu. Call-next dùng khóa
  dòng `UPDLOCK/READPAST/ROWLOCK`, chỉ gọi trước giờ dự kiến tối đa 10 phút,
  ưu tiên theo mức đã cấp, lịch đã đặt rồi giờ slot; hai request đồng
  thời nhận hai ticket khác nhau. Lượt khám chỉ bắt đầu khi ticket đã `CALLED`,
  sau đó ticket/encounter/appointment chuyển `SERVING/IN_PROGRESS` nguyên tử.
- Admin Web có màn Tiếp nhận responsive: chọn chi nhánh, xem queue tự làm mới,
  check-in lịch trong ngày, lọc bác sĩ/phòng còn slot walk-in, xem giờ dự kiến và gọi bệnh
  nhân kế tiếp. Báo cáo vận hành có thời gian chờ P90 và số walk-in để theo dõi.
- OpenAPI 3.1 v0.6 và generated types/fetch client đồng bộ sáu operation mới.

## DONE — Slice 11: Clinical Core

- Chỉ bác sĩ phụ trách đọc danh sách/hồ sơ khám theo chi nhánh; số đã `CALLED`
  mới được bắt đầu và điều kiện hành nghề được kiểm tra lại tại thời điểm bắt đầu.
- Ghi nhiều lần sinh hiệu với BMI, bệnh sử/khám thực thể/nhận định/kế hoạch,
  chẩn đoán sơ bộ/phân biệt/cuối cùng và duy nhất một chẩn đoán chính.
- Chỉ định dịch vụ dùng giá chi nhánh còn hiệu lực; bác sĩ phụ trách hoặc kỹ thuật
  viên chi nhánh đúng loại dịch vụ được chốt kết quả FINAL phiên bản 1, không rỗng.
- Hoàn tất khi có chẩn đoán chính và không còn dịch vụ/đơn thuốc mở; ký tạo hash
  SHA-256 của payload lâm sàng chuẩn hóa. Trigger chặn sửa lõi sau hoàn tất/ký;
  phụ lục sau ký là append-only, nối hash chữ ký trước.
- Mười hai SQL procedure lâm sàng dùng public UUID ở biên API. Quyền thực thi
  command bigint nội bộ được thu hồi khỏi Clinic API role, kể cả hủy lượt chưa có
  endpoint. OpenAPI v0.7/generated client và màn Khám bệnh trên Admin Web đã nối.

## DONE — Slice 12: Prescription & Pharmacy Core

- Bác sĩ phụ trách tạo đơn DRAFT trong lượt IN_PROGRESS, thêm thuốc/liều/tần suất/
  hướng dẫn, phát hành và hủy theo state machine. Nội dung kê sau phát hành được
  trigger bảo vệ; bệnh nhân có dị ứng hoạt chất cần quyền override riêng và lý do
  tối thiểu 10 ký tự, ghi audit bằng public ID.
- Admin tạo định nghĩa thuốc cấp tổ chức; nhân viên có `INVENTORY_MANAGE` tạo lô,
  vị trí kho/quầy/khu cách ly và nhập kho. Nhập tạo balance + ledger trong cùng
  transaction. Retry cùng `Idempotency-Key` trả movement cũ.
- Dược sĩ mở phiên tại quầy đúng chi nhánh, cấp từng phần theo lô FEFO còn hạn và
  không vượt lượng kê/tồn. Khóa ứng dụng theo vị trí và thuốc tuần tự hóa nhập/cấp;
  retry cùng key trả dòng cấp cũ. Hoàn tất/hủy phiên và đảo dòng có lý do; lô hết
  hạn/thu hồi không thể trả về kho bán.
- Đối soát so sánh balance với tổng ledger; các bảng thuốc/đơn/cấp phát/movement
  dùng public UUID ở biên API. Clinic API role không còn quyền gọi trực tiếp
  command bigint nội bộ. OpenAPI v0.8/generated client và màn Nhà thuốc được nối
  từ màn Khám bệnh của bác sĩ.

## DONE — Slice 13: Billing & Payments Core

- Thu ngân xem lượt khám và hóa đơn theo branch scope; tạo DRAFT idempotent theo
  active encounter, đồng bộ dịch vụ hoàn tất/thuốc đã cấp và thêm khoản thủ công,
  bảo hiểm trước khi phát hành.
- Phát hành khóa encounter + invoice, yêu cầu lượt `COMPLETED/SIGNED`, mọi dịch vụ
  terminal, không còn đơn hoặc phiên cấp nháp; charge được đồng bộ lại trong cùng
  transaction nên không có khoảng hở bỏ sót dịch vụ/thuốc.
- Thu nhiều lần khóa ứng dụng theo hóa đơn và không vượt dư nợ. Hoàn tiền gắn đúng
  payment allocation, không vượt số còn hoàn; payment/allocation/refund append-only.
  Issue/payment/refund dùng `Idempotency-Key` và retry trả resource cũ.
- VOID chỉ khi số thu ròng bằng 0; hóa đơn thay thế tham chiếu hóa đơn VOID. Audit
  và outbox cho issue/payment/refund/VOID dùng public UUID; Clinic API role chỉ có
  quyền các wrapper public, không còn gọi command bigint nội bộ.
- Admin Web có màn Thu ngân; OpenAPI 3.1 v0.9, generated types và fetch client đã
  đồng bộ. SQL regression bao phủ toàn hành trình và harness hai phiên thật chứng
  minh đúng một quầy thu toàn bộ thành công.

## DONE — Slice 14: Operational Reports Core

- Manager/Admin xem báo cáo lịch hẹn, lượt đến, hoàn tất, no-show, hủy và thời
  gian chờ trung bình trong đúng chi nhánh được cấp.
- Cashier xem số đã phát hành, thu, hoàn và thu ròng theo ngày/phương thức;
  Pharmacist xem dịch vụ/thuốc sử dụng, tồn dưới mức đặt hàng và lô hết hạn trong
  90 ngày. Manager/Admin có đủ ba capability.
- Mọi khoảng ngày được diễn giải theo timezone nghiệp vụ của chi nhánh rồi đổi
  sang UTC; đầu vào ngược hoặc dài hơn 366 ngày bị từ chối ở API và SQL.
- Clinic Service dùng pool báo cáo riêng. Với SQL login, thiếu
  `SQL_REPORT_USER`/`SQL_REPORT_PASSWORD` sẽ fail closed; bốn procedure chỉ được
  cấp cho `clinic_report_reader`, không cấp cho role mutation Clinic API.
- OpenAPI 3.1 v0.10/generated client và màn Báo cáo responsive trên Admin Web đã
  đồng bộ. SQL regression kiểm tra capability Manager/Cashier/Pharmacist,
  negative authorization và giới hạn khoảng ngày.

## DONE — Slice 15: Outbox Publisher & Appointment Reminders

- Outbox có event UUID ổn định, schema version, producer, correlation/causation,
  dedupe key, lịch retry, lease owner/expiry và dead-letter timestamp. Publisher
  giao at-least-once; consumer webhook dedupe theo event ID.
- Claim dùng `UPDLOCK + READPAST + ROWLOCK` và lease có hạn, nên nhiều worker
  không lấy cùng bản ghi; crash được phục hồi khi lease hết. Mỗi attempt lỗi dùng
  exponential backoff tối đa một giờ rồi chuyển dead-letter.
- Scheduler tạo `APPOINTMENT_REMINDER_DUE` một lần cho mỗi appointment + thời điểm
  + lead time. Materializer tạo notification idempotent theo source event, bỏ event
  stale sau reschedule và hủy reminder còn chờ khi lịch đổi/hủy/hết hạn.
- Vòng đời appointment created/confirmed/rescheduled/cancelled/expired/reminder
  được materialize sang EMAIL ưu tiên, fallback SMS. Outbox không chứa người nhận
  hoặc nội dung notification; log worker chỉ chứa metadata không nhạy cảm.
- Development có console adapter an toàn. Production chỉ khởi động với webhook
  HTTPS + bearer token và `SQL_WORKER_USER`/`SQL_WORKER_PASSWORD` riêng khi dùng
  SQL authentication; login chỉ thuộc `clinic_job_executor`.
- SQL regression kiểm tra ownership chain thật, scheduler/dedupe, loại trừ hai
  worker, materialize, retry/backoff/dead-letter và recovery. Unit test kiểm tra
  thứ tự publish/complete, failure path, chống overlap và không rò dữ liệu log.

## DONE — Slice 16: Safe Encounter Cancellation

- Lễ tân/Điều dưỡng/Manager/Admin có `ENCOUNTERS_CREATE` hủy lượt `WAITING` hoặc
  `IN_PROGRESS` bằng public UUID và lý do tối thiểu 10 ký tự ngay trên bảng hàng đợi.
- Một transaction đóng đồng bộ queue ticket, dịch vụ đang mở, đơn thuốc DRAFT,
  hóa đơn DRAFT, phân công nhân viên và appointment đã check-in; slot được giải phóng.
- Hủy bị chặn nếu còn thuốc đã cấp chưa đảo hoặc lượt khám đã có thanh toán thành
  công; lỗi API phân biệt rõ state conflict, thuốc và thanh toán để hướng dẫn xử lý.
- Retry lượt đã hủy là idempotent. Audit và outbox dùng public UUID; lượt có
  appointment phát thêm `APPOINTMENT_CANCELLED` để dừng reminder đang chờ.
- OpenAPI 3.1 v0.11, generated client/types, Clinic Service và Admin Web đã đồng bộ.
  Regression SQL rollback sạch, API test và smoke Gateway → Auth/Clinic → SQL đạt.

## DONE — Slice 17: Released Patient Clinical History

- Bác sĩ phụ trách có `ENCOUNTERS_SIGN` chỉ được công bố hồ sơ `SIGNED`; retry là
  idempotent. Trạng thái công bố nằm trong bảng 1:1 append-only riêng nên không
  cần nới trigger bất biến của encounter, kết quả FINAL hoặc chữ ký/hash.
- Một lần công bố áp dụng cho snapshot hồ sơ đã ký và mọi kết quả FINAL/AMENDED
  thuộc lượt. Audit và outbox `CLINICAL_RECORD_RELEASED` dùng public UUID; API
  trả rõ `releasedToPatient=true` và thời điểm công bố cho kết quả được phép xem.
- Patient/guardian chỉ liệt kê và mở hồ sơ khi có `user_patient_access` ACTIVE và
  role PATIENT còn hiệu lực. Hồ sơ chưa công bố bị ẩn; liên kết bị thu hồi mất
  quyền ngay, không rò sự tồn tại của hồ sơ qua endpoint chi tiết.
- Admin Web có hành động công bố và trạng thái người/thời điểm công bố. Mobile có
  tab Kết quả để chọn hồ sơ được ủy quyền, xem lịch sử, chẩn đoán, sinh hiệu,
  dặn dò, kết quả và dấu vết SHA-256; UI không mô tả hash attestation là chữ ký
  số đã xác minh chứng thư.
- OpenAPI 3.1 v0.12, generated types/fetch client, Clinic Service và regression
  SQL clinical-core đã đồng bộ từ UI đến database.

## DONE — Slice 18: Verifiable Clinical Signature Manifest V3

- Việc ký và xác minh lại dùng chung `sp_compute_encounter_signature_hash`, tránh
  hai thuật toán canonical bị lệch. Procedure vẫn đọc được V2 cho hồ sơ cũ; chữ
  ký mới dùng `CLINIC_RECORD_V3`.
- Manifest V3 dùng public UUID và biểu diễn JSON có thứ tự để bao phủ nội dung
  encounter, sinh hiệu, chẩn đoán, dịch vụ/kết quả, đơn thuốc, tệp và care team.
  Snapshot kê đơn bất biến được ký đầy đủ; `prescription.status` và
  `dispensed_quantity` thuộc vòng đời cấp phát có thể đổi nên bị loại khỏi hash.
- Doctor và Patient nhận `signature.isVerified` được recompute khi đọc. Admin Web
  và Mobile hiển thị trạng thái khớp/cảnh báo rõ, đồng thời vẫn gọi đây là dấu
  toàn vẹn SHA-256 chứ không phải chữ ký số đã xác minh certificate.
- Regression pharmacy ký trước khi cấp thuốc, sau đó cấp đủ và đảo một phần; cả
  hai lần recompute vẫn bằng hash đã lưu. API types/OpenAPI 3.1 v0.13 và generated
  client đã đồng bộ.

## DONE — Slice 19: Durable Prescription Expiration

- `sp_expire_prescription_if_due` là transition duy nhất cho lệnh mở cấp phát và
  worker: kiểm tra ngày nghiệp vụ chi nhánh, khóa đơn và ghi `EXPIRED`, audit cùng
  outbox `PRESCRIPTION_EXPIRED` bằng public UUID trong một transaction.
- Wrapper mở cấp phát commit transition trước khi trả lỗi đơn quá hạn; không còn
  mẫu `UPDATE` rồi `THROW` trong transaction bị rollback. Race qua mốc nửa đêm
  được bắt lại sau khi command nội bộ từ chối.
- Job `sp_expire_due_prescriptions_system` chạy theo batch có giới hạn, khóa ứng
  dụng cấp SQL và retry idempotent. Chỉ `clinic_job_executor` được gọi; API role
  không có quyền trên procedure hệ thống/nội bộ và worker không DML bảng domain.
- Hoàn tất phiên cấp bị chặn nếu đơn đã `EXPIRED`; reversal tồn kho vẫn được phép
  nhưng không thể đổi đơn trở lại `ISSUED`/`PARTIALLY_DISPENSED`.
- Worker có cadence/batch cấu hình riêng, chạy khi khởi động và theo giờ. Regression
  xác minh trạng thái, audit/correlation, outbox/dedupe và lần chạy lại bằng 0.

## DONE — Slice 20: Normalized Medication Allergy Safety

- `allergens` là catalog chuẩn hóa và `medicine_allergens` ánh xạ nhiều-nhiều;
  thuốc phối hợp khai báo từng dị nguyên riêng. Baseline backfill tên dị ứng thuốc
  và chuỗi hoạt chất cũ nhưng không dùng so khớp `LIKE` dễ báo sai.
- Lúc thêm dòng kê, database đối chiếu mapping chính xác với dị ứng active. Xung
  đột chỉ được tiếp tục khi bác sĩ có `PRESCRIPTIONS_ALLERGY_OVERRIDE`, nhập lý do
  tối thiểu 10 ký tự; người/lý do được lưu trên dòng kê và audit bằng public UUID.
- Lúc cấp, mapping được kiểm tra lại để bắt dị ứng mới ghi sau khi phát hành đơn.
  Dược sĩ cần `PHARMACY_ALLERGY_OVERRIDE` và lý do riêng; xác nhận nằm ngay trên
  dòng cấp append-only cùng audit. Fast replay idempotent trả resource cũ trước
  safety recheck, còn payload hoặc lý do khác vẫn conflict.
- Prescription read model trả mapping theo thuốc và danh sách cảnh báo đã match.
  Admin Web hiển thị dị nguyên chuẩn hóa, cảnh báo theo từng thuốc và hai dấu vết
  override. OpenAPI 3.1 v0.14/generated types/client đã đồng bộ.

## DONE — Slice 21: Queue-safe Encounter Start

- Đường bắt đầu thông thường vẫn yêu cầu ticket `CALLED`; ticket khác trạng thái
  không thể chuyển thẳng sang `SERVING`. Ngoại lệ dùng permission riêng
  `ENCOUNTERS_QUEUE_BYPASS` và lý do đã trim tối thiểu 10 ký tự.
- Khi bypass, SQL khóa ticket và dải xếp hạng trong cùng queue session, rồi chỉ
  chấp nhận ticket `WAITING` đứng đầu theo `priority_level DESC`, thời điểm cấp số
  và số thứ tự FIFO. Ticket, encounter và appointment đổi trạng thái nguyên tử.
- Audit giữ lý do và public UUID của ticket/encounter; outbox
  `QUEUE_TICKET_CALL_BYPASSED` chỉ phát metadata, không phát lý do vận hành. Admin
  Web chỉ hiện hành động ngoại lệ khi principal có capability và API trả conflict
  riêng nếu còn lượt đứng trước. OpenAPI 3.1 v0.15/generated types/client đồng bộ.

## DONE — Slice 22: Concurrent Pharmacy Dispensing Safety

- Harness chạy hai session SQL thật chứng minh unique filtered index và khóa
  prescription chỉ cho đúng một phiên cấp phát `DRAFT`; quầy thua nhận conflict
  nghiệp vụ ổn định thay vì tạo phiên trùng.
- Hai request đồng thời dùng cùng `Idempotency-Key` cùng trả một public UUID và
  chỉ tạo một dòng cấp/movement. Replay sau race cũng trả resource cũ, không trừ
  tồn lần hai.
- Race lô cũ/lô mới dùng khóa ứng dụng `pharmacy-stock:{location}:{medicine}` và
  khóa dòng prescription/item/batch/balance. Lô FEFO luôn thắng; request lô mới
  bị chặn bởi FEFO hoặc giới hạn còn kê tùy thứ tự khóa.
- Hậu kiểm xác minh `dispensed_quantity` không vượt số kê, tồn hai lô không âm,
  chỉ có hai ledger movement tương ứng và reconciliation không có sai lệch. Fixture
  domain được dọn sạch; audit được giữ append-only theo thiết kế.

## DONE — Slice 23: Hoàn thuốc về kho bán an toàn

- Hoàn thuốc về tồn bán bắt buộc dược sĩ xác nhận đã kiểm tra hàng trả; xác nhận
  được lưu cùng reversal append-only. Đường cách ly mặc định không được mang cờ
  xác nhận bán lại.
- Procedure nội bộ khóa lô trong transaction, chỉ chấp nhận `SELLABLE` khi lô còn
  `AVAILABLE` và chưa hết hạn theo business date của chi nhánh; wrapper kiểm tra
  sớm nhưng không thay thế kiểm tra có khóa.
- Admin Web tách hai thao tác “Hoàn về kho bán sau kiểm tra” và “Đảo vào cách ly”.
  OpenAPI 3.1 v0.16/generated types/client đồng bộ.
- Harness SQL thật phủ thiếu xác nhận, lô thu hồi, lô hết hạn, hoàn bán hợp lệ,
  cách ly hợp lệ và hậu kiểm prescription/balance/ledger.

## DONE — Slice 24: Kiểm tra kết quả FINAL theo schema

- Admin quản trị schema object đóng cho từng dịch vụ với tối đa 30 trường scalar,
  required, length/range và enum. API kiểm tra sớm; procedure nội bộ SQL kiểm tra
  độc lập nên không thể ghi schema tùy ý bằng cách bỏ qua Web/API validation.
- Khi bác sĩ chỉ định, schema (kể cả trạng thái không có schema) được snapshot vào
  dòng chỉ định. Thay đổi danh mục sau đó không làm thay đổi hợp đồng của chỉ định
  đang xử lý.
- Màn Khám bệnh dựng trường chuỗi/số/integer/boolean/enum từ snapshot. SQL khóa
  chỉ định rồi kiểm tra required, trường lạ, kiểu và giới hạn trước khi ghi FINAL;
  payload chỉ chứa chuỗi/null/cấu trúc rỗng vẫn bị từ chối.
- OpenAPI 3.1 v0.17/generated types/client đồng bộ. Regression catalog và clinical
  phủ schema sai, result sai kiểu, snapshot, update danh mục và FINAL hợp lệ.

## DONE — Slice 25: Atomic Invoice Completeness Gate

- Phát hành hóa đơn và mọi mutation có thể đổi nguồn thuốc dùng chung khóa
  `encounter-billing:{encounterId}`. Lock được lấy trước khóa invoice,
  dispensation/item và tồn kho, nên hoàn tất/hủy/đảo/cấp thuốc không thể chen giữa
  bước kiểm tra và bước khóa hóa đơn.
- Procedure phát hành khóa encounter và nguồn billable, từ chối dịch vụ, đơn hoặc
  phiên cấp phát chưa terminal, tự đồng bộ dịch vụ hoàn tất và thuốc chưa reversal,
  rồi hậu kiểm từng nguồn đã có đúng dòng trước khi chuyển sang `ISSUED`.
- Trigger database chặn mở/thay đổi dispensation hoặc thêm dispensation item sau
  khi active invoice đã phát hành. Clinic Service ánh xạ các lỗi race mới thành
  `BILLING_CONFLICT`/`PHARMACY_CONFLICT` không lộ chi tiết nội bộ.
- Harness hai session giữ giao dịch hoàn tất cấp thuốc trong lúc phát hành: hóa đơn
  chỉ hoàn tất sau khi source commit và chứa đủ một dòng dịch vụ, một dòng thuốc;
  mở phiên hoặc chèn dòng thuốc đến muộn đều bị chặn.

## DONE — Slice 26: Immutable Payment & Refund Ledger

- `payments` và `payment_refunds` chặn cả `UPDATE` lẫn `DELETE`; hai bảng allocation
  tiếp tục append-only. Sai sót thanh toán chỉ được biểu diễn bằng refund record mới,
  không sửa lịch sử thu/hoàn đã chốt.
- Regression kiểm tra bốn trigger event UPDATE/DELETE, `DENY INSERT/UPDATE/DELETE`
  trên schema `dbo` cho `clinic_api_executor` và không có object-level DML grant trên
  payment/refund.
- Payment race harness tạo thu và hoàn thật, thử sửa/xóa cả hai ledger rồi xác minh
  số tiền/trạng thái vẫn nguyên vẹn. Fixture domain được dọn sạch; audit append-only
  được giữ theo thiết kế.

## DONE — Slice 27: Procedure-only Reporting Boundary

- `clinic_report_reader` bị `DENY SELECT` trên toàn schema `dbo`; mười grant view
  legacy được thu hồi khi triển khai lại. Role chỉ còn `EXECUTE` đúng bốn read
  procedure công khai, nên không thể bỏ qua kiểm tra actor, `REPORTS_VIEW`,
  capability theo vai trò hoặc branch scope.
- Regression tạo database user thật thuộc reporting role: procedure vẫn đọc được
  qua ownership chain nhưng direct `SELECT` view bị SQL Server từ chối với lỗi 229.
  Manager, Cashier và Pharmacist chỉ nhận capability phù hợp tại `MAIN`; cả danh
  sách chi nhánh lẫn ba report đều chặn một chi nhánh fixture ngoài phạm vi.
- Backfill public ID của billing chỉ phát lệnh `UPDATE` khi thực sự còn dữ liệu
  `NULL`, giữ baseline chạy lặp lại an toàn sau khi trigger ledger append-only tồn tại.

### Bằng chứng xác minh local toàn bộ

| Kiểm tra | Kết quả |
|---|---|
| Baseline SQL chạy lại idempotent | Đạt; 73 bảng, 23 view, 166 procedure, 32 trigger |
| SQL auth session/staff RBAC/staff safety/password lifecycle/patient registration/patient link/catalog-directory/patient registry/scheduling-appointments/reception-queue/clinical-core/pharmacy-core/pharmacy-FEFO/pharmacy-allergy/billing-core/reports-core/notifications-outbox regression | 17/17 PASS; rollback sạch. Report regression xác minh procedure-only bằng database principal thật, direct `SELECT` bị chặn và ma trận role/branch đúng. Bốn harness SQL thật xác minh queue không gọi trùng, invoice không bỏ sót charge khi race cấp thuốc, payment không thu vượt và ledger bất biến/least-privilege, pharmacy giữ FEFO/idempotency/giới hạn đơn–tồn khi hai quầy race, đồng thời chặn hoàn bán thiếu kiểm tra hoặc lô không an toàn |
| OpenAPI lint + code generation | Đạt; contract hợp lệ và generated code sinh lặp lại ổn định |
| npm run lint | Đạt, không cảnh báo |
| npm run typecheck | Đạt |
| npm test | 132 test đạt (Admin 5, Auth 34, Mobile 14, Clinic 65, Worker 14), gồm invoice/pharmacy race conflict an toàn, schema kết quả FINAL, queue bypass validation/order conflict, mapping/recheck dị ứng lúc kê/cấp, hoàn tồn bán an toàn, hết hạn đơn theo batch/không overlap, công bố/lịch sử lâm sàng, xác minh manifest V3, hủy lượt an toàn và outbox/delivery worker |
| npm run build | Đạt; .NET 0 warning/0 error |
| npm run doctor:mobile | 21/21; Expo SDK 57 và các package liên quan khớp patch tương thích (`expo` 57.0.23) |
| Gateway → Auth → SQL smoke test | Registration thiếu idempotency key trả 400; challenge lạ trả generic OTP 400; ba route patient-access mới đi đúng Auth và trả 401 + request ID + `Cache-Control: no-store` khi thiếu token |
| Clinic Catalog → SQL smoke test | Public branch/service trả dữ liệu và giá hiệu lực từ SQL thật; Admin Catalog thiếu token trả 401; read repository trả đủ branch/service/doctor và lịch sử giá |
| Gateway → Auth/Clinic → SQL patient smoke test | Demo Admin đăng nhập; lấy chi nhánh, tra cứu, mở hồ sơ thật đạt; đọc lâm sàng không có care relationship trả 403 |
| Gateway → Clinic → SQL scheduling smoke test | Public availability trả 200 từ SQL thật; patient/admin appointments và schedules thiếu token trả 401; route Admin đi đúng Clinic; request ID xuyên suốt; Gateway readiness trả 200 |
| Gateway → Clinic → SQL reception smoke test | `receptionist.demo` đăng nhập qua Gateway; đọc branch/workspace từ SQL thật; queue rỗng trả `data: null` khi call-next; request ID xuyên suốt; logout đạt |
| Gateway → Clinic → SQL encounter cancellation smoke test | `receptionist.demo` gọi endpoint hủy bằng public UUID không tồn tại qua Gateway; Clinic trả đúng 404 `RECEPTION_RESOURCE_NOT_FOUND`, có request ID xuyên suốt và logout đạt. Transaction hủy thật được xác minh bằng SQL regression rollback sạch |
| Gateway → Auth/Clinic → SQL clinical smoke test | `patient.demo` đọc lịch sử hồ sơ liên kết qua Gateway trả 200; hồ sơ ngoài liên kết 403, chi tiết chưa công bố 404, thiếu token 401. `doctor.demo` gọi công bố public UUID không tồn tại trả 404; request ID xuyên suốt. Luồng ghi/hoàn tất/ký/công bố/đọc được xác minh bằng regression SQL rollback sạch |
| Gateway → Auth/Clinic → SQL pharmacy smoke test | `pharmacist.demo` và `doctor.demo` đăng nhập qua Gateway; scoped pharmacy branches, workspace và đối soát đọc SQL thật trả 200, request ID xuyên suốt. Luồng ghi nhập/cấp/đảo được kiểm tra trong SQL regression rollback sạch |
| Gateway → Auth/Clinic → SQL billing smoke test | `cashier.demo` đăng nhập qua Gateway; billing branches/workspace đọc SQL thật trả 200 với request ID xuyên suốt; thiếu token trả 401 và logout đạt. Luồng ghi/phát hành/thu/hoàn/VOID được xác minh bằng SQL regression rollback sạch |
| Gateway → Auth/Clinic → SQL reports smoke test | `manager.demo` nhận đủ ba capability và ba report trả 200; `cashier.demo` chỉ đọc revenue, `pharmacist.demo` chỉ đọc inventory, nhóm trái quyền trả 403; request ID xuyên suốt và logout đạt |
| Scheduler Worker smoke test | Worker khởi động đủ sáu job hold/prescription-expiry/slot/reminder/outbox/notification; sinh slot hệ thống đạt và `/health/live`, `/health/ready` cùng trả 200 với SQL thật |
| npm audit --omit=dev --audit-level=high | Đạt; 0 high/critical. Còn 13 moderate từ dependency bắc cầu Expo/React Navigation, chưa có bản sửa không breaking |

## Cập nhật 2026-09-26 — dữ liệu sức khỏe bệnh nhân

- Đã bổ sung quản lý liên hệ khẩn cấp trên Admin Web, `If-Match`, lưu phiên bản cũ
  ngừng hiệu lực và audit trong một transaction.
- Bác sĩ/điều dưỡng có quan hệ chăm sóc đang mở có thể ghi/ngừng dị ứng và
  ghi/giải quyết bệnh nền; dị ứng thuốc gắn dị nguyên chuẩn hóa để kê/cấp kiểm tra.
- OpenAPI, generated client, API test, clean SQL baseline và regression bệnh nhân/
  dị ứng thuốc đạt trên database thử riêng. Còn kiểm chứng mutation trên UI thật.

## Cập nhật 2026-09-26 — bệnh nhân tự quản lý liên hệ khẩn cấp

- Tài khoản có liên kết `SELF` đã xác minh và role PATIENT còn hiệu lực được xem,
  thay tối đa 5 liên hệ trên User Web và Mobile. Liên kết người giám hộ không có
  quyền sửa liên hệ của chủ hồ sơ.
- SQL kiểm tra liên kết ở thời điểm ghi trong transaction, giữ lịch sử liên hệ cũ,
  audit actor và dùng `If-Match` theo rowversion bệnh nhân để chống ghi đè.
- OpenAPI/generated client, Clinic API test, typecheck/lint và regression trên
  database thử riêng đạt. Còn kiểm chứng thao tác thật trên giao diện.

## Cập nhật 2026-09-26 — gộp hồ sơ trùng PAT-10

- Admin toàn cục có thể tìm hồ sơ chuẩn, xem trước số lịch hẹn/lượt khám đã ký/
  hóa đơn/quyền truy cập và ghi lý do gộp trên Admin Web. Lệnh SQL kiểm tra hai
  rowversion, định danh, công việc đang mở, liên kết tài khoản xung đột và hai
  danh sách liên hệ khẩn cấp cùng đang dùng.
- Hồ sơ nguồn chuyển thành bí danh có lịch sử audit; liên kết tài khoản đang hoạt
  động được chuyển sang hồ sơ chuẩn. Lịch sử y tế và tài chính giữ khóa bệnh nhân
  gốc để bảo toàn dấu SHA-256, còn luồng đọc bệnh nhân và kiểm tra dị ứng nhận diện
  cả hai hồ sơ.
- Clean SQL baseline, patient-merge regression (gồm quyền, hash đã ký, chặn
  phiên bản cũ/liên kết chờ/hai chủ hồ sơ/hai danh sách liên hệ), các regression liên quan, OpenAPI,
  Clinic API test, typecheck và lint đạt trên database thử. Còn kiểm thử UI thật.

## Cập nhật 2026-09-26 — QUE-07 điều phối số hàng đợi

- Quầy tiếp nhận có nút bỏ qua số đã gọi và gọi lại số đã bỏ qua; mỗi thao tác
  bắt buộc lý do, kiểm tra quyền theo chi nhánh và ghi audit/outbox trong cùng
  transaction. Lượt khám vẫn `WAITING` khi bỏ qua, bác sĩ không thể bắt đầu
  khi số đang `SKIPPED`.
- Hủy lượt đóng cả số đã bỏ qua. SQL regression xác minh chuyển trạng thái,
  audit/outbox, gọi tiếp theo và hủy đồng bộ; OpenAPI, Clinic API test,
  typecheck/lint đạt. Còn kiểm thử trực tiếp trên giao diện với dữ liệu thử.

## Cập nhật 2026-11-27 — khôi phục giao dịch tiếp nhận và thu trước

- Quầy đăng ký và thu tiền chỉ định lưu khóa retry trong sessionStorage theo
  người dùng và số tiếp nhận/chỉ định; chỉ lưu dấu SHA-256 của dữ liệu gửi, không
  lưu thông tin bệnh nhân hay mã giao dịch ngân hàng trong bản ghi retry.
- Chặn gửi đồng thời trong cùng thao tác; khóa nhập liệu khi gửi, yêu cầu xác
  nhận lại sau khi đổi bệnh nhân/phương thức/mã thanh toán. Khi mất phản hồi,
  người thu có thể tải trạng thái mới để đối chiếu trước khi nhập lại giao dịch.
- Lỗi tải/in phiếu sau khi đăng ký thành công không bị báo thành lỗi thu tiền.
  Chỉ định không tồn tại trả HTTP 404 thay cho lỗi hệ thống.
- Migration `20261127_service_prepayment_retry.sql` xóa OUTPUT cũ trước khi xử
  lý; khóa ledger theo idempotency key, kiểm tra cùng chỉ định/người thu/thông
  tin thanh toán và giữ nguyên khoản thu khi retry sau khi hoàn tất kết quả.
- Kiểm chứng SQL trên database thử riêng: bảy ca retry, luồng đăng ký, đối trừ
  hóa đơn và chặn hoàn tất dịch vụ chưa thu tiền. Regression tái hiện lỗi OUTPUT
  ở thủ tục cũ và đạt sau khi sửa; không chạy fixture trên dữ liệu đang dùng.

## Rà giao diện và luồng lễ tân — 2026-11-27

- Màn tiếp nhận chia ba mục công việc: đăng ký khám, thu tiền chỉ định và hàng
  chờ khám. Nút gọi đến quầy và nút gọi vào phòng khám nằm đúng mục; đổi mục giữ
  nội dung đang nhập, đổi chi nhánh/quầy khi có hồ sơ nháp yêu cầu xác nhận.
- Khi gửi đăng ký/thu chỉ định, khóa đổi quầy, chi nhánh và các mục công việc;
  không cho chuyển lượt vắng trong khi hồ sơ đang được gửi.
- Quầy lịch hẹn bao gồm web, điện thoại và tại quầy; loại lịch đã có số khỏi bộ
  chọn phát mới và hiển thị dịch vụ/bác sĩ/phòng/giờ trước khi phát số.
- Tạo hồ sơ không bắt buộc số định danh nếu chưa ghi nhận bốn số cuối; nếu đã
  có thì phải khớp. Kiểm tra ngày sinh theo ngày nghiệp vụ; giới tính mặc định
  chưa khai báo. Tóm tắt hồ sơ được chọn và yêu cầu xác minh trước khi thu tiền.
- Giá 0 hoàn tất đăng ký không cần xác nhận nhận tiền; thiếu giá chặn tiếp nhận.
  Lỗi tải phiếu sau phát số thành công hướng dẫn in lại thay vì báo lỗi phát số.
- Kiểm chứng: 58 test Admin Web, typecheck, lint và production build đạt. Đã
  kiểm tra ba mục, hai quầy và giữ nội dung nhập trên trình duyệt bằng tài khoản
  lễ tân; không thực hiện giao dịch thu/hoàn tiền qua giao diện trong lần rà này.

## Tiếp nhận theo phòng — cập nhật 2026-11-27

- Đã thêm quan hệ dịch vụ–phòng, bác sĩ phụ trách phòng và trạng thái nhận bệnh;
  khách trực tiếp không còn chiếm hoặc yêu cầu slot của module lịch hẹn.
- Seed development thêm 7 nhóm, 22 dịch vụ và 21 phòng/khu vực, gồm X-quang hàm/
  đầu gối/ngực, siêu âm, xét nghiệm, khám chuyên khoa, nội soi và thủ thuật.
  Giá và nhân sự đi kèm là dữ liệu minh họa, giữ nguyên danh mục/lịch sử cũ.
- Quầy đăng ký có nút tìm tên/mã/nhóm dịch vụ, tìm không dấu, lọc nhóm và tự hiện
  phòng/bác sĩ/số lượt chờ. SQL xác nhận phòng khi ghi giao dịch và giữ replay
  idempotent khi phân công phòng thay đổi.
- Đã áp dụng migration và seed vào database development. Regression SQL trên
  database riêng gồm tiếp nhận không có slot, phòng có người chờ, phòng sai loại
  ánh xạ, phòng ngừng nhận và retry; các suite registration/reception/prepayment đạt.
- Đã kiểm tra UI tài khoản lễ tân: tìm “dau goi” trả đúng một dịch vụ, chọn dịch
  vụ hiện Phòng X-quang và giá 180.000 VND; không gửi giao dịch thu tiền qua UI.

## Chưa hoàn thành

- Phase 0 baseline freeze tổng thể, checksum và các defect P0 ngoài phạm vi Auth.
- Lần chạy GitHub Actions và branch protection chỉ xác minh được sau khi push.
- Theo dõi bản vá upstream cho 13 cảnh báo moderate bắc cầu Expo/React Navigation;
  không dùng `npm audit fix --force` vì công cụ đề xuất hạ Expo xuống bản breaking.
- Các mục Auth P1 như MFA, quản lý permission động và lịch sử session.
- Phase 3 còn kiểm chứng thao tác liên hệ khẩn cấp, dị ứng/bệnh nền và gộp hồ sơ
  trùng trên UI thật. PAT-10 đã có Admin Web/API/SQL, xem trước điều kiện chặn,
  lịch sử audit và regression giữ nguyên dấu SHA-256 của lượt khám đã ký.
- Phase 4 còn time-off, ngày nghỉ/lịch đặc biệt và quy trình duyệt ca; core đặt
  lịch online/tại quầy và reminder đa kênh đã hoàn thành qua Slice 09/15.
- Phase 5 đã có recall/skip/cancel ticket có lý do từ Admin Web đến SQL. Còn
  kiểm thử giao diện thật, chuyển số, đóng phiên, bảng hiển thị công khai và ước
  lượng thời gian chờ; lõi Reception & Queue của Slice 10 đã hoàn thành.
- Phase 6 còn kết quả nhiều phiên bản, đính kèm tệp và chữ ký số có kiểm chứng
  certificate; lõi bác sĩ hoàn tất/ký/bổ sung/hủy, công bố, lịch sử bệnh nhân,
  xác minh lại dấu SHA-256 và validation FINAL theo schema đã hoàn thành qua
  các chức năng lâm sàng tương ứng.
- Phase 7 còn quản lý nhà cung cấp, cập nhật/khóa danh mục thuốc và cảnh báo lô sắp
  hết hạn; lõi kê đơn–nhập kho–cấp–đảo–đối soát, tự hết hạn đơn, recheck dị ứng,
  race hai quầy và hoàn tồn bán an toàn đã hoàn thành.
- Phase 8 còn in/xuất hóa đơn, tích hợp payment gateway/webhook và hồ sơ claim bảo
  hiểm; lõi hóa đơn–thu–hoàn–VOID của Slice 13, completeness gate của Slice 25 và
  ledger bất biến của Slice 26 đã hoàn thành.
- Phase 9 còn replay dead-letter thủ công và export CSV/XLSX; lõi báo cáo,
  outbox publisher, reminder, retry tự động và dead-letter đã hoàn thành.
