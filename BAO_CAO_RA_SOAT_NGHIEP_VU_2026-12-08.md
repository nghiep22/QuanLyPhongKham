# Rà soát luồng nghiệp vụ QuanLyPhongKham — 08/12/2026

## Kết luận

Các điểm nghẽn lớn nhất nằm ở xử lý ngoại lệ trong lượt khám và nối dữ liệu giữa các bộ phận: hủy chỉ định, thay đổi chẩn đoán chính, sửa kết quả đã chốt, trả thuốc/hoàn tiền, và nhận cập nhật từ người khác. Các màn hình chính mở được không đồng nghĩa toàn bộ hành trình bệnh nhân đã được nghiệm thu.

Đây là báo cáo đánh giá hiện trạng, không phải bản sửa mã. P1 = cần xử lý trước nghiệm thu vận hành; P2 = ảnh hưởng tính liền mạch/khả năng phục hồi. Không ghi nhận P0 trong phạm vi đã kiểm tra. Các phát hiện từ mã nguồn bên dưới cần được tái hiện bằng fixture riêng trước khi sửa; không thử các thao tác ghi tiền, ký bệnh án hoặc cấp thuốc trên dữ liệu đang dùng.

## Phạm vi và cách kiểm tra

- Lập danh mục route của Admin Web, User Web và các nhóm màn mobile; rà soát điểm gọi API, trạng thái, quyền và chuyển bước.
- Đối chiếu router/service/repository nghiệp vụ với baseline SQL và các migration mới. Baseline có nhiều định nghĩa lặp; khi đối chiếu dùng định nghĩa cuối cùng.
- Quét nguồn frontend, backend, worker và các package nội bộ; đọc sâu các điểm chuyển trạng thái và các đường lỗi. Không đọc thủ công từng dòng thư viện, mã sinh, hoặc mọi file cấu hình.
- Trên trình duyệt: dùng phiên Admin và bệnh nhân có sẵn; mở các màn hình chính, đọc danh sách/bộ lọc, không phát sinh giao dịch nghiệp vụ.
- Chạy `npm test`, `npm run typecheck`, `npm run lint`, `npm run openapi:lint`.

### Kết quả kiểm tra tự động

| Thành phần | Test đạt |
|---|---:|
| Admin Web | 137 |
| User Web | 2 |
| Mobile | 29 |
| Auth Service | 37 |
| Clinic Service | 161 |
| Scheduler Worker | 14 |
| **Tổng** | **380** |

Typecheck, lint và OpenAPI lint đều đạt. Các kết quả này không bao gồm bộ SQL tích hợp hoặc E2E nhiều vai trò. Không chạy codegen vì các file client đang có thay đổi của người dùng. Không chạy lại build toàn dự án trong đợt này.

Truy vấn kiểm chứng trực tiếp định nghĩa procedure trong SQL không hoàn tất trong phiên này và đã được dừng. Vì vậy, kết luận SQL trong báo cáo dựa trên file hiện có trong workspace; không khẳng định database đang chạy đã áp dụng đúng mọi migration.

## Các vấn đề cần xử lý

### NV-01 — P1: Không có đường hủy riêng một chỉ định, nhưng chỉ định chưa xong chặn hoàn tất khám

**Tình huống:** Bác sĩ thêm xét nghiệm nhầm, bệnh nhân từ chối thực hiện, hoặc phòng thực hiện không còn khả dụng. Chỉ định ở ORDERED/IN_PROGRESS và không thể trả kết quả hợp lệ.

**Bằng chứng:** `fe/admin-web/src/features/clinical/clinical-page.tsx:527` chỉ thêm dịch vụ; `be/services/clinic-service/src/modules/clinical/clinical.router.ts` không có command hủy dịch vụ. `quan_ly_phong_kham.sql:12285` chặn hoàn tất khi còn dịch vụ mở. Không tìm thấy command hủy một chỉ định trong các router/SDK đang có.

**Ảnh hưởng:** Lượt khám bị giữ IN_PROGRESS; không thể hoàn tất và phát hành hóa đơn theo quy trình bình thường. Hủy cả lượt khám không thay thế được việc bỏ một chỉ định, nhất là khi đã có thanh toán hoặc các kết quả khác.

**Hướng sửa:** Hủy từng chỉ định với lý do, quyền, kiểm tra phiên bản; phân biệt chưa thu tiền/đã thu tiền/đã có kết quả. Tích hợp hoàn khoản thu tương ứng trước khi đóng nhánh hủy. Hiện lễ tân có thu trước dịch vụ nhưng chưa có API hoàn riêng khoản thu chỉ định.

**Ca nghiệm thu:** Chỉ định nhầm → hủy chỉ định → các dịch vụ khác giữ nguyên → hoàn tất khám; thêm ca đã thu tiền và retry sau mất phản hồi.

### NV-02 — P1: Chẩn đoán chính bị cố định ngay khi thêm

**Tình huống:** Nhập chẩn đoán chính sơ bộ, sau kết quả cận lâm sàng cần đổi sang chẩn đoán cuối cùng.

**Bằng chứng:** `quan_ly_phong_kham.sql:12073` từ chối thêm chẩn đoán chính thứ hai; `fe/admin-web/src/features/clinical/clinical-page.tsx:670` khóa checkbox khi đã có chẩn đoán chính. Router chỉ có POST thêm chẩn đoán; không có sửa, xóa hoặc đổi chẩn đoán chính.

**Ảnh hưởng:** Không thể điều chỉnh có cấu trúc trước khi ký; chẩn đoán cũ vẫn được chọn cho hồ sơ/tóm tắt/in ấn. Phụ lục sau ký không giải quyết việc sửa chẩn đoán chính trong lúc đang khám.

**Hướng sửa:** Cho sửa/loại bỏ/đổi chẩn đoán chính khi IN_PROGRESS, bắt buộc đúng một chẩn đoán chính khi hoàn tất; giữ lịch sử trước/sau và kiểm tra phiên bản.

### NV-03 — P1: Kết quả dịch vụ chốt một lần, chưa có đường đính chính kết quả

**Tình huống:** Kỹ thuật viên chốt nhầm kết quả và phát hiện trước khi bác sĩ ký.

**Bằng chứng:** Định nghĩa cuối `sp_finalize_service_result` tại `quan_ly_phong_kham.sql:18508` chỉ chấp nhận dịch vụ đang mở; dòng 18513 từ chối khi đã có kết quả. `service-result-row.tsx` chỉ hiện form khi chưa có `service.result`; router không có command sửa/đính chính kết quả dịch vụ.

**Ảnh hưởng:** Không sửa được kết quả có cấu trúc đã chốt qua ứng dụng. Trạng thái AMENDED và số phiên bản có trong mô hình hiển thị nhưng chưa có hành động nghiệp vụ tương ứng trong API này.

**Hướng sửa:** Thêm phiên bản đính chính có lý do, giữ bản cũ, kiểm soát người nhập/người xác nhận và chính sách trước/sau công bố. Không ghi đè dữ liệu đã ký.

### NV-04 — P1: Trả thuốc và hoàn tiền sau giao/phát hành hóa đơn chưa tạo thành quy trình khép kín

**Tình huống A:** Đã giao thuốc nhưng chưa phát hành hóa đơn, bệnh nhân trả thuốc. API hoàn ứng trước từ chối vì `handed_over_at_utc` đã có; hoàn tại thu ngân yêu cầu payment allocation trên hóa đơn.

**Tình huống B:** Đã phát hành hóa đơn, bệnh nhân trả thuốc. Đảo thuốc bị chặn vì dòng thuốc đã thuộc hóa đơn không còn DRAFT. Hoàn tiền hóa đơn chỉ thay đổi tiền/phân bổ và trạng thái nợ, không tạo chứng từ điều chỉnh hàng trả.

**Bằng chứng:** `quan_ly_phong_kham.sql:18007` chặn hoàn ứng trước sau giao và hướng dẫn trả theo hóa đơn; dòng 14007 chặn đảo thuốc đã lên hóa đơn; `sp_refund_payment_allocation` tại dòng 15289 hoàn tiền, còn dòng 15363 tính lại balance_due. Router nhà thuốc/thu ngân không có quy trình credit note/điều chỉnh hóa đơn gắn với trả thuốc.

**Ảnh hưởng:** Không có đường hoàn tất nghiệp vụ hàng trả + tiền + điều chỉnh nghĩa vụ thanh toán trong một quy trình được kiểm soát. Không kết luận rằng mọi hoàn tiền đều phải nhập lại kho: đó phải là một quyết định riêng dựa trên tình trạng hàng.

**Hướng sửa:** Thiết kế trả thuốc theo dòng gốc, chứng từ điều chỉnh, nơi nhận hàng (bán lại/cách ly), số tiền hoàn và xử lý khoản thu chưa phân bổ. Bảo đảm retry không nhập kho/hoàn tiền hai lần.

### NV-05 — P1: Quyền hoàn tiền thuốc đang dựa vào quyền tạo lượt khám

**Bằng chứng:** `quan_ly_phong_kham.sql:17987` kiểm tra `ENCOUNTERS_CREATE` trong `sp_clinic_refund_medicine_prepayment`. Trong khi hoàn tiền đăng ký tại dòng 16718 kiểm tra `PAYMENT_REFUND`. Router và service chỉ xác thực actor rồi chuyển lệnh; `medicine-payment-desk.tsx:92` dựa vào `refundAllowed`, không kiểm tra permission hoàn tiền.

**Ảnh hưởng:** Actor có quyền tiếp nhận nhưng không có PAYMENT_REFUND vẫn vượt qua cổng phân quyền của command hoàn tiền thuốc nếu đủ các điều kiện giao dịch khác. Phân quyền tài chính không thống nhất giữa các loại khoản thu.

**Hướng sửa:** Dùng PAYMENT_REFUND hoặc một permission hoàn ứng trước thuốc được định nghĩa rõ; đồng bộ SQL/API/UI và dữ liệu role. Nếu nghiệp vụ chủ đích giao quyền hoàn cho lễ tân, phải cấp quyền tài chính rõ ràng thay vì suy từ ENCOUNTERS_CREATE.

### NV-06 — P2: Bàn giao kết quả giữa kỹ thuật viên và bác sĩ phụ thuộc tải lại thủ công

**Bằng chứng:** `clinical-page.tsx:81` poll danh sách 10 giây, nhưng query chi tiết tại dòng 108 không poll và không được invalidation khi danh sách thay đổi. `clinical-care-page.tsx:26` cũng không poll công việc. Mặc định QueryClient chỉ có retry/staleTime (`main.tsx:11`), không có polling chung.

**Ảnh hưởng:** Khi hai người làm việc ở hai máy và giữ nguyên màn hình, chỉ định mới/khoản thu mới/kết quả mới không tự xuất hiện trong workspace đang mở. Bác sĩ có thể vẫn thấy dịch vụ chưa hoàn tất và nút hoàn tất bị khóa dù kỹ thuật viên đã trả kết quả.

**Hướng sửa:** Poll hoặc phát sự kiện cập nhật đúng encounter/service; giữ nội dung đang nhập và If-Match, tránh dùng refresh làm mất bản nháp. Tối thiểu hiển thị dữ liệu đã cũ và thao tác tải kết quả rõ ràng.

### NV-07 — P2: Đặt/đổi lịch chưa bảo vệ intent chưa rõ kết quả khi đổi payload hoặc tải lại

**Bằng chứng:** `counter-booking.tsx:99`, `fe/user-web/src/pages/booking-page.tsx:128` và `fe/mobile/src/features/appointments/appointment-screen.tsx:196` giữ retry bằng `useRef`; payload khác tạo key mới. Counter reset tại dòng 90 xóa retry. Khóa không được lưu để phục hồi sau tải lại. Backend có idempotency nhưng chỉ có hiệu lực khi gửi lại đúng key.

**Tình huống:** Máy chủ đã lưu lịch A nhưng phản hồi mất → người dùng đổi slot/bệnh nhân/nội dung hoặc tải lại → gửi key mới. Có thể nhận thêm lịch, đổi lịch lần nữa hoặc bị báo xung đột mà giao diện chưa giải thích lịch nào đã được ghi. Khả năng trùng cụ thể còn phụ thuộc ràng buộc thời gian của từng trường hợp; không khẳng định mọi retry đều tạo lịch trùng.

**Hướng sửa:** Giữ intent chưa rõ kết quả theo tài khoản/nghiệp vụ, đối chiếu lịch trước khi cho thay payload; hỗ trợ phục hồi sau reload. Không tự coi lỗi mạng là giao dịch thất bại.

### NV-08 — P2: Các danh sách phục vụ công việc bị cắt 100/200 dòng mà chưa có phân trang/cảnh báo

**Bằng chứng:** `sp_clinic_list_encounters` tại `quan_ly_phong_kham.sql:12704` dùng TOP(100), API không có phân trang/ngày cho màn khám. Query gửi cả WAITING, IN_PROGRESS, COMPLETED, SIGNED. `sp_clinic_list_service_prepayments` dòng 18360 dùng TOP(200), ưu tiên chưa thu nhưng sắp xếp mới nhất trước.

**Ảnh hưởng:** Khi bác sĩ có nhiều lịch sử, lượt đang chờ cũ có thể bị đẩy ra ngoài 100 dòng. Khi tồn đọng trên 200 chỉ định, phiếu chưa thu cũ có thể biến mất khỏi quầy. Người dùng không có chỉ báo rằng danh sách đang bị cắt.

**Hướng sửa:** Tách danh sách công việc mở khỏi lịch sử; phân trang hoặc lọc ngày/tìm trực tiếp; cảnh báo khi vượt giới hạn. Test biên 100/101 và 200/201 với dữ liệu trạng thái hỗn hợp.

### NV-09 — P2: Hồ sơ bệnh nhân trên web/mobile chưa có đơn thuốc trong kết quả khám

**Bằng chứng:** `ClinicalRepository.patientRecord`/mapper `patientRecord` và các kiểu `PatientClinicalRecord` có sinh hiệu, chẩn đoán, dịch vụ, phụ lục, nhưng không trả danh sách đơn/dòng thuốc. `fe/user-web/src/pages/records-page.tsx:26` và màn `medical-records-screen.tsx` không có phần đơn thuốc.

**Ảnh hưởng:** Bệnh nhân xem được kết quả đã công bố nhưng phải dựa vào giấy hoặc nội dung dặn dò để biết lại thuốc, liều và cách dùng. Đây là khoảng trống hành trình sau khám; không phải lỗi truy cập kết quả đã công bố.

**Hướng sửa:** Khi yêu cầu sản phẩm bao gồm theo dõi điều trị, công bố snapshot đơn đã phát hành cùng hồ sơ, kèm tình trạng giao thuốc phù hợp; không lộ đơn nháp hoặc thông tin kho nội bộ.

### NV-10 — P2: Đơn thuốc nháp chỉ có thêm dòng, sửa một dòng phải hủy và kê lại cả đơn

**Bằng chứng:** `clinical-prescription-panel.tsx:147` có form thêm; các hành động sau đó là kiểm tra/phát hành/hủy cả đơn. `pharmacy.router.ts` có POST thêm item, không có PATCH/DELETE item. Nút “Xóa nội dung đang nhập” chỉ xóa state form, không xóa dòng thuốc đã lưu.

**Ảnh hưởng:** Nhập sai số lượng/liều một thuốc trong đơn nhiều thuốc phải hủy cả đơn và kê lại. Có đường vòng nên không xếp cùng mức với việc không sửa được chẩn đoán chính.

**Hướng sửa:** Sửa/xóa dòng khi DRAFT, kiểm tra phiên bản và chạy lại kiểm tra dị ứng khi thay thuốc; khóa thay đổi nội dung sau phát hành.

## Ma trận các màn hình

“Đã mở” chỉ xác nhận màn vào được và quan sát được nội dung trong phiên hiện tại, không đồng nghĩa đã thử hết nút hoặc đã nghiệm thu toàn bộ luồng.

| Giao diện / nhóm màn | Mức kiểm tra | Kết quả hoặc điểm cần chú ý |
|---|---|---|
| Admin — Tổng quan | Mã + đã mở | Tải được chỉ số; không dùng số 0 để suy ra hết tồn đọng lịch sử |
| Admin — Bệnh nhân, form tạo/sửa, gộp hồ sơ | Mã + đã mở trang chính | Có đối chiếu trùng/phiên bản; dữ liệu đang có một ngày sinh năm 0005, nên cân nhắc kiểm tra lỗi nhập năm mà vẫn cho xử lý ngoại lệ |
| Admin — Nhân sự, bác sĩ, role | Mã + đã mở trang chính | Tải được; cần nghiệm thu khóa bác sĩ đang có lượt mở và phương án bàn giao |
| Admin — Danh mục, phòng, giá, schema kết quả | Mã + đã mở trang chính | Tài nguyên có cấu hình; cần thử thay trạng thái phòng sau khi có chỉ định |
| Admin — Ca/slot, báo bận | Mã + đã mở | Ngày 08/12/2026 tại MAIN không có slot và không có ca đã công bố; đây là tình trạng dữ liệu quan sát được |
| Admin — Lịch của tôi | Mã | Không có phiên bác sĩ để nghiệm thu UI trong đợt này |
| Admin — Lịch hẹn, đặt tại quầy, đổi/hủy/no-show | Mã + đã mở trang chính | NV-07; không tạo lịch thật |
| Admin — Tiếp nhận, phát số, đăng ký, thu phí | Mã + đã mở | Không phát số/thu phí; NV-01 và NV-05 ảnh hưởng nhánh liên quan |
| Admin — Thu tiền chỉ định | Mã | NV-01, NV-08; có retry/expectedAmount nhưng chưa có hoàn riêng chỉ định |
| Admin — Thanh toán thuốc | Mã | NV-04, NV-05; phân biệt soạn/thu/giao đã có trong mô hình |
| Admin — Hàng chờ khám, bảng gọi số | Mã; trang tiếp nhận đã mở | Cần nghiệm thu thực địa nhiều phòng, vắng mặt và gọi lại |
| Admin — Bác sĩ khám/kê đơn/ký/công bố | Mã | NV-01, NV-02, NV-06, NV-08, NV-10; chưa nghiệm thu UI bằng phiên bác sĩ |
| Admin — Điều dưỡng/sinh hiệu | Mã | Workspace theo primary branch, chưa có chọn chi nhánh; NV-06 |
| Admin — Kỹ thuật viên/kết quả | Mã | NV-03, NV-06; workspace chỉ trả công việc mở |
| Admin — Nhà thuốc, FEFO, kho | Mã + đã mở | Đọc được đơn/kho/đối soát; NV-04, NV-10; không ghi xuất nhập |
| Admin — Thu ngân, hóa đơn, hoàn tiền | Mã + đã mở | NV-04; có bảo vệ retry và chỉ dẫn điều kiện phát hành |
| Admin — Báo cáo | Mã + đã mở | Tải được số liệu vận hành; chưa đối chiếu từng chỉ số với sổ tiền/kho |
| Admin — Audit, xử lý nền | Mã + đã mở | Tải được nhật ký và hàng lỗi; chưa thử retry/resolve |
| Admin — Đăng nhập/quên/đặt lại/đổi mật khẩu | Mã; dùng phiên sẵn có | Không đổi mật khẩu hoặc phát OTP |
| Web — Trang chủ | Mã + đã mở | Tải được danh mục và khôi phục phiên bệnh nhân |
| Web — Khám phá dịch vụ/bác sĩ/chuyên khoa/chi nhánh và chi tiết | Mã; đã mở trang khám phá | Danh mục mẫu đang xuất hiện công khai trong môi trường local; chưa mở mọi bản ghi chi tiết |
| Web — Tin tức/danh sách/chi tiết | Mã; đã mở danh sách | Nội dung và đường dẫn có sẵn; chưa xác minh nguồn từng bài |
| Web — Đặt/đổi/hủy lịch | Mã + đã mở | NV-07; có hồ sơ hợp lệ, lịch sử 18 lịch, không có lịch sắp tới ở phiên quan sát |
| Web — Hồ sơ/ủy quyền/liên hệ khẩn cấp | Mã + đã mở trang chính | Đọc được liên kết và yêu cầu cũ; không duyệt/cấp/thu hồi quyền |
| Web — Kết quả khám | Mã + đã mở danh sách | Có 3 lượt đã công bố; NV-09 |
| Web — Tài khoản/bảo mật | Mã + đã mở | Không sửa hoặc đăng xuất phiên người dùng |
| Web — Đăng ký/OTP/khôi phục mật khẩu | Mã | Chưa thử delivery thật |
| Mobile — Welcome/login/register/OTP/forgot/reset/change password | Mã + test hiện có | Chưa chạy trên thiết bị/emulator |
| Mobile — Dashboard/account/tabs | Mã | Chưa nghiệm thu điều hướng runtime |
| Mobile — Khám phá/chi nhánh/chuyên khoa/giá/bác sĩ và chi tiết | Mã | Chưa nghiệm thu runtime từng màn |
| Mobile — Đặt/đổi/hủy lịch | Mã + test trạng thái | NV-07 |
| Mobile — Hồ sơ/ủy quyền/liên hệ khẩn cấp | Mã | Chưa nghiệm thu quyền thay đổi khi app đang mở |
| Mobile — Kết quả khám | Mã | NV-09 |

## Giới hạn cần giữ khi đọc kết quả

- Chưa thực hiện hành trình ghi dữ liệu xuyên suốt bằng nhiều vai trò, hai thiết bị cùng thao tác, hoặc mất mạng sau commit trên trình duyệt.
- Chưa chạy mobile thực tế; không gọi việc quét mã là “đã kiểm tra toàn bộ màn hình trên điện thoại”.
- Không kết luận các mục không có phát hiện là không còn lỗi.
- Ngày không có slot có thể do ca hết hiệu lực/chưa công bố/chưa sinh hoặc cấu hình khác; cần đối chiếu dữ liệu cụ thể trước khi sửa worker.
- Tài khoản Admin hiện tại không có quyền mở màn bác sĩ là phù hợp việc tách quyền; không coi đây là lỗi phân quyền.
- Dữ liệu mẫu có các lượt cũ/đơn hết hạn. Cần bộ fixture mới theo ngày nghiệp vụ để nghiệm thu mà không sửa lịch sử của người dùng.

## Thứ tự xử lý đề xuất

1. Khép kín hủy chỉ định và hoàn ứng trước dịch vụ (NV-01), sửa chẩn đoán chính (NV-02), phân quyền hoàn tiền (NV-05).
2. Thiết kế đính chính kết quả (NV-03) và trả thuốc/điều chỉnh hóa đơn/hoàn tiền (NV-04).
3. Đồng bộ công việc giữa các bộ phận, bảo vệ intent đặt lịch, phân trang danh sách công việc (NV-06–08).
4. Bổ sung đơn thuốc cho cổng bệnh nhân và chỉnh dòng đơn nháp (NV-09–10).
5. Nghiệm thu một ca đầy đủ: đặt lịch → lễ tân nhận/thu → bác sĩ khám → chỉ định → lễ tân thu → kỹ thuật viên trả kết quả → bác sĩ chốt/ký/công bố → nhà thuốc soạn → lễ tân thu thuốc → giao thuốc → hóa đơn. Lặp lại với từ chối dịch vụ, sai chẩn đoán, sửa kết quả, thiếu thuốc, trả thuốc, mất mạng và hai người thao tác cùng lúc.


## Cập nhật sau đợt sửa 1

Đã bổ sung mã sửa chẩn đoán (NV-02), quyền hoàn thuốc (NV-05) và tải lại công việc/chi tiết (NV-06). 385 test, typecheck, lint, OpenAPI lint và build Admin Web đạt. Hai migration chưa áp dụng và SQL integration chưa chạy do kết nối SQL local bị từ chối; chưa đánh dấu các mục này nghiệm thu. NV-01, NV-03, NV-04 và NV-07–10 còn mở. Xem `be/database/migrations/20261208_WORKFLOW_FIXES.md` để biết thay đổi và lệnh triển khai.

## Cập nhật 22/12/2026

- NV-02, NV-05: hai migration ngày 08/12 đã áp dụng trên database local, test SQL đạt. Chưa nghiệm thu trên giao diện.
- NV-01: đã có mã hủy từng chỉ định (màn khám) và hoàn tiền chỉ định đã hủy (Thu ngân). Migration `20261222_service_order_cancellation.sql` đã áp dụng trên database local, test SQL đạt. Giao diện đã thử với phản hồi giả lập và ca bị từ chối; chưa hủy, hoàn một chỉ định thật từ đầu đến cuối.
- NV-03: đã có mã đính chính kết quả bằng phiên bản mới kèm lý do. Migration `20261222_service_result_correction.sql` đã áp dụng trên database local, test SQL đạt. Giao diện bác sĩ và kỹ thuật viên đã thử với kết quả giả lập và ca bị từ chối; chưa đính chính một kết quả thật từ đầu đến cuối.
- NV-04: đã có mã nhận trả thuốc sau khi giao (Nhà thuốc) và hoàn tiền thuốc trả lại (Thu ngân). Migration `20261222_medicine_returns.sql` đã áp dụng trên database local, test SQL đạt. Giao diện đã thử với phản hồi giả lập; chưa trả thuốc, hoàn tiền thật từ đầu đến cuối. Hóa đơn đã phát hành có bảo hiểm chưa hỗ trợ trả thuốc.
- NV-06: đã có mã tự tải lại danh sách và chi tiết công việc mỗi 10 giây; màn hình kỹ thuật viên/điều dưỡng tạm dừng khi đang nhập dở. Chưa nghiệm thu với hai máy cùng làm việc.
- NV-07: đặt/đổi lịch ở quầy, web và mobile lưu yêu cầu cùng khóa gửi lại trước khi gửi. Khi chưa rõ kết quả (kể cả sau khi tải lại), màn hình chặn yêu cầu khác cho đến khi gửi lại đúng yêu cầu cũ hoặc đối chiếu danh sách lịch. Quầy và web lưu trong phiên của tab (đóng tab là mất); mobile lưu trong bộ nhớ mã hóa. Quầy và web đã thử trên trình duyệt với API giả lập; mobile mới có test logic và typecheck, chưa chạy trên thiết bị.
- NV-08: lượt khám, phiếu chỉ định chờ thu, đơn thuốc và danh sách thu ngân xếp việc chưa xong trước lịch sử, báo rõ khi còn mục chưa hiện và tìm được mục ngoài giới hạn theo tên hoặc mã. Danh mục thuốc và lô còn dùng không còn bị cắt; đơn của lượt khám đang mở luôn có mặt. Cần áp dụng migration `20261222_work_list_limits.sql` trước khi chạy bản API mới. Danh sách hồ sơ đã ký của một bệnh nhân (100) và kết quả tìm bệnh nhân (50/30) giữ nguyên giới hạn.
- NV-09: hồ sơ đã công bố trên web và mobile có thêm đơn thuốc đã phát hành: thuốc, liều, cách dùng, số lượng đã giao/đã trả và trạng thái; đơn đã hủy có cảnh báo không dùng. Không lộ đơn nháp, ghi chú nội bộ hay thông tin kho. Migration `20261222_patient_record_prescriptions.sql` đã áp dụng trên database local, test SQL đạt; nơi khác phải áp dụng trước khi chạy bản API mới. Web đã thử trên trình duyệt với API giả lập; mobile mới có test logic và typecheck, chưa chạy trên thiết bị.
- NV-10: bác sĩ kê đơn sửa hoặc xóa được từng dòng thuốc khi đơn còn nháp, có đối chiếu phiên bản, kiểm tra lại dị ứng và nhật ký trước/sau; phát hành xong thì khóa. Migration `20261222_prescription_item_edit.sql` đã áp dụng trên database local, test SQL đạt; nơi khác phải áp dụng trước khi chạy bản API mới. Đã thử màn hình với API giả lập, chưa thử với server thật.
- NV-01 đến NV-10 đều đã có bản sửa; các giới hạn còn lại nằm trong từng mục ở trên.
- Đã chạy thử NV-01 đến NV-10 trên server thật ngày 22/12/2026 (gateway, auth, clinic, Admin Web, User Web), các luồng đều đúng. Một số bước ở quầy, cấp phát và trả kết quả xét nghiệm gọi qua API thay vì bấm trên giao diện. Chưa thử ứng dụng mobile, tiến trình xử lý nền và cảnh báo dị ứng khi kê đơn.
- Đã sửa 6 lỗi hiển thị phát hiện khi chạy thử: nhà thuốc thiếu số ngày/thời điểm dùng; dòng đã cấp và phiếu trả thiếu tên thuốc; form hoàn tiền tự biến mất sau khi mất phản hồi mà không báo kết quả; hóa đơn nháp ghi “Còn thu”; thông báo mất kết nối bằng tiếng Anh; các trang tràn ngang khi cửa sổ hẹp.
