# Kiểm thử nghiệp vụ phòng khám — 29/11/2026

## Tiến độ sửa ngày 30/11/2026 — bộ chọn lô theo dòng kê và quầy cấp

**QA-24 đã sửa.** Bộ chọn FEFO đọc lô còn hạn và còn tồn theo thuốc của dòng kê và quầy của phiên cấp phát. Giới hạn 500 dòng tồn trong tổng quan chi nhánh không còn làm mất lô cần cấp. SQL kiểm tra quyền theo chi nhánh và kiểm tra lại điều kiện FEFO khi ghi ca cấp.

SQL local đã áp dụng migration `20261130_dispensing_batches.sql`. Ca thử hoàn tác với 501 lô của thuốc khác xác nhận truy vấn vẫn trả lô hạn gần và các lô cùng hạn của thuốc cần cấp, đồng thời chặn dược sĩ của chi nhánh khác. Trình duyệt dùng dữ liệu mô phỏng xác nhận đổi dòng hủy truy vấn cũ, lỗi tải khóa nút cấp, và tải lại cho phép cấp đúng một lần theo dòng và lô đã chọn. Toàn dự án đạt 361 test, gồm kiểm thử API mới. Bộ hồi quy cấp thuốc/phát hành hóa đơn đạt 10/10 ca SQL. Typecheck, lint, build và OpenAPI lint đều đạt.

## Tiến độ sửa ngày 30/11/2026 — mất phản hồi khi phát hành hóa đơn

**QA-23 đã sửa.** Thu ngân lưu khóa phát hành theo tài khoản, chi nhánh và hóa đơn. Nếu mất phản hồi, mục Giao dịch cần đối chiếu vẫn hiện sau khi tải lại cùng tab và có nút mở đúng hóa đơn. Đối chiếu xác nhận hóa đơn đã phát hành hoặc đã hủy. Khi hóa đơn vẫn là bản nháp, nút Gửi lại phát hành dùng đúng khóa trước. Điều kiện chặn được API xác nhận ngay lần đầu, như phiên cấp thuốc còn mở, vẫn hiển thị hướng xử lý và giải phóng khóa của lần gửi đó.

Trình duyệt với dữ liệu mô phỏng đã kiểm tra hai lần ngắt phản hồi. Hóa đơn đã ghi được xác nhận bằng thao tác đọc sau tải lại. Hóa đơn chưa ghi được phát hành đúng một lần khi gửi lại cùng khóa. Ca còn phiên cấp thuốc mở vẫn báo đúng lỗi nghiệp vụ. Test SQL `billing-core.test.sql` đạt và xác nhận phát hành rồi gửi lại chỉ tạo một sự kiện `INVOICE_ISSUED`. Fixture SQL tạo bác sĩ riêng trong transaction và rollback sau kiểm tra. Toàn dự án đạt 357 test, typecheck, lint và build.

## Tiến độ sửa ngày 30/11/2026 — số lượng, khoản thu và phát hành hóa đơn

API Nhà thuốc và Thu ngân nhận đúng số lượng có tối đa ba chữ số thập phân và số tiền có tối đa hai chữ số thập phân. Hai lỗi tái hiện với số lượng `1,001` và số tiền `0,29` đã được sửa. Dữ liệu vượt độ chính xác cho phép trả 400 trước khi gọi nghiệp vụ ghi.

- **QA-18.** Trình duyệt cho chọn hai lô có cùng hạn gần nhất, khóa lô hạn xa và loại lô đã hết hạn hoặc hết hạn trong ngày. Với lượng còn trên đơn là `1,001`, biểu mẫu báo vượt giới hạn ở `1,002`. Một lần cấp `1,001` qua Clinic API ghi đúng một dòng vào dữ liệu mô phỏng.
- **QA-19.** Thu ngân hiển thị đúng chỉ dẫn ở cả bốn tình huống chặn phát hành. Cảnh báo được xóa khi chuyển hóa đơn. Liên kết Nhà thuốc mở đúng đơn của lượt khám. Sau khi hoàn tất phiên cấp mô phỏng và quay lại đúng hóa đơn, phát hành thành công.

Bộ hồi quy SQL đạt 10/10 ca, gồm đối chiếu dòng thuốc `1,001` trên hóa đơn đã phát hành. Fixture SQL được rollback, còn kiểm thử trình duyệt dùng dữ liệu trong bộ nhớ. Toàn dự án đạt 354 test, typecheck, lint, build và OpenAPI lint.

## Tiến độ sửa ngày 30/11/2026 — đổi lịch trên cổng bệnh nhân

Web và Android dùng chung quy tắc hiển thị lịch quá giờ, hết giữ chỗ và hạn tự đổi/hủy của từng chi nhánh. Trang chủ Web tiếp tục hiển thị lượt đã tiếp nhận hoặc đang khám sau giờ hẹn. Khi đổi lịch, hai cổng giữ chi nhánh ban đầu và yêu cầu chọn rõ dịch vụ thay thế nếu dịch vụ cũ đã ngừng nhận lịch. Bộ chọn Android hiển thị thêm mã và thời lượng để phân biệt dịch vụ cùng tên.

Kiểm tra Web trên trình duyệt với dữ liệu mô phỏng. Lịch quá giờ và lịch hết giữ chỗ hiện đúng nhãn trong Lịch sử. Lịch còn chờ khám nhưng đã qua hạn tự đổi/hủy hiển thị hướng dẫn liên hệ phòng khám. Một ca đổi lịch gửi đúng lịch hẹn, dịch vụ đã chọn và khung giờ ở chi nhánh gốc. Thẻ lịch hiển thị lại giờ và phòng mới sau phản hồi. Toàn dự án đạt 349 test, typecheck, lint và build, gồm bản xuất Android. Nghiệm thu trên thiết bị Android còn mở.

## Tiến độ sửa ngày 30/11/2026 — lịch quá giờ trên Android

**QA-12 trên Android.** Màn Lịch khám có hai mục Sắp tới và Lịch sử. Lịch đã xác nhận chuyển sang Lịch sử với nhãn “Quá giờ · chờ đối soát” khi hết khung giờ theo UTC. Lịch chờ xác nhận chuyển sang Lịch sử khi hết giữ chỗ. Các lượt đã tiếp nhận hoặc đang khám tiếp tục xuất hiện trong mục Sắp tới. Trang chủ dùng chung quy tắc này và cập nhật khi người dùng quay lại ứng dụng.

Hai nút Đổi lịch và Hủy lịch tuân theo `cancellationDeadlineMinutes` của chi nhánh. Lịch còn hiệu lực nhưng đã qua hạn tự đổi/hủy vẫn hiển thị trong Sắp tới và hướng dẫn liên hệ phòng khám. Ứng dụng kiểm tra lại hạn khi xác nhận thao tác. API tiếp tục quyết định kết quả giao dịch theo chính sách chi nhánh và trạng thái hiện tại.

Đạt 10 ca kiểm thử mới về ranh giới thời gian, trạng thái lượt khám và chính sách chi nhánh. Nghiệm thu thao tác trên thiết bị hoặc trình giả lập Android còn mở.

## Tiến độ sửa ngày 30/11/2026 — nhãn quầy và chuyển tài khoản

- **QA-20 đã sửa.** Phiếu chờ và bảng gọi số dùng chung nhãn “Quầy có lịch hẹn” cho số H. Trình duyệt hiển thị đúng nhãn ở cả danh sách đang gọi và đang chờ. Số D vẫn đến quầy trực tiếp, còn số đang gọi khám hiển thị tên phòng. Nội dung phiếu được kiểm tra bằng test cho cả hai làn và số cũ.
- **QA-21 đã sửa.** Sau đăng nhập, cổng nhân viên kiểm tra quyền mở trang bằng tài khoản vừa xác thực. Trình duyệt xác nhận bác sĩ đến từ trang Tiếp nhận và lễ tân đổi từ trang Khám bệnh đều về bảng điều hành. Liên kết Tiếp nhận hợp lệ giữ nguyên `branchId`, `appointmentId` và phần neo trang. Kiểm tra quyền áp dụng cả với biến thể chữ hoa và dấu gạch chéo cuối đường dẫn.

Kiểm thử trình duyệt dùng tài khoản và dữ liệu mô phỏng. Toàn monorepo đạt 339 test, typecheck, lint và build, gồm bản Android export và .NET Gateway. Đặc tả OpenAPI qua lint.

## Tối ưu giao diện ngày 30/11/2026 — thu gọn khối có nhiều dữ liệu

**QA-22 — đã sửa theo yêu cầu giảm cuộn trang.** Các danh sách đơn thuốc, hóa đơn, lượt khám, phiếu điều dưỡng/kết quả, hồ sơ bệnh nhân và nhân sự có tiêu đề thu/mở, tổng số bản ghi và khung cuộn riêng. Giảm khoảng đệm trên thẻ đơn/hóa đơn/lượt khám để xem được nhiều mục hơn. Thu danh sách không làm mất bản ghi đang chọn hoặc phần chi tiết bên cạnh.

Áp dụng giới hạn chiều cao cho danh sách lịch hẹn, ca bác sĩ, hàng chờ tiếp nhận, phiếu chờ thu, lịch sử cấp thuốc/thanh toán, tồn kho, yêu cầu liên kết, nhật ký, lịch sử xử lý nền và các phần báo cáo. Danh mục dịch vụ/phòng vẫn giữ cơ chế đóng/mở hiện có và bổ sung khung cuộn bên trong. Chiều cao tối đa 60vh/36rem trên desktop, 50vh/28rem khi màn hình hẹp; nội dung ngắn giữ chiều cao tự nhiên. Vùng cuộn có nhãn truy cập và có thể nhận focus để cuộn bằng bàn phím; không cắt bớt dữ liệu trả về.

Form “Tạo đơn từ lượt khám” và “Nhập kho” mặc định thu gọn; liên kết từ Khám bệnh có encounterId vẫn mở sẵn form tạo đơn. Khối lượt khám có thể lập hóa đơn thu mặc định khi đã có danh sách hóa đơn, vẫn mở sẵn khi chuyển từ lượt khám hoặc chi nhánh chưa có hóa đơn.

**Kiểm chứng:** production build/typecheck và lint Admin đạt; 108 test Admin hiện có đạt. Chrome tại MAIN: danh sách 6 đơn có nội dung cao 708px nằm trong khung 559px; phím End cuộn trong danh sách, chọn đơn cuối mở đúng chi tiết; đóng danh sách vẫn giữ chi tiết, mở lại/chọn đơn QA hoạt động. Danh sách 50 nhân viên có nội dung 3484px nằm trong khung 559px, chọn Hoàng Khánh Linh mở đúng hồ sơ. Danh mục 53 dịch vụ có nội dung 3717px nằm trong khung 558px và overflow auto. Thu ngân mở đúng hóa đơn PAID HD-20261129-000001-1 từ danh sách mới. Đã xem bố cục Nhà thuốc trên ảnh chụp Chrome và giữ tab demo mở. Chưa nghiệm thu trực tiếp mọi màn trên điện thoại; không phát sinh giao dịch tiền/kho hoặc thay đổi nghiệp vụ trong đợt giao diện này.

## Nghiệm thu Chrome ngày 30/11/2026 — lễ tân đặt lịch → bác sĩ hoàn tất

**Kết quả: ĐẠT luồng khám cơ bản có lịch đặt tại quầy.** Thao tác trực tiếp trên Chrome, ứng dụng local `localhost:5173`, dữ liệu ghi thật vào SQL `PrivateClinicManagement`. Hồ sơ, nội dung khám và khoản thu đều là dữ liệu QA mô phỏng, không dùng điều trị hoặc thu tiền ngoài hệ thống demo. Các bước nghiệp vụ dưới đây thực hiện qua giao diện, không dùng SQL để thay trạng thái lịch, thu tiền, gọi số, hoàn tất hoặc ký bệnh án.

**Chuẩn bị riêng bằng SQL, không tính là nghiệm thu giao diện lập ca:** script `be/database/seeds/qa-counter-doctor-20261130.sql` bổ sung dịch vụ/phòng `QA-E2E-301126`, giá 150.000đ, phân công bác sĩ demo đang rảnh và một slot 17:00–17:30 ngày 30/11 tại MAIN. Đề xuất → bác sĩ xác nhận → admin công bố → sinh slot dùng thủ tục nghiệp vụ với actor tương ứng. Không sửa lượt khám cũ hoặc đổi quyền/tài khoản. Đã tiếp nhận lúc 15:18, trong cửa sổ cho phép 120 phút trước hẹn.

| Bước kiểm tra trực tiếp | Kết quả quan sát |
| --- | --- |
| Lễ tân `receptionist.demo` tạo hồ sơ ngay trong wizard đặt lịch | Tạo `BN-20261130-000001-1`, tên “QA xuyên suốt lễ tân bác sĩ 301126”, ngày sinh 01/01/1990; không cần số điện thoại/giấy tờ giả. |
| Chọn dịch vụ, giờ, bác sĩ, phòng và lý do khám | Tạo `LH-20261130-000001-1`, kênh COUNTER, đã xác nhận; Hoàng Khánh Linh, 17:00, Phòng QA lễ tân bác sĩ, 150.000đ. |
| Mở quầy tiếp nhận từ kết quả đặt lịch | Giữ đúng MAIN, tự chọn đúng lịch trong làn “Đã có lịch hẹn”, đúng người bệnh/dịch vụ/bác sĩ/phòng/giờ. |
| Phát số, gọi quầy, đối chiếu hồ sơ và xác nhận thu | Cấp `H0001`; tạo `LK-20261130-000001-1` và phiếu thu `TT-20261130-000001-1` 150.000đ tiền mặt. Phiếu khám hiển thị đầy đủ thông tin; hàng chờ đúng bác sĩ/phòng. Đã đọc nội dung popup in; chưa xác nhận in ra máy in vật lý. |
| Đăng nhập bác sĩ khác `d26.doctor.30` | Danh sách của Hoàng Ngọc Diệp không có ca QA này; không nhận nhầm H0001. Bác sĩ này còn một ca cũ riêng, không tác động trong lượt test. |
| Đăng nhập bác sĩ phụ trách `d26.doctor.08` | Hoàng Khánh Linh thấy H0001 ở số kế tiếp và danh sách chờ của mình. Gọi số → bắt đầu khám thành công. Lý do khám giữ nguyên từ lịch hẹn. |
| Lưu nội dung và thử hoàn tất trước chẩn đoán | Lưu được bệnh sử, khám thực thể, nhận định, kế hoạch và dặn dò mô phỏng. Màn hoàn tất báo thiếu chẩn đoán chính, khóa nút kết thúc và có nút trở lại đúng mục cần xử lý. |
| Thêm chẩn đoán chính QA_TEST → hoàn tất → ký | Hoàn tất thành công; dịch vụ khám và số gọi kết thúc. Ký thành công, màn hình báo toàn vẹn đã xác minh, schema CLINIC_RECORD_V3. Đây là chức năng ký xác nhận của ứng dụng demo, không nghiệm thu chữ ký số bằng chứng thư. |
| Đăng nhập lại lễ tân | Lịch hẹn hiển thị “Hoàn tất”, không còn thao tác đổi/hủy; Tiếp nhận có “Hàng chờ khám · 0”. |

**Đối chiếu SQL sau ca:** lịch COUNTER/COMPLETED; encounter SIGNED và `is_in_progress=0`; arrival REGISTERED; queue H0001/COMPLETED; bác sĩ gọi và ký đều là `d26.doctor.08`; phòng `QA-E2E-301126`; dịch vụ COMPLETED, thành tiền 150.000đ; chẩn đoán QA_TEST là chẩn đoán chính. Đúng **1 encounter, 1 arrival, 1 queue ticket, 1 registration prepayment, 1 payment SUCCEEDED 150.000đ và 1 signature**. Người nhận tiền `receptionist.demo`. Không có đơn thuốc hoặc hóa đơn cho ca này. Dữ liệu QA được giữ để truy vết.

**QA-20 · P2 — nhãn trên phiếu số chưa thống nhất với làn tiếp nhận.** Dù lịch có kênh COUNTER, phiếu chờ H0001 ghi “Quầy online” và “theo dõi … quầy online”; giao diện dùng “Đã có lịch hẹn” và giải thích gồm web/điện thoại/tại quầy. Nguyên nhân đã xác định ở `fe/admin-web/src/shared/printing/documents.ts`: nhãn quầy suy ra từ tiền tố H. Đề xuất đổi nhãn thành “Quầy có lịch hẹn” trên phiếu và lời hướng dẫn; nếu cần theo dõi nguồn đặt thì hiển thị riêng kênh COUNTER/ONLINE/PHONE. Không ảnh hưởng việc chuyển đúng ca trong lần test này. **Đã sửa, xem cập nhật ở đầu báo cáo.**

**QA-21 · P3 — đổi vai trò đăng nhập giữ đường dẫn không có quyền.** Tái hiện lễ tân đang ở `/reception`, đăng xuất rồi đăng nhập bác sĩ: vào màn “Chưa có quyền mở phân hệ này”; chiều bác sĩ `/clinical` → lễ tân cũng tương tự. Nút “Về bảng điều hành” hoạt động và có thể tiếp tục bằng menu đúng quyền; API vẫn chặn đúng phạm vi. Đề xuất sau đăng nhập kiểm tra return path với quyền của tài khoản mới, tự về dashboard khi đường dẫn không hợp lệ. **Đã sửa, xem cập nhật ở đầu báo cáo.**

**Phạm vi còn lại:** lần này chứng minh một ca đặt tại quầy → tiếp nhận/thu phí → bác sĩ khám/hoàn tất/ký. Chưa nghiệm thu lại nhánh chuyển phòng, chỉ định xét nghiệm/chẩn đoán hình ảnh, cấp thuốc, quyết toán hóa đơn, công bố kết quả cho tài khoản bệnh nhân, mất mạng hoặc hai người thao tác đồng thời. Kết quả này không thay thế các mục chưa nghiệm thu UI của đợt 8 bên dưới.

## Tiến độ sửa ngày 30/11/2026 — đợt 8, FEFO và điều kiện phát hành hóa đơn

**QA-18 · P1 mới — bộ chọn lô không phản ánh đầy đủ điều kiện cấp.** Giao diện trước đây chỉ kiểm tra AVAILABLE và tồn dương, chưa loại lô hết hạn/hết hạn trong ngày và chưa khóa lô hạn xa khi còn lô hạn gần. SQL đã chặn, nhưng người dùng nhận lỗi chung. Đã sửa danh sách theo ngày của chi nhánh (gồm SE Asia Standard Time), đúng thuốc, quầy, trạng thái và tồn; chỉ cho chọn nhóm lô có hạn gần nhất. Các lô bằng hạn đều được phép chọn. Lô hạn xa có nhãn phải cấp lô hạn gần trước; lô mất điều kiện sau cập nhật có cảnh báo và khóa nút cấp. Kiểm tra lại trong handler trước khi tạo khóa giao dịch, khóa nút khi đang tải lại đơn/tồn.

**QA-19 · P2 mới — thiếu bước xử lý rõ khi hóa đơn chưa đủ điều kiện.** API giờ phân biệt lượt khám chưa hoàn tất, dịch vụ chưa hoàn tất/hủy, đơn thuốc nháp và phiên cấp thuốc còn mở. Thu ngân nhận hướng dẫn đúng bộ phận cần xử lý, cùng liên kết đến lượt khám hoặc nhà thuốc nếu tài khoản có quyền. Thông tin hướng dẫn gắn với đúng hóa đơn, xóa khi đổi hóa đơn. Không cho đổi chi nhánh/hồ sơ trong lúc đang gửi hoặc đối chiếu. Các ràng buộc SQL hiện có tiếp tục là nơi quyết định có được phát hành hay không.

**Sửa bổ sung.** Tồn, lô hết hạn, FEFO và lô không khả dụng trả 422 với mã nghiệp vụ riêng cho lần bị từ chối, tải lại dữ liệu để chọn/sửa lại. Đơn thuốc hết hiệu lực vẫn trả 409 riêng, cần bác sĩ xử lý. Giao dịch từng mất phản hồi vẫn giữ khóa theo cơ chế đợt 6–7, không tự bỏ khóa chỉ vì retry nhận 422. Số lượng còn được cấp tính theo phần nghìn để ca 0,300 − 0,100 cho đúng giới hạn 0,200, tránh sai số làm chặn nhầm.

**Kiểm chứng.** Admin Web 108 test và Clinic Service 139 test đạt; build Admin, typecheck Admin/Clinic, lint và OpenAPI lint đạt, đã sinh lại client. Test SQL `npx tsx be/database/tests/pharmacy-billing-guards.test.mts` đạt 10/10 ca: lô hạn xa, hết hạn trong ngày, hết hạn từ trước, cách ly, tồn thay đổi, bốn điều kiện chặn hóa đơn và ca hợp lệ cấp/hoàn tất/phát hành. Ca hợp lệ xác nhận có đúng một dòng thuốc trong hóa đơn. Các ca dùng fixture riêng trong transaction và rollback, không để lại khoản thu hoặc xuất kho mới. Không có migration mới trong đợt này.

**Phạm vi kiểm tra của đợt 8.** Đợt này xác minh bằng test mã, API và SQL. Kết quả kiểm tra giao diện FEFO và phát hành hóa đơn được ghi ở phần cập nhật đầu báo cáo.

## Tiến độ sửa ngày 30/11/2026 — đợt 7, khôi phục đối chiếu Thu ngân/Nhà thuốc

**QA-17 · P1 mới — mất cảnh báo sau tải lại hoặc sau giao dịch khác.** Qua rà mã, hai màn lưu khóa gửi lại trong sessionStorage nhưng chỉ giữ cảnh báo đang chờ trong state của component. Tải lại trang làm mất cảnh báo; xử lý thành công một giao dịch khác có thể xóa state cảnh báo dù khóa cũ vẫn tồn tại. Đã chuyển sang danh sách giao dịch chờ đọc từ bộ lưu khóa, cập nhật khi từng khóa được tạo, hoàn tất hoặc đối chiếu. Mỗi khoản thu, hoàn, nhập kho và cấp thuốc có ngữ cảnh tài khoản, chi nhánh, hóa đơn/đơn thuốc gốc riêng.

- Tải lại tab tự khôi phục danh sách và có nút mở đúng hồ sơ. Các giao dịch khác vẫn giữ cảnh báo khi một giao dịch hoàn tất; xóa từng khóa sau đối chiếu chỉ tác động khóa đó.
- Chỉ hiển thị giao dịch của tài khoản và phân hệ hiện tại. Chi nhánh không còn trong phạm vi được cấp quyền không cho mở đối chiếu hoặc bỏ khóa. Không lưu thêm tên người bệnh, số tiền, số lượng hay mã ngân hàng vào dữ liệu khôi phục; chỉ lưu ID ngữ cảnh cùng khóa/hash sẵn có.
- Khóa từ bản cũ chưa có ngữ cảnh được cảnh báo cần xác định hồ sơ gốc. Khi hồ sơ đã tải được từ API, gắn ngữ cảnh tương ứng mà giữ nguyên khóa và hash. Hoàn tiền cũ cần mở hóa đơn có dòng thanh toán gốc; cấp thuốc cũ cần mở đúng đơn có phiên cấp, kể cả phiên đã đóng.
- Đối chiếu gọi API mới cho workspace và hóa đơn/đơn thuốc gốc, không coi một query không chạy là đối chiếu thành công. Hủy các query đang tải trước đó. Nếu đổi tài khoản, chi nhánh, hồ sơ hoặc rời màn trong lúc tải, dữ liệu không được gắn vào cache hiện hành và không bật nút bắt đầu giao dịch mới. Việc bỏ khóa vẫn yêu cầu nhân viên xác nhận đã đối chiếu giao dịch thực tế.

**Kiểm chứng đợt 7.** Admin Web 99 test đạt, gồm 8 ca mới về khôi phục sau nạp lại module, phân tách tài khoản/phân hệ, nhiều giao dịch đồng thời, giữ khóa cũ, chặn đổi ngữ cảnh và cập nhật đăng ký theo dõi. Typecheck, lint và production build Admin đạt. Chrome sau khởi động lại môi trường: mở hóa đơn PAID `HD-20261129-000001-1`, tải lại Thu ngân vẫn giữ MAIN và không báo lỗi; mở đơn đã cấp `DT-20261130-000001-1` tại Nhà thuốc thành công. Không có cảnh báo giả khi phiên tab không có giao dịch chờ. Ca có khóa chờ và mất phản hồi được kiểm tra bằng test có kiểm soát; chưa giả lập mất phản hồi rồi tải lại trang trên Chrome trong đợt này.

Không ghi thêm giao dịch tiền/kho hoặc tạo hóa đơn, không có migration mới. Khôi phục áp dụng trong cùng phiên tab đang giữ sessionStorage; chưa bổ sung phục hồi sang thiết bị hoặc tab độc lập. Không tự gửi lại khoản tiền hoặc tự kết luận giao dịch chưa ghi chỉ từ một lần tải danh sách.

## Tiến độ sửa ngày 30/11/2026 — đợt 6, bảo vệ giao dịch tại quầy

| Mục | Thay đổi và kiểm chứng |
| --- | --- |
| QA-01 — nghiệm thu bộ lọc trước thu | Chrome đăng nhập receptionist.demo tại MAIN, phát/gọi số QA D0001 ngày 30/11, chọn hồ sơ QA có sẵn và Chụp X-quang đầu gối 180.000 đồng. Sau đối chiếu và xác nhận khoản thu, nút hoàn tất có hiệu lực. Áp dụng từ khóa không tồn tại đưa danh sách về 0, bỏ dịch vụ cũ và không còn nút hoàn tất/ô xác nhận thu. Chọn lại dịch vụ thì ô xác nhận chưa được chọn và nút hoàn tất bị khóa. Đổi nhóm, lọc phòng cũng bỏ lựa chọn; đổi phương thức thu bỏ xác nhận. |
| QA-15 — P1 mới, mất khóa sau retry lỗi 4xx | Phát hiện qua rà mã: lần gửi mất phản hồi có thể đã commit; lần retry gặp 401/403/422 không chứng minh lần trước chưa ghi. Helper giờ chỉ giải phóng khóa khi một intent mới bị từ chối chắc chắn; retry của giao dịch chưa rõ kết quả giữ nguyên khóa và chặn đổi payload đến khi đối chiếu. Không cho xóa khóa hoặc xác nhận đối chiếu lúc request còn chạy. Kết quả đối chiếu không áp dụng sang khóa giao dịch mới trong cùng màn. Test kiểm tra mất phản hồi → retry 400/401/403/404/422 → gửi lại đúng khóa, chặn đổi số lượng và không gửi request mới. |
| QA-16 — P1 mới, số tiền thay đổi sau xác nhận | Xác nhận tại Đăng ký khám và Thu tiền chỉ định được gắn với chi nhánh, đối tượng, người bệnh, dịch vụ, số tiền, phương thức và mã giao dịch. Dữ liệu tự tải lại có số tiền khác làm xác nhận cũ không còn hiệu lực. Web gửi expectedAmount; SQL so sánh số thực thu trong cùng transaction. Lệch số tiền trả 422/REGISTRATION_PRICE_CHANGED và rollback trọn giao dịch trước khi trả lỗi. Giao diện bỏ xác nhận và tải lại dữ liệu để đối chiếu lại. |

**Kiểm chứng SQL.** Đã áp dụng `20261130_reception_payment_amount_guard.sql` vào database local, cập nhật baseline, OpenAPI, client và hướng dẫn database. Bộ continuous-reception đạt 5/5 ca; service-prepayment-retry đạt 10/10 ca. Gồm giá xác nhận sai, xác nhận đúng, replay không thu thêm, replay sau hoàn tất dịch vụ và chặn đổi số tiền khi dùng lại khóa. Ca giá sai kiểm tra XACT_STATE=0 trước phần dọn fixture của test: thủ tục đã rollback toàn bộ, không chỉ nhờ caller dọn sau lỗi. Tất cả fixture SQL được rollback.

**Dữ liệu UI.** Ca “QA bộ lọc thu tiền 301126” chỉ dùng kiểm tra khóa nút và xác nhận, không bấm hoàn tất thu tiền. SQL xác nhận số có publicId `55D9A879-6FEC-F111-9798-387A0E5C4A9E` không có encounter. Chrome gặp lỗi điều khiển ở bước hộp thoại hủy; đã kết thúc số QA bằng thủ tục `sp_clinic_cancel_arrival` dưới actor receptionist.demo, trạng thái cuối CANCELLED, encounter_id NULL. Không ghi tiền hoặc xuất thuốc qua UI trong đợt này.

**Phạm vi kiểm chứng.** Admin Web 91 test và Clinic Service 129 test đạt. Build hai cổng, typecheck Admin/Clinic/User, lint Admin/Clinic và OpenAPI lint đạt. Mất phản hồi/4xx được mô phỏng có kiểm soát trong test helper; chưa tạo mất mạng sau commit trên Chrome. Caller cũ không gửi expectedAmount vẫn tương thích và chưa được bảo vệ bởi kiểm tra số tiền mới; hai form quầy đã gửi trường này. Database khác phải áp dụng migration trước API/web mới.

## Tiến độ sửa ngày 30/11/2026 — đợt 5, hai phần quan trọng

| Mục | Thay đổi và kết quả |
| --- | --- |
| QA-11 — phản hồi cũ khi duyệt liên kết | Danh sách dùng query riêng theo chi nhánh, trạng thái và trang. Khi đổi bộ lọc, dữ liệu của query cũ không được gắn sang bộ lọc mới. Sau duyệt/từ chối hoặc gặp xung đột phiên bản, làm mới query đang hiển thị và đánh dấu các query liên quan cần cập nhật. Chặn gửi quyết định lặp bằng khóa đồng bộ trong handler; không mở xử lý yêu cầu khác khi đang gửi. Giữ kiểm tra rowVersion tại API. |
| QA-12 — tồn đọng qua nhiều ngày | Bộ lọc quá giờ có Từ ngày/Đến ngày, mặc định 31 ngày gần nhất, có thể chọn khoảng cũ hơn. SQL lọc CONFIRMED đã hết giờ bằng thời gian server, vẫn kiểm tra quyền theo chi nhánh và chỉ lấy lịch của bác sĩ nếu là tài khoản bác sĩ. Thẻ hiện ngày và giờ để phân biệt các lịch khác ngày. Danh sách quá giờ tự tải lại mỗi 30 giây. |

**Kiểm chứng liên kết.** Ba test hồi quy chạy phản hồi bất đồng bộ: request của chi nhánh cũ hoàn thành sau khi đã đổi sang chi nhánh/trạng thái/trang mới không đè dữ liệu hiện hành; khi quyết định hoàn tất, query đang hiển thị được tải lại và query cũ được đánh dấu cần cập nhật. Nếu bộ lọc mới còn đang tải lần đầu, hủy kết quả trước quyết định và bắt đầu request mới sau quyết định, không nhận lại dữ liệu cũ. Chrome thử đổi nhanh chi nhánh MAIN → Cơ sở mẫu 1 → MAIN và trạng thái Đã từ chối → Đang chờ → Đã từ chối: cuối cùng hiển thị đúng 1 yêu cầu đã từ chối của MAIN. Ca trễ được tạo có kiểm soát trong test, chưa giả lập đường truyền chậm trên Chrome hoặc cấp thêm quyền liên kết thật trong đợt này.

**Kiểm chứng lịch tồn.** SQL và Chrome cùng trả đúng 26 lịch quá giờ từ 01/10 đến 31/10/2026 tại MAIN. SQL xác nhận doctor.demo chỉ thấy đúng 13 lịch của mình, tách đúng chi nhánh, patient.demo bị chặn, cách gọi cũ theo một ngày vẫn hoạt động. Khoảng dài hơn 31 ngày hoặc đảo đầu/cuối bị chặn tại API và SQL; Chrome hiển thị lỗi và không giữ danh sách cũ khi khoảng ngày không hợp lệ. Không tự chuyển lịch sang NO_SHOW và không sửa các lịch mẫu trong đợt này.

**Giới hạn có thông báo.** Mỗi truy vấn tối đa 31 ngày và 200 lịch phù hợp. SQL đọc tối đa 201 để API phát hiện vượt giới hạn, trả 422/APPOINTMENT_QUERY_TOO_BROAD kèm hướng dẫn thu hẹp khoảng ngày hoặc từ khóa, không âm thầm hiển thị một phần. Chưa bổ sung phân trang lịch hẹn. Test API xác nhận không trả danh sách bị cắt khi có 201 kết quả.

**Triển khai và kiểm tra mã.** Đã áp dụng `20261130_appointment_overdue_range.sql` trên database local, cập nhật baseline, hướng dẫn database và OpenAPI/client được sinh lại. Database khác cần chạy migration này trước khi triển khai API mới. Admin Web 71 test đạt; Clinic Service 124 test đạt, gồm 6 ca mới về khoảng ngày, bộ lọc và giới hạn kết quả. Typecheck toàn workspace, lint Admin/Clinic và OpenAPI lint đạt; production build Admin đạt. Test SQL: `npx tsx be/database/tests/appointment-overdue-range.test.mts`.

Các ca mất phản hồi sau giao dịch tiền/kho, nhiều người ghi đồng thời trên trình duyệt và phân công điều dưỡng/kỹ thuật viên chi tiết vẫn cần nghiệm thu riêng.

## Tiến độ sửa ngày 30/11/2026 — đợt 4, hai phần

| Mục | Thay đổi và kết quả |
| --- | --- |
| QA-14 — đã xác nhận nguyên nhân và sửa | Tái hiện trên Chrome: mở danh mục bác sĩ ở tab mới có phiên bệnh nhân, danh sách mắc ở “Đang tải bác sĩ…”, bấm cập nhật danh mục mới có dữ liệu. Nguyên nhân trong AuthProvider: xóa toàn bộ QueryClient khi khôi phục/đổi phiên làm hủy truy vấn công khai đang được component theo dõi. Thay bằng xóa các query ngoài namespace public-catalog; làm mới token cùng tài khoản không xóa cache đang dùng. Dữ liệu riêng của bệnh nhân vẫn bị xóa và request riêng đang chạy bị hủy khi đổi/thoát phiên. |
| QA-08 — nghiệm thu lại trong cùng tab đạt | Bổ sung hướng dẫn ngay cạnh số lượng: số tối đa, đơn vị, lượng còn trên đơn và tồn lô; chưa chọn đủ hoặc không còn lượng để cấp thì khóa nút Cấp thuốc. Trên Chrome, pharmacist.demo mở đơn QA chỉ kê 1 Viên, chọn lô D26-LOT-11, nhập 2 và gửi: trình duyệt chặn do max=1, không xuất hiện giao dịch chưa rõ kết quả. Sửa thành 1 trong cùng tab: cấp thành công, hoàn tất phiên thành công. |

**Kiểm chứng trang công khai.** Sau sửa, tải lại trực tiếp chi tiết bác sĩ Bác sĩ Trần An, chi nhánh Cơ sở mẫu 1, Chuyên khoa mẫu 1 và Dịch vụ khám mẫu 1 đều hiện nội dung mà không cần bấm thử lại. Trang dịch vụ tiếp tục tải được sau đăng xuất và tải lại khi không có phiên. Hai test hồi quy User Web xác nhận truy vấn công khai đang tải hoàn thành sau dọn phiên, đồng thời dữ liệu hồ sơ cũ bị xóa và request riêng bị hủy.

**Đối chiếu cấp thuốc.** Ca QA riêng `QA-RX-RETRY-20261130`, đơn `DT-20261130-000001-1`, phiên `CP-20261130-000001-1`. SQL xác nhận đơn DISPENSED, phiên COMPLETED, đúng 1 dòng cấp số lượng 1 và 1 bút toán ledger -1; tồn lô D26-LOT-11 từ 139 về 138, giao diện báo balance khớp ledger. Dữ liệu mẫu được giữ lại để truy vết. Lượt QA đã hoàn tất bằng thủ tục nghiệp vụ, dùng nhãn QA_TEST rõ là mô phỏng, không chiếm lượt IN_PROGRESS của bác sĩ. Không phát hành hóa đơn hoặc ghi nhận tiền trong đợt này. Script chuẩn bị/đóng ca: `be/database/seeds/qa-pharmacy-retry-20261130.sql`; chạy lại không sinh đơn trùng.

**Kiểm tra mã.** User Web 2/2 và Admin Web 68/68 test đạt; production build, typecheck trong build và lint hai cổng đạt. Trường hợp mất phản hồi sau khi đã ghi kho vẫn giữ khóa để gửi lại/đối chiếu như thiết kế trước; đợt này chưa giả lập mất phản hồi trên Chrome. Các mục còn chờ khác ở đợt 3 vẫn giữ nguyên phạm vi nghiệm thu.

## Tiến độ sửa ngày 30/11/2026 — đợt 3

| Mục | Thay đổi | Kết quả kiểm chứng |
| --- | --- | --- |
| QA-10 | Dùng chung lựa chọn chi nhánh tại 13 bộ chọn trong các phân hệ admin. Lưu theo tài khoản trong phiên tab, kiểm tra lại với danh sách chi nhánh được phép của từng màn. Liên kết có `branchId` được ưu tiên; chi nhánh không còn được phép sẽ chuyển về giá trị hợp lệ. | Chrome chọn Phòng khám chính tại Dashboard rồi qua Lịch hẹn, Tiếp nhận, Ca và khung giờ, Bệnh nhân, Liên kết hồ sơ, Nhà thuốc, Thu ngân, Nhân sự, Danh mục, Báo cáo và Nhật ký: đều giữ đúng lựa chọn. Đổi sang Cơ sở mẫu 1 rồi tải lại Báo cáo vẫn giữ đúng; mở liên kết Báo cáo có branchId MAIN chuyển về Phòng khám chính. Test xác nhận phạm vi cho phép, tài khoản độc lập và vẫn hoạt động khi trình duyệt chặn storage. |
| QA-12 | Lịch CONFIRMED đã hết giờ được ghi rõ “Quá giờ · chờ đối soát”. Admin có bộ lọc riêng trong ngày đang xem. Cổng bệnh nhân chuyển lịch này sang Lịch sử và ẩn thao tác tự đổi/hủy sau giờ. Nhãn được tính lại mỗi 30 giây. | Chrome admin lọc ngày 19/10/2026 tại MAIN thấy đúng 2 lịch chờ đối soát và vẫn có thao tác Không đến cho lễ tân. Patient Web của patient.demo có 0 lịch sắp tới, 18 lịch trong lịch sử; các lịch CONFIRMED cũ hiện nhãn mới. Không tự đổi trạng thái database thành NO_SHOW; nhân viên vẫn phải đối soát thực tế. |
| QA-13 | Nhật ký hiển thị giờ theo múi giờ chi nhánh, giữ UTC gốc trong thuộc tính datetime và tooltip để truy vết. Chuẩn hóa thêm số lượng tại dòng chỉ định, phiếu hóa đơn và tồn lô nhà thuốc theo định dạng tiếng Việt. | Chrome đối chiếu bản ghi `2026-11-30T03:06:49.844Z` hiển thị `10:06:49 30/11/26` tại MAIN, khớp UTC+7. Build và lint hai cổng đạt. Phạm vi sửa giờ của đợt này là Nhật ký; chưa tuyên bố chuẩn hóa mọi vị trí ngày giờ trong toàn hệ thống. |

**Quy ước chi nhánh.** Lựa chọn được nhớ trong phiên tab và tách theo tài khoản, không đồng bộ sang tab hoặc thiết bị khác. Màn Nhân sự của quản trị toàn cục vẫn cho xem tất cả chi nhánh; lựa chọn “tất cả” chỉ áp dụng ở màn đó. Không thay đổi phạm vi phân quyền API. Workspace điều dưỡng/kỹ thuật viên tiếp tục dùng chi nhánh công tác chính như đợt 2.

**Kiểm chứng đợt 3.** Admin Web 68/68 test đạt; production build và lint Admin/User đạt. Chrome kiểm tra điều hướng qua 12 màn có bộ chọn, tải lại trang, liên kết chi nhánh, danh sách lịch quá giờ ở cả hai cổng và đối chiếu giờ nhật ký. Không phát sinh thêm giao dịch tiền hoặc thay đổi trạng thái lịch trong đợt này. Không có migration mới.

**Còn cần nghiệm thu.** QA-14 về mở trực tiếp trang chi tiết công khai; thử mất mạng/nhiều người ghi đồng thời; chạy lại các bước thu/cấp đã đánh dấu chờ UI ở đợt 1; rà các vị trí ngày giờ ngoài Nhật ký. Bộ lọc lịch quá giờ hiện theo ngày được chọn, chưa phải danh sách tồn đọng xuyên nhiều ngày. Việc hợp nhất danh mục dịch vụ và phân công chi tiết cần quyết định nghiệp vụ riêng.

## Tiến độ sửa ngày 30/11/2026 — đợt 2

| Mục | Thay đổi | Kết quả kiểm chứng |
| --- | --- | --- |
| QA-02 | Thêm màn Chăm sóc & sinh hiệu cho điều dưỡng có quyền lâm sàng, lấy các lượt WAITING/IN_PROGRESS tại chi nhánh công tác đang hoạt động. Hiện mã hồ sơ, ngày sinh, số gọi, phòng, lịch sử đo và form ghi các chỉ số. | Chrome đăng nhập nurse.demo, ghi mạch 74 với ghi chú QA cho lượt LK-20261129-000001-1 và đọc lại thành công. SQL xác nhận đúng một lần đo này. Test SQL xác nhận điều dưỡng không chốt được kết quả kỹ thuật. |
| QA-03 | Thêm màn Chỉ định & trả kết quả cho LAB_TECH. Chỉ trả công việc LAB/IMAGING/PROCEDURE còn mở trong lượt IN_PROGRESS tại chi nhánh công tác. Dùng lại biểu mẫu kết quả có cấu trúc và endpoint chốt kết quả hiện có. | Chrome đăng nhập lab.demo, mở chỉ định Công thức máu toàn phần và thấy form kết quả. Test SQL thực hiện chốt kết quả trên dữ liệu QA trong transaction rollback, xác nhận chỉ định rời hàng chờ. Test cũng chặn kỹ thuật viên ghi sinh hiệu. |
| QA-09 | API hóa đơn bổ sung khoản thu trước chưa phân bổ và số dự kiến còn thu. Tổng hợp cả tiền đăng ký và thu chỉ định, trừ hoàn đăng ký đã thành công. Giao diện và phiếu tạm tính hiển thị riêng hai số này. Phát hành tiếp tục dùng cơ chế đối trừ hiện có. | Test SQL xác nhận 183.000 đồng tổng chi phí, 180.000 đồng thu trước cho ra 3.000 đồng dự kiến còn thu. Tiền thu trước đã phân bổ được loại khỏi dự kiến, thu trước vượt chi phí cho số còn thu 0 và giao diện có cảnh báo. Test in phiếu xác nhận dòng thu trước và số dự kiến. |

**Phạm vi phân công.** Hàng công việc dùng chi nhánh công tác chính, nhân viên và tài khoản đang hoạt động, vai trò phù hợp và permission ENCOUNTERS_CLINICAL. Cách lấy hàng chờ này theo phạm vi mà các thủ tục ghi sinh hiệu/chốt kết quả hiện có đã cho phép. SQL kiểm tra lại quyền và trạng thái lúc ghi. Chưa bổ sung phân công từng điều dưỡng vào từng lượt hoặc từng kỹ thuật viên vào từng máy/phòng trong đợt này.

**Database.** Đã áp dụng hai migration `20261130_draft_invoice_prepayment.sql` và `20261130_clinical_care_workspace.sql` vào database local, đồng thời cập nhật baseline. Các database khác cần áp dụng hai migration trước khi chạy mã mới. Bộ fixture SQL kiểm thử đã rollback, không còn tài khoản care-* sau khi chạy. Lần đo qua Chrome được lưu trên ca mô phỏng D0001 để kiểm chứng thực tế. Chỉ định cũ mở trên UI được dùng để kiểm tra biểu mẫu, kết quả chốt thử dùng fixture riêng.

**Kiểm chứng đợt 2.** Admin Web 64 test đạt, Clinic Service 118 test đạt. Test SQL `npx tsx be/database/tests/clinical-care.test.mts` và biến thể `lab-vitals` đạt, gồm phạm vi chi nhánh, ranh giới vai trò, ghi sinh hiệu, chốt kết quả và dự kiến đối trừ. API thật qua Gateway trả 200 đúng vai trò cho điều dưỡng/kỹ thuật viên, lễ tân nhận 403 khi gọi workspace lâm sàng này. Typecheck, lint, OpenAPI lint và build web đạt. Phần tiền nháp được kiểm tra API/SQL và mô hình phiếu in, chưa in giấy hoặc thực hiện thêm giao dịch tiền trên Chrome trong đợt 2.

QA-10, QA-12 và phần giờ/đơn vị còn lại của QA-13 tiếp tục mở. Các ca mất mạng, nhiều người ghi cùng lúc và phân công chi tiết cần nghiệm thu tiếp.

## Tiến độ sửa ngày 30/11/2026 — đợt 1

| Mục | Tiến độ | Thay đổi và kiểm chứng |
| --- | --- | --- |
| QA-01 | Đã sửa mã, chờ chạy lại toàn luồng thu | Áp dụng tìm kiếm, đổi nhóm hoặc lọc phòng sẽ bỏ lựa chọn dịch vụ cũ và xóa xác nhận đã nhận tiền. Hiện mã dịch vụ đang chọn và nút bỏ chọn. Quyết định triển khai trong đợt này yêu cầu chọn lại dịch vụ sau khi áp dụng bộ lọc. |
| QA-04 | Đã sửa, test đạt | Tìm đủ từ trong cùng tên, mã hoặc nhóm. Ca “kham da khoa” không còn ghép tên Khám Da liễu với nhóm Khám chuyên khoa. Giữ tìm không dấu và đảo thứ tự từ. |
| QA-05 | Đã sửa, Chrome đạt | Nút công việc dùng kiểu secondary. Đã đọc computed style trên Chrome, tab chưa chọn có nền sáng, tab được chọn có chữ trắng trên nền xanh, không bị gradient toàn cục đè. |
| QA-06 | Đã sửa, test và Chrome đạt | Client gửi định danh cổng trên các request Auth. Auth dùng cookie riêng cho Admin và Patient, giữ cookie cũ cho caller chưa chọn cổng. Cookie của cổng mới không lấy phiên từ cookie cũ. Chrome xác nhận Admin và bệnh nhân tải lại vẫn đúng danh tính, đăng xuất bệnh nhân không mất phiên Admin. Phiên cũ cần đăng nhập lại khi chuyển sang bản dùng cookie riêng. |
| QA-07 | Đã sửa nhãn, chờ nghiệm thu danh mục | Hai cổng đặt lịch hiện thêm mã và thời lượng bên cạnh tên, giá. Bộ chọn tiếp nhận cũng hiện mã. Hai mã dịch vụ hiện có vẫn cần quản trị nghiệp vụ đối chiếu trước khi hợp nhất dữ liệu. |
| QA-08 | Đã sửa luồng số lượng, chờ thử lại cấp trên UI | Ô số lượng giới hạn theo số còn kê và tồn lô. Handler kiểm tra lại trước khi tạo khóa giao dịch. SQL báo vượt dòng kê trả mã PHARMACY_QUANTITY_EXCEEDED/422, cho phép sửa dữ liệu và gửi lại. Test API đạt, các test giữ khóa khi mất phản hồi/409 vẫn đạt. |
| QA-09 | Xử lý một phần | Nháp đổi nhãn số dư thành “Chưa đối trừ thu trước” và giải thích khoản thu tại tiếp nhận được đối trừ khi phát hành. Cần bổ sung dữ liệu khoản thu trước vào API nháp và bản in để hiện số dự kiến còn thu. |
| QA-11 | Đã sửa mã, chờ kiểm thử mạng chậm | Sau quyết định, tải danh sách theo chi nhánh, trạng thái và trang hiện hành, giữ cơ chế bỏ phản hồi cũ theo số thứ tự request. |
| QA-13 | Xử lý một phần | Tồn lô FEFO và số lượng dòng hóa đơn dùng định dạng số tiếng Việt. Giờ nhật ký và các vị trí hiển thị số khác còn cần rà tiếp. |
| QA-02, QA-03, QA-10, QA-12 | Còn mở | Chưa triển khai luồng điều dưỡng, kỹ thuật viên, chi nhánh dùng chung và lịch quá giờ trong đợt này. |
| QA-14 | Cần xác minh | Chưa kết luận nguyên nhân tải trang chi tiết trực tiếp. |

**Kiểm chứng đợt 1.** Auth 37 test đạt, Admin Web 63 test đạt, Clinic Service 116 test đạt trước khi bổ sung ca vượt số lượng. Sau bổ sung, chạy lại riêng pharmacy-core có 9/9 test đạt. Typecheck toàn workspace đạt, lint bốn phần Auth/Clinic/Admin/User đạt không cảnh báo, production build hai cổng web đạt. Đã khởi động lại môi trường development và kiểm chứng phiên cùng trình duyệt, đăng xuất từng cổng, màu tab Tiếp nhận trên Chrome. Các bước thu/cấp được đánh dấu chờ UI ở bảng trên cần kiểm thử lại trước khi nghiệm thu đầy đủ.

## Kết quả cập nhật sau hai lượt kiểm thử

- Đã thao tác với **13/13 mục trong menu Admin** và đăng nhập đủ **9 vai trò**. Mức kiểm thử theo từng mục, gồm các thao tác đã ghi dữ liệu và các nhánh còn chờ, nằm trong [ma trận lượt 2](#lượt-2--ma-trận-13-màn-admin).
- Đã đi hết ca mẫu **H0001** từ đặt online, check-in, thu trước, khám, ký và công bố đến cấp thuốc, phát hành hóa đơn và ghi thu phần còn lại. User Web chỉ thấy hồ sơ sau công bố và hiển thị dấu SHA-256 khớp. SQL xác nhận hóa đơn **183.000 đồng** đã thanh toán đủ, trong đó **180.000 đồng** đã thu tại quầy.
- Ghi nhận **13 vấn đề**, gồm **7 P1** và **6 P2**, cùng **1 hiện tượng cần xác minh thêm** khi mở link chi tiết công khai trực tiếp. Xem [các phát hiện lượt 2](#lượt-2--lỗi-và-thiếu-sót-phát-hiện-thêm) và [đề xuất triển khai](#thứ-tự-sửa-và-tiêu-chí-nghiệm-thu).
- Lần chạy dùng hồ sơ mẫu và các giao dịch mô phỏng trên SQL Server local. Đã kiểm tra trình duyệt ở kích thước cửa sổ desktop thu hẹp. Mobile native, gửi OTP thực tế, đổi mật khẩu, replay tác vụ nền, hoàn tiền và một số nhánh quản trị có hậu quả lâu dài còn chờ kiểm thử riêng.

## Lượt 1 — Kết quả tại thời điểm kết thúc

Chạy trực tiếp Admin Web và User Web qua Gateway, Clinic Service, Auth Service và SQL Server local. Đã đăng nhập **9 vai trò** và đi hết luồng **Admin tạo ca → bác sĩ xác nhận → Admin công bố, sinh slot → bệnh nhân giữ chỗ → lễ tân xác nhận, phát số, check-in và ghi nhận phí**. Luồng khách đến trực tiếp đã đến bước gọi vào phòng.

**5 phát hiện cần xử lý**, gồm 3 mục P1 ảnh hưởng thao tác nghiệp vụ và 2 mục P2 ảnh hưởng khả năng tìm kiếm, đọc giao diện. Luồng online dừng ở hàng chờ vào phòng sau khi đã ghi nhận phí. Công cụ điều khiển Chrome dừng khi không xác minh được URL hiện tại, nên các bước lâm sàng và tài chính tiếp theo chưa có kết quả kiểm thử giao diện.

- Ngày nghiệp vụ **29/11/2026**, múi giờ Việt Nam, chi nhánh **Phòng khám chính (`MAIN`)**.
- Môi trường `development`, SQL Server `PrivateClinicManagement`. Dùng tài khoản và hồ sơ mẫu có sẵn trong database. Các thao tác ghi đi qua ứng dụng và lưu thành bản ghi thật. Hai khoản tiền mặt là giao dịch mô phỏng tại máy local.
- Khởi động bằng `npm run dev`. Gateway readiness trả HTTP 200, Auth và Clinic đều sẵn sàng. Hai cổng đã mở trong nhóm **Demo phòng khám** của Chrome. [Admin Web](http://localhost:5173/) · [User Web](http://localhost:5174/)

## Lỗi và thiếu sót

### QA-01 · P1 · Dịch vụ biến mất khỏi kết quả tìm nhưng quầy vẫn cho thu theo lựa chọn cũ

**Tái hiện.** Lễ tân mở **Tiếp nhận → Đăng ký khám → Đến trực tiếp**. Ở phiếu đang làm, chọn hồ sơ, xác nhận đã đối chiếu, tìm `dau goi` và chọn **Chụp X-quang đầu gối**. Đổi ô tìm sang `QA-KHONG-TON-TAI-20261129` rồi bấm **Tìm kiếm dịch vụ**. Đánh dấu đã nhận tiền.

**Thực tế.** Màn hình báo **0 dịch vụ phù hợp** và giữ dòng **Đang chọn: Chụp X-quang đầu gối**. Thẻ dịch vụ biến mất khỏi danh sách, nhưng Phòng X-quang, phí 180.000 đồng và nút **Hoàn tất & in phiếu khám** còn hiệu lực. Đã kiểm tra trạng thái nút ở bước này. Giao dịch mẫu được thực hiện sau khi tìm lại đúng dịch vụ và đưa thẻ trở lại danh sách.

**Mong đợi.** Đặt lựa chọn hiện tại ở khu vực cố định, kèm mã, giá và nút bỏ chọn. Nếu bộ lọc che lựa chọn hiện tại, hiển thị rõ dịch vụ chuẩn bị thu và yêu cầu xác nhận lại trước khi gửi. Kiểm tra cả khi đổi từ khóa, nhóm và bộ lọc phòng đang nhận bệnh.

Tham chiếu [bộ chọn dịch vụ](fe/admin-web/src/features/reception/service-picker.tsx) và [xác nhận phí tại quầy](fe/admin-web/src/features/reception/registration-desk.tsx).

### QA-02 · P1 · Điều dưỡng có hàng chờ nhưng thiếu thao tác ghi sinh hiệu

**Tái hiện.** Đăng nhập `nurse.demo`. Vào **Tiếp nhận → Hàng chờ khám**, mở danh sách **Đã gọi** có số D0001. Kiểm tra menu và mở trực tiếp đường dẫn `/clinical`.

**Thực tế.** Điều dưỡng nhìn thấy số D0001 và các thao tác điều phối. Màn hình không có thao tác ghi sinh hiệu, menu không có mục lâm sàng và `/clinical` hiện **Chưa có quyền mở phân hệ này**.

**Mong đợi.** Điều dưỡng tìm được lượt thuộc phạm vi chăm sóc, thêm các lần đo sinh hiệu và xem lại lịch sử đo trước hoặc trong lúc khám. Phân quyền phần đo riêng với chẩn đoán, kê đơn, ký và công bố. Kiểm tra chi nhánh và phạm vi phân công ở cả giao diện lẫn API.

Đối chiếu yêu cầu **CLI-03** trong [kế hoạch dự án](PROJECT_PLAN.md) và [điều kiện truy cập Admin Web](fe/admin-web/src/features/auth/admin-access.ts).

### QA-03 · P1 · Kỹ thuật viên xét nghiệm thiếu nơi nhận và trả kết quả chỉ định

**Tái hiện.** Đăng nhập `lab.demo` với vai trò `LAB_TECH`. Kiểm tra menu phân hệ và mở `/clinical`.

**Thực tế.** Menu nghiệp vụ chỉ có **Bảng điều hành**. Không có danh sách chỉ định, nơi mở phiếu hay màn nhập kết quả. Đường dẫn `/clinical` hiện **Chưa có quyền mở phân hệ này**.

**Mong đợi.** Kỹ thuật viên thấy danh sách chỉ định được giao, nhận chỉ định, cập nhật tiến độ, nhập và chốt kết quả theo biểu mẫu. Bác sĩ nhận được trạng thái và kết quả trên cùng chỉ định. Kiểm tra quyền theo chi nhánh, phạm vi phân công và loại dịch vụ.

Đối chiếu yêu cầu **CLI-07**, **CLI-08** và luồng **10.5** trong [kế hoạch dự án](PROJECT_PLAN.md).

### QA-04 · P2 · Tìm tên dịch vụ có thể trả về dịch vụ khác do trộn từ khóa

**Tái hiện.** Trong bộ chọn ở quầy khách trực tiếp, bật **Chỉ hiện dịch vụ có phòng đang nhận bệnh** và tìm `kham da khoa`.

**Thực tế.** Danh sách báo một kết quả và hiện **Khám Da liễu**. Cách lọc hiện tại ghép tên, mã, nhóm thành một chuỗi rồi tìm từng từ, nên từ «khoa» ở nhóm **Khám chuyên khoa** có thể ghép với «Khám Da» trong tên dịch vụ. Việc **Khám đa khoa** vắng mặt trong danh sách đã lọc còn phụ thuộc cấu hình phòng.

**Mong đợi.** Ưu tiên cụm tên đã chuẩn hóa và mã khớp. Với tìm theo tên, tránh coi các từ rải qua nhiều trường là tên khớp. Khi dịch vụ có tên khớp bị ẩn bởi điều kiện phòng, hiển thị lý do hoặc hướng dẫn mở rộng bộ lọc.

Tham chiếu [logic tìm dịch vụ](fe/admin-web/src/features/reception/service-search.ts).

### QA-05 · P2 · Nhãn hai tab chưa chọn ở Tiếp nhận khó đọc trên Chrome

**Tái hiện.** Mở **Tiếp nhận**, chọn **Hàng chờ khám**. Quan sát **Đăng ký khám** và **Thu tiền chỉ định**. Ghi nhận ở vùng nhìn rộng 851 px trên Chrome.

**Thực tế.** Hai nút chưa chọn dùng chữ xanh đậm `rgb(49, 92, 86)` trên nền chuyển sắc xanh. Độ tương phản tính tại hai đầu nền khoảng **1,23–1,85:1**. Chrome áp dụng nền gradient toàn cục dù kiểu nút chưa chọn đặt màu nền sáng.

**Mong đợi.** Nhãn đọc rõ ở các trạng thái mặc định, được chọn, rê chuột và focus bằng bàn phím. Giữ phân biệt trạng thái qua nền, viền và thuộc tính `aria-pressed`.

Tham chiếu [CSS của Admin Web](fe/admin-web/src/App.css).

## Lượt 1 — Ma trận vai trò

| Vai trò | Đã thao tác trực tiếp | Kết quả |
| --- | --- | --- |
| Admin · `admin.demo` | Mở bảng điều hành, Nhân sự, Báo cáo, Nhật ký vận hành và Xử lý nền. Tạo đề xuất, công bố ca, sinh slot. | Ca mẫu 19:00–21:00 đã công bố, sinh 2 slot. Dữ liệu chi tiết của các màn quản trị khác chưa được kiểm thử đầy đủ. |
| Quản lý · `manager.demo` | Mở Báo cáo điều hành và bộ lọc chi nhánh. | Vai trò và phạm vi Phòng khám chính hiển thị. Báo cáo vận hành và doanh thu có khu vực riêng. Chưa kiểm tra xuất CSV. |
| Lễ tân · `receptionist.demo` | Tra hồ sơ, tìm dịch vụ không dấu, xác nhận lịch online, phát số D/H, gọi tại quầy, hoàn tất đăng ký, mở xem trước phiếu H0001, gọi D0001 vào phòng. | Hai ca và hai khoản thu đã lưu trong SQL. Ghi nhận QA-01, QA-04, QA-05. Màn Thu tiền chỉ định tải được và chưa có phiếu chờ thu lúc kiểm tra. |
| Bác sĩ · `d26.doctor.08` | Mở **Khám bệnh** và **Lịch của tôi**, từ chối đề xuất thử đầu, xác nhận ca X-quang đúng, kiểm tra bị chặn khi mở màn lễ tân. | Ca đúng chuyển **Đã xác nhận, chờ Admin công bố**. Chưa thực hiện bắt đầu khám, chẩn đoán, ký hoặc công bố kết quả cho H0001. |
| Điều dưỡng · `nurse.demo` | Mở tiếp nhận và hàng chờ có D0001, thử truy cập `/clinical`. | Xem và điều phối được hàng chờ. Thiếu luồng sinh hiệu, QA-02. |
| Kỹ thuật viên · `lab.demo` | Đăng nhập, kiểm tra menu, thử truy cập `/clinical`. | Thiếu luồng xử lý chỉ định và kết quả, QA-03. |
| Dược sĩ · `pharmacist.demo` | Mở Nhà thuốc, kiểm tra danh sách đơn có dữ liệu và các mục Nhập kho, Đối soát ledger. | Màn hình tải được. Chưa nhập kho, cấp thuốc hoặc đảo cấp. |
| Thu ngân · `cashier.demo` | Mở Thu ngân và một hóa đơn nháp mẫu. | Đọc được hóa đơn, khoản thu và các hành động. Chưa phát hành, đối trừ, thu thêm hoặc hoàn tiền. |
| Bệnh nhân · `patient.demo` | Đăng nhập User Web, tìm slot, giữ lịch 19:00, tải lại sau lễ tân xác nhận, mở trang Kết quả. | Bệnh nhân thấy cùng mã lịch và chuyển từ **Chờ xác nhận** sang **Đã xác nhận**. Chưa kiểm tra hồ sơ mới công bố, đổi hoặc hủy lịch. |

Đã mở trang chủ User Web ở trạng thái khách và thấy danh mục công khai, trong đó có 4 chi nhánh. Phạm vi lần này là web. Đăng ký OTP, khôi phục mật khẩu, liên kết/gộp hồ sơ, replay tác vụ nền, lỗi mạng khi gửi lại giao dịch và tranh chấp hai quầy còn chờ kiểm thử.

## Lượt 1 — Dữ liệu đã bàn giao sang lượt 2

| Dữ liệu | Trạng thái lúc kết thúc |
| --- | --- |
| Ca của `d26.doctor.08` tại **Phòng X-quang ngực**, 19:00–21:00 ngày 29/11 | `PUBLISHED`, có 2 slot, mỗi slot 60 phút. Đề xuất thử đầu được bác sĩ từ chối, có 0 slot. |
| Lịch online `LH-20261129-000001-1` · số **H0001** · lượt `LK-20261129-000002-1` | Lịch `CHECKED_IN`, hồ sơ quầy `REGISTERED`, hàng chờ phòng `WAITING`. Có đúng một khoản thu 180.000 đồng `CASH/SUCCEEDED`, chưa áp vào hóa đơn. |
| Walk-in **D0001** · lượt `LK-20261129-000001-1` | Hồ sơ quầy `REGISTERED`, hàng chờ phòng `CALLED`. Có đúng một khoản thu 180.000 đồng `CASH/SUCCEEDED`, chưa áp vào hóa đơn. |

Đối chiếu bằng truy vấn đọc các bảng lịch, lượt khám, hàng đợi và khoản thu sau khi Chrome dừng. Các ca, phiếu và khoản thu mẫu được giữ lại để demo. Đã xem bản in thử của phiếu chờ H0001 trong Chrome, chưa gửi lệnh in giấy.

## Lượt 2 — Ma trận 13 màn Admin

**Bối cảnh.** Chrome, `admin.demo`, Phòng khám chính (`MAIN`), ngày 29/11/2026. Kiểm tra theo dữ liệu đầu vào, thao tác, trạng thái đầu ra và màn tiếp nhận dữ liệu tiếp theo.

| Màn | Luồng đã chạy và kết quả | Đề xuất tối ưu và phạm vi còn lại |
| --- | --- | --- |
| **Bảng điều hành** | Đổi sang Phòng khám chính. Các khối vận hành đổi theo cơ sở. Sau ghi thu, báo cáo ngày có 2 lịch hẹn, 2 lượt đến, 1 hoàn tất. | Giữ chi nhánh/ngày khi mở phân hệ từ dashboard. Cho nhấp chỉ số để mở đúng danh sách và bộ lọc tương ứng. Ghi rõ nguồn, giờ cập nhật và tên chỉ số. QA-10, QA-13. |
| **Lịch hẹn** | Tìm lịch online đã check-in. Dùng hồ sơ QA vừa tạo để đặt slot 20:00 tại quầy. App báo thành công, SQL xác nhận `COUNTER/CONFIRMED`. | Phân biệt các mã dịch vụ cùng tên ngay trong danh sách. Thẻ đặt thành công nên có nút mở tiếp nhận khi vào cửa sổ check-in. Hiện riêng lịch quá giờ chưa đối soát. Chưa thử đổi lịch, hủy và hai người đặt cùng slot. QA-07, QA-12. |
| **Tiếp nhận** | Thấy D0001 và H0001 ở hàng chờ, Admin gọi H0001 vào phòng. Bảng gọi số hiển thị số và phòng, không hiện tên bệnh nhân trong ca kiểm tra. | Giữ một tóm tắt số, hồ sơ, dịch vụ, phòng, giá và hành động tiếp theo. Tách rõ số đến quầy với số vào phòng. Sau thu, hiển thị mã khoản thu và thao tác in lại từ cùng hàng. Chưa thử hoàn khoản thu/hủy ca. QA-01, QA-04, QA-05. |
| **Ca và khung giờ** | Đã chạy tạo đề xuất, bác sĩ xác nhận, Admin công bố, sinh 2 slot. Lịch trực và link xem lịch hẹn giữ đúng ngày và chi nhánh. Cả hai slot đã được đặt qua hai kênh. | Đưa 3 trạng thái đề xuất, xác nhận và công bố lên từng thẻ. Hiện số slot dự kiến, trùng lịch nếu có và các slot đã sinh sau công bố. Chưa duyệt báo bận hoặc sửa ca đang có lịch. |
| **Bệnh nhân** | Tra hồ sơ mẫu bằng mã. Xem trước gộp 2 hồ sơ khác và thấy cảnh báo không khớp ngày sinh, giới tính hoặc định danh. Tạo hồ sơ QA, sửa tỉnh/thành, dùng hồ sơ ngay ở Lịch hẹn. Đọc được liên hệ khẩn cấp vừa lưu từ User Web. | Làm nổi bật phạm vi chi nhánh, dữ liệu đối chiếu và lý do không thể gộp. Cho xem các khác biệt theo từng trường ngay ở màn xem trước. Chưa thực hiện gộp thật hoặc kiểm tra hai người sửa đồng thời. |
| **Liên kết hồ sơ** | User Web gửi yêu cầu cho mã mẫu mới. Admin tìm được ở `MAIN`, thử thiếu căn cứ và bị chặn, lưu lý do từ chối. User Web sau tải lại hiện **Đã từ chối** cùng phản hồi. SQL lưu một yêu cầu `REJECTED`. | Sau thao tác, giữ thẻ vừa xử lý một nhịp với trạng thái mới, tự cập nhật số lượng các bộ lọc. Cho so sánh đối chiếu theo từng trường và chỉ thu thông tin cần thiết. Chưa cấp quyền liên kết thực tế. QA-11. |
| **Nhà thuốc** | Admin mở đơn mẫu đã hết hạn và không thấy form cấp. Ca H0001 được bác sĩ mở Nhà thuốc bằng link có sẵn mã lượt, phát hành đơn. Dược sĩ thử số lượng vượt, sau đó cấp đúng 1 đơn vị, hoàn tất phiên. Đối soát báo balance khớp ledger. | Hiện số còn được cấp, tồn có thể cấp và đơn vị ngay cạnh ô số lượng. Chọn lô FEFO đề xuất và giải thích khi không đủ tồn. Cần xác nhận lại nhánh đối chiếu giao dịch ngay trong cùng tab. Chưa thử nhập lô, đảo cấp và hoàn kho. QA-08, QA-13. |
| **Thu ngân** | Admin mở hóa đơn nháp mẫu và thấy phát hành đang bị chặn. Với H0001, thu ngân tạo nháp, đồng bộ dịch vụ và thuốc, phát hành, đối trừ 180.000 đồng rồi ghi thu 3.000 đồng. Hóa đơn `PAID`. Đã mở lời nhắc hoàn tiền và thoát, không ghi hoàn. | Hiện khoản thu trước ở bản nháp, tách tổng tiền, số đã thu trước và số còn thu dự kiến. Dùng form hoàn tiền có số chứng từ, khoản gốc, số có thể hoàn, lý do và xác nhận. Chưa chạy hoàn tiền thực tế, VOID, bảo hiểm và thanh toán điện tử. QA-09. |
| **Nhân sự** | Tìm `DEMO-LAB`, mở đúng hồ sơ. Kiểm tra form thêm nhân viên, chi nhánh và loại nhân viên. | Chia rõ hồ sơ chuyên môn, tài khoản, vai trò theo chi nhánh và lịch sử. Dùng nhãn tiếng Việt cho trạng thái. Sau khi chọn loại nhân viên, cho xem các công việc thực tế mà vai trò sẽ có. Chưa tạo tài khoản, khóa hoặc gán quyền. |
| **Danh mục** | Tạo phòng QA sức chứa 2. Trường sức chứa đánh dấu giá trị 0 không hợp lệ. Sửa thành 3 và tạm ngừng; SQL xác nhận. Mở bảng giá/schema. Tìm thấy 2 mã X-quang cùng tên và giá, khác thời lượng. | Tách cấu hình dịch vụ, giá hiệu lực và quan hệ dịch vụ–phòng–người thực hiện. Kiểm tra dịch vụ có thể đặt hoặc tiếp nhận trước khi công bố. Hiện cảnh báo trùng tên hiển thị trong cùng chi nhánh. Chưa đổi giá/schema đang phục vụ hoặc ghi cấu hình tổ chức. QA-07. |
| **Báo cáo** | Lọc `MAIN` và đúng ngày. CSV vận hành đã tải xuống, đọc được tiêu đề và mã chi nhánh. Thu ròng từ 360.000 lên 363.000 đồng sau khoản thu mẫu 3.000 đồng. | Ghi riêng doanh thu theo hóa đơn, tiền đã thu tại quầy và thu ròng. Ghi bộ lọc, giờ xuất, múi giờ trong file. Từ chỉ số thiếu dữ liệu, cho đi tới nguồn cần đối soát. Chưa kiểm tra nội dung CSV doanh thu/tồn kho. |
| **Nhật ký vận hành** | Lọc hoạt động **Gọi số** tại `MAIN`. Hai bản ghi của lễ tân và Admin xuất hiện, có loại sự kiện, thời điểm và mã yêu cầu. | Mặc định giờ chi nhánh và mã nghiệp vụ như H0001. Đưa UTC, UUID, request ID vào phần chi tiết để hỗ trợ kỹ thuật. Cho mở phiếu gốc nếu vai trò được phép. QA-13. |
| **Xử lý nền** | Đổi giữa Sự kiện đồng bộ/Thông báo và Đã dừng/Đang thử lại. Tải lại trả trạng thái rỗng tại thời điểm thử. | Hiện thời điểm thử kế tiếp, lần lỗi và phạm vi ảnh hưởng. Với mục đã dừng, đề xuất hành động phù hợp và hiển thị lý do nếu chưa thể gửi lại. Cần bộ dữ liệu QA có tác vụ lỗi để kiểm tra gửi lại/đóng. |

## Lượt 2 — Các màn ngoài menu Admin

| Phạm vi | Kết quả và bước còn lại |
| --- | --- |
| **Bác sĩ — Lịch của tôi, Khám bệnh** | Xác nhận ca đúng. Bắt đầu H0001, ghi sinh hiệu mô phỏng, thử hoàn tất trước khi đủ dữ liệu và thấy bị chặn vì thiếu chẩn đoán chính và còn một dịch vụ. Lưu nội dung và chẩn đoán, chốt kết quả X-quang, kê đơn, quay lại hoàn tất, ký và công bố. Chưa thử sửa phụ lục sau ký hoặc hủy lượt. |
| **Điều dưỡng, kỹ thuật viên** | Đã xác nhận thiếu giao diện ghi sinh hiệu và nhận/trả chỉ định theo QA-02, QA-03. Ca H0001 được bác sĩ xử lý các bước hiện có. |
| **Bảng gọi số** | Sau khi Admin gọi, bảng công khai hiện H0001 ở Phòng X-quang ngực. Chưa kiểm tra loa, hồi phục kết nối hoặc độ trễ giữa hai máy. |
| **Trang chủ, Khám phá, chi tiết và tin tức** | Kiểm tra danh mục dịch vụ, bác sĩ, chi nhánh và chuyên khoa; lọc `MAIN`; mở chi tiết X-quang đầu gối 180.000 đồng và bài hướng dẫn đặt lịch. Chi tiết bác sĩ mở được khi đi từ danh sách. Có hiện tượng tải kéo dài khi mở URL trực tiếp, cần xác minh thêm theo QA-14. |
| **Đăng nhập, đăng ký, quên và đặt lại mật khẩu** | Đăng nhập nhân viên và bệnh nhân thành công bằng tài khoản mẫu. Kiểm tra form đăng ký chuyển Email sang SMS, form quên mật khẩu và ô nhập mã đặt lại của User Web. Chưa gửi OTP, đổi thông tin xác thực, thử token hết hạn hoặc kiểm tra hoàn chỉnh luồng phục hồi của Admin. QA-06. |
| **Lịch khám User Web** | Bệnh nhân giữ slot lúc 19:00, sau xác nhận thấy cùng mã lịch. Sau hoàn tất khám, lịch chuyển sang **Lịch sử → Hoàn tất**. Xác nhận hai lựa chọn dịch vụ trùng nhãn và lịch mẫu đã qua ngày vẫn mang nhãn **Đã xác nhận**. Chưa thao tác đổi/hủy lịch. QA-07, QA-12. |
| **Hồ sơ, liên kết, liên hệ khẩn cấp** | User Web gửi yêu cầu liên kết cho hồ sơ QA, nhận quyết định từ chối. Thêm một liên hệ khẩn cấp chính trên hồ sơ mẫu và đối chiếu thấy cùng dữ liệu ở Admin. Chưa thử duyệt, thu hồi, tự hủy hoặc giới hạn 5 liên hệ. |
| **Kết quả khám** | Phiếu đã ký chưa xuất hiện trước công bố. Sau công bố, đọc được đúng chẩn đoán mô phỏng, sinh hiệu, kết quả ảnh và dấu toàn vẹn khớp SHA-256. Chưa thử truy cập với hồ sơ đã thu hồi quyền. |
| **Tài khoản và bảo mật User Web** | Mở thông tin tài khoản và form đổi mật khẩu, thấy thông báo về thu hồi các phiên cũ. Chưa gửi mật khẩu mới hoặc thu hồi phiên thiết bị. |

## Lượt 2 — Lỗi và thiếu sót phát hiện thêm

### QA-06 · P1 · Đăng nhập User Web có thể thay phiên khôi phục của Admin trên cùng Chrome

**Tái hiện.** Đăng nhập `admin.demo` ở Admin Web, mở **Ca và khung giờ**. Trong tab User Web cùng hồ sơ Chrome, đăng nhập tài khoản bệnh nhân mẫu. Quay về tab Admin và tải lại.

**Thực tế.** Tab Admin hiện **Tài khoản chưa có quyền truy cập** và mô tả đây là khu vực nhân viên, vì phiên được khôi phục mang vai trò bệnh nhân. Cơ chế phân quyền vẫn chặn bệnh nhân vào màn nhân viên. Mã Auth hiện đặt, đọc và xóa cùng tên cookie refresh cho hai cổng web đi qua cùng Gateway.

**Đề xuất.** Tách phiên/cookie theo cổng và ràng buộc loại cổng ở Auth Service. Giữ cookie HttpOnly và kiểm tra vai trò khi refresh. Đăng xuất ở một cổng chỉ thu hồi đúng phiên của cổng đó.

**Nghiệm thu.** Đăng nhập hai vai trò trên cùng hồ sơ Chrome theo cả hai thứ tự, tải lại từng tab và đăng xuất lần lượt. Quyền, danh tính và dữ liệu của cổng kia giữ đúng sau mỗi bước.

Tham chiếu [Auth Router](be/services/auth-service/src/modules/auth/auth.router.ts).

### QA-07 · P1 · Hai dịch vụ X-quang khác mã nhưng cùng nhãn ở cả hai cổng đặt lịch

**Tái hiện.** Chọn Phòng khám chính. Trong Admin → Lịch hẹn → Đặt lịch mới → Dịch vụ và trong User Web → Lịch khám → Dịch vụ, tìm **Chụp X-quang ngực thẳng · 180.000 ₫**.

**Thực tế.** Mỗi cổng có đúng hai tùy chọn giống nhau về tên và giá, mỗi tùy chọn có giá trị khác nhau. Danh mục Admin hiện `D26-SVC-20` thời lượng 30 phút và `C247-XQ-NGUC` thời lượng 20 phút. Người dùng không phân biệt được mã sẽ đi vào lịch, phòng và hồ sơ dịch vụ.

**Đề xuất.** Xác định cùng một dịch vụ nghiệp vụ thì dùng một định nghĩa công khai, giữ liên kết dữ liệu lịch sử. Nếu quy trình thực sự khác nhau, đặt tên phân biệt và hiện nhóm, thời lượng, địa điểm; màn nhân viên hiện thêm mã.

**Nghiệm thu.** Mỗi lựa chọn đang bán nhận diện được trước khi đặt. Cùng lựa chọn giữ nhất quán tên bán, mã, thời lượng, giá và phòng từ bảng giá qua đặt lịch, tiếp nhận, khám đến hóa đơn.

### QA-08 · P1 · Sau khi bị chặn cấp vượt, sửa lại số lượng vẫn vướng giao dịch đang chờ

**Tái hiện.** Dược sĩ mở phiên cấp đơn QA có dòng **còn 1**, chọn lô đủ tồn, nhập **2** và bấm **Cấp thuốc**. Sửa về **1** rồi gửi lại trong cùng tab.

**Thực tế.** Số lượng 2 bị chặn. Thông báo đầu gộp điều kiện đơn, lô, tồn và dị ứng. Sau khi đổi sang 1, giao diện báo giao dịch trước chưa rõ kết quả. Bấm **Tải lại** ở thanh công cụ hoặc tải lại trang vẫn gặp cảnh báo. Mã giao diện có nút riêng **Tải lại để đối chiếu** và bước xác nhận bắt đầu giao dịch mới; chuỗi nút riêng này chưa được kiểm thử trong ca. Sau khi kiểm tra dòng vẫn còn 1 và chưa cấp, một tab mới cấp đúng 1 và SQL xác nhận đúng một dòng xuất.

**Đề xuất.** Chặn sớm số lượng vượt dòng kê và tồn Có thể cấp. Trả mã lỗi riêng cho lỗi chắc chắn chưa ghi, giải phóng khóa lần gửi đó. Giữ cùng khóa khi chưa biết giao dịch đã ghi hay chưa. Đặt hành động đối chiếu ngay tại thông báo lỗi đang chặn.

**Nghiệm thu.** Ca thử 2 rồi 1 thành công trong cùng tab và chỉ tạo một bút toán. Ca mất phản hồi sau khi ghi cần đối chiếu hoặc thử lại cùng khóa và không cấp hai lần.

Tham chiếu [Nhà thuốc](fe/admin-web/src/features/pharmacy/pharmacy-page.tsx) và [cơ chế gửi lại](fe/admin-web/src/shared/api/idempotent-operation.ts).

### QA-09 · P1 · Hóa đơn nháp hiển thị số phải thu chưa tính tiền tiếp nhận

**Tái hiện.** Tạo và đồng bộ hóa đơn cho lượt đã thu trước 180.000 đồng và có thêm 3.000 đồng tiền thuốc. So sánh màn trước và sau phát hành.

**Thực tế.** Nháp hiển thị **Đã thu ròng 0 đồng**, **Còn phải thu 183.000 đồng**, có nút **In tạm tính**. Sau phát hành, khoản thu trước được đối trừ đúng và số còn phải thu là **3.000 đồng**. Cách ghi trên nháp dễ bị đọc là số cần thu ngay.

**Đề xuất.** Nháp và phiếu tạm tính hiện riêng tổng chi phí, khoản thu trước đang chờ đối trừ và số dự kiến còn thu. Sau phát hành, chuyển khoản thu trước sang mục đã phân bổ. Nút ghi thu tiếp tục dùng số dư xác nhận từ hóa đơn đã phát hành.

**Nghiệm thu.** Với bộ số liệu 183.000/180.000, thu ngân và bệnh nhân nhìn thấy số dự kiến 3.000 đồng ở nháp và số phải thu 3.000 đồng sau phát hành. Lịch sử giữ chứng từ thu ban đầu và đối trừ đúng một lần.

### QA-10 · P2 · Chuyển phân hệ qua menu làm mất chi nhánh đang làm việc

**Thực tế.** Đang ở Danh mục của Phòng khám chính, mở Lịch hẹn qua menu thì mặc định về **Cơ sở mẫu 1**. Tình trạng cũng thấy ở các màn có bộ lọc riêng. Link chuyên biệt từ lịch trực sang Lịch hẹn có truyền chi nhánh và ngày đúng.

**Đề xuất.** Dùng chi nhánh đang làm việc chung cho các mục liên quan, đồng thời ưu tiên chi nhánh có trong link nếu người dùng có quyền. Ghi chi nhánh rõ trong tiêu đề và bước xác nhận thao tác ghi. Đổi chi nhánh khi có bản nháp phải có cảnh báo.

**Nghiệm thu.** Sau khi chọn `MAIN`, đi Dashboard → Lịch hẹn → Tiếp nhận → Báo cáo qua menu vẫn đúng phạm vi cho đến khi đổi. Tài khoản một chi nhánh chỉ thấy phạm vi được cấp.

### QA-11 · P2 · Danh sách yêu cầu liên kết có thể cũ khi vừa lưu vừa đổi bộ lọc

**Tái hiện.** Gửi từ chối với lý do hợp lệ rồi đổi ngay bộ lọc sang **Đã từ chối** trong lúc thao tác đang hoàn thành.

**Thực tế.** Màn báo **Đã từ chối yêu cầu** nhưng danh sách theo bộ lọc mới vẫn rỗng. Bấm **Tải lại** thì phiếu QA hiện đúng. User Web và SQL đều có kết quả từ chối. Đây là một lần quan sát trực tiếp.

**Đề xuất.** Sau lưu, dùng bộ lọc hiện hành để đồng bộ. Bỏ các phản hồi cũ nếu người dùng đã đổi chi nhánh, trạng thái hoặc trang. Cập nhật số đếm và hiển thị mục vừa xử lý.

**Nghiệm thu.** Khi cố tình làm chậm mạng, từ chối rồi đổi bộ lọc trong lúc chờ, trạng thái mới xuất hiện tự động và không bị phản hồi của bộ lọc cũ ghi đè.

### QA-12 · P2 · Lịch quá ngày vẫn mang nhãn Đã xác nhận trong lịch sử

**Thực tế.** Ngày nghiệp vụ 29/11, User Web → **Lịch sử** vẫn hiển thị lịch mẫu 19/10 ở trạng thái **Đã xác nhận**. Lịch H0001 đã kết thúc thì hiển thị **Hoàn tất** đúng.

**Đề xuất.** Tách trạng thái nghiệp vụ lưu trong SQL với nhãn hiển thị theo thời gian. Với lịch quá giờ còn `CONFIRMED`, hiển thị **Quá giờ · chờ đối soát**, đưa vào danh sách lễ tân để xác nhận vắng mặt hoặc xử lý ngoại lệ. Giữ nguyên dấu vết và người thực hiện quyết định.

**Nghiệm thu.** Lịch cũ chưa check-in có nhãn và hàng chờ đối soát riêng. Thống kê vắng mặt chỉ tăng sau khi có quyết định hợp lệ.

### QA-13 · P2 · Cách hiển thị giờ và số lượng gây nhầm giữa các màn

**Thực tế.** Nhật ký hiển thị giờ UTC, trong khi màn khám và ngày nghiệp vụ dùng giờ Việt Nam. Ở Nhà thuốc, lô FEFO hiển thị **tồn 140.000** theo chuỗi số thập phân, dễ đọc thành 140 nghìn theo quy ước tiếng Việt. Số lượng trên hóa đơn cũng hiện **1.000** cho một đơn vị.

**Đề xuất.** Dùng định dạng tiếng Việt và đơn vị ở các màn nghiệp vụ. Với thuốc nguyên viên, hiện **140 viên** và **1 viên**; với số lẻ dùng dấu phẩy thập phân, hiển thị đúng độ chính xác theo đơn vị. Hiện giờ chi nhánh mặc định; giữ UTC có nhãn ở chi tiết kỹ thuật và file đối soát.

**Nghiệm thu.** Cùng sự kiện hiển thị cùng giờ địa phương trên tiếp nhận, khám, nhật ký. Cùng số lượng hiển thị rõ ràng và thống nhất trên đơn, lô, phiếu cấp, hóa đơn và CSV.

### QA-14 · Cần xác minh · Mở trực tiếp link chi tiết công khai có thể tải kéo dài

Trong Chrome, mở trực tiếp URL chi tiết của bác sĩ, chi nhánh và chuyên khoa đã lấy từ danh sách cho thấy thông báo **Đang tải…** trong khoảng quan sát 5–8 giây. Đi từ danh sách sang chi tiết bác sĩ trong cùng tab đã hiển thị đúng nội dung. Chưa xác định nguyên nhân hoặc xác nhận lặp lại trên trình duyệt độc lập, nên mục này chưa tính vào 13 phát hiện đã ghi nhận.

**Cần kiểm lại.** Mở link đã sao chép trên phiên mới và tải lại tại trang chi tiết, đối chiếu request danh mục, lỗi và thời gian tải. Mỗi trang cần tự nạp được dữ liệu từ URL và có trạng thái thử lại khi request thất bại.

## Thứ tự sửa và tiêu chí nghiệm thu

1. **Phiên đăng nhập và phân quyền.** Sửa QA-06, sau đó đưa luồng ghi sinh hiệu và nhận/trả chỉ định vào quyền của từng vai trò theo QA-02 và QA-03. Kiểm tra cùng chi nhánh, khác chi nhánh, đúng người được giao và người đã mất quyền. Kiểm thử song song hai cổng trên cùng một trình duyệt.
2. **Chọn dịch vụ, thu và cấp thuốc.** Sửa QA-01, QA-07, QA-08 và QA-09 trước khi dùng dữ liệu vận hành. Tối ưu luồng quầy theo một thẻ xác nhận gồm người bệnh, chi nhánh, mã dịch vụ, giá, khoản đã thu và thao tác kế tiếp. Ưu tiên ngăn nhập sai trước khi gửi và dùng thông báo theo từng nguyên nhân cụ thể. Chạy lại ca H0001 theo bảng số liệu bên dưới, bổ sung thử gửi trùng và mất phản hồi.
3. **Quy trình điều phối.** Giữ chi nhánh/ngày khi đi giữa các màn, hiện rõ người đang phụ trách và công việc tiếp theo. Chuyển trạng thái ngay sau các thao tác duyệt, từ chối, gọi và hoàn tất. Thêm danh sách lịch quá giờ cần đối soát. Dùng trạng thái rỗng có lý do và hành động tiếp theo cho màn liên kết, xử lý nền và slot.
4. **Giao diện và khả năng sử dụng.** Mỗi bước có một hành động chính, các thao tác hiếm đặt trong phần mở rộng dễ tìm. Sửa màu tab Tiếp nhận, chuẩn hóa nút focus, giờ địa phương, số lượng và tiền. Rà màn quầy, khám, nhà thuốc và thu ngân ở chiều rộng 360/768/1024 px. Dùng bàn phím đi hết các trường, kiểm tra thông báo lỗi đọc được và không mất nội dung khi đóng/mở bảng bên.
5. **Nghiệm thu theo dòng dữ liệu.** Tạo một kịch bản số liệu cố định cho từng vai trò và một ca xuyên suốt. Đặt ngưỡng kiểm thử cho chặn quyền, lần ghi duy nhất, tiền thu/hoàn, tồn kho và dữ liệu bệnh nhân được công bố. Tạo bộ mẫu riêng cho đồng thời hai quầy, hỗ trợ sau khi thu, lô sắp hết hạn và tác vụ nền đã dừng.

## Dữ liệu demo cuối lượt 2

| Dữ liệu | Kết quả đã xác minh |
| --- | --- |
| Lịch online `LH-20261129-000001-1` · **H0001** · lượt `LK-20261129-000002-1` | Lịch `COMPLETED`, lượt `SIGNED`, hàng chờ `COMPLETED`, đã công bố. User Web hiển thị kết quả mô phỏng, sinh hiệu và toàn vẹn hồ sơ. |
| Đơn `DT-20261129-000001-1` · phiên `CP-20261129-000001-1` | Đơn `DISPENSED`, phiên `COMPLETED`. Một dòng cấp đúng 1 đơn vị từ lô `D26-LOT-11`. |
| Hóa đơn `HD-20261129-000001-1` | `PAID`, tổng 183.000 đồng. SQL có 2 khoản phân bổ tổng 183.000 đồng. Thu trước 180.000 đồng được đối trừ, thu thêm mô phỏng 3.000 đồng. |
| Hồ sơ QA `BN-20261129-000001-1` · lịch quầy `LH-20261129-000002-1` | Lịch `COUNTER/CONFIRMED` lúc 20:00. Một yêu cầu liên kết với hồ sơ này đã `REJECTED`, có phản hồi trên User Web. |
| Phòng QA `QA-PM-291126` và liên hệ khẩn cấp mẫu | Phòng sức chứa 3 đã tạm ngừng. Một liên hệ khẩn cấp mô phỏng được đánh dấu chính, lưu từ User Web và đọc được ở Admin. |
| Walk-in **D0001** · lượt `LK-20261129-000001-1` | Hàng chờ `CALLED`, lượt `WAITING`. Khoản mô phỏng 180.000 đồng vẫn chưa áp vào hóa đơn. |

Các dữ liệu demo trên được giữ trong database local để đối chiếu và chạy lại. Các thay đổi nghiệp vụ trong lượt này đi qua giao diện web; truy vấn SQL chỉ dùng để kiểm tra hậu trạng thái.

## Tối ưu thao tác khám bệnh đợt 1 — 01/12/2026

Màn bác sĩ hiển thị nội dung khám, chẩn đoán, chỉ định và đơn thuốc trong cùng bệnh án. Các nút điều hướng đưa đến mục tương ứng, không yêu cầu đi tuần tự qua bốn bước. Sinh hiệu gần nhất được tóm tắt ở đầu hồ sơ; phần bổ sung sinh hiệu và bệnh nền mở khi cần. Thanh thao tác bám cuối màn hình giữ nút lưu, đơn thuốc và kiểm tra hoàn tất trong tầm tay.

Kê đơn tự gắn lượt khám và chi nhánh, có tìm thuốc không dấu, nhập liều/hướng dẫn, kiểm tra và xác nhận phát hành ngay trong trang. Dùng API và quyền kê đơn hiện có. Đơn nháp, thuốc đang nhập và lỗi đối chiếu đơn xuất hiện trong các điều kiện chặn hoàn tất. Khi lệnh ghi không rõ kết quả, khóa thử lại cho đến khi tải lại để đối chiếu; bản nhập vẫn được giữ.

**Kiểm chứng:** Admin đạt build/TypeScript, lint và 135 test. Kiểm thử Chrome dùng harness cục bộ với API mô phỏng trong bộ nhớ, không ghi dữ liệu khám/thuốc vào SQL: giữ bệnh sử khi tạo đơn; chặn thuốc có dị nguyên xung đột với tài khoản không có quyền xác nhận; mất phản hồi sau ghi rồi tải lại thấy đúng một dòng số lượng 1,001; phát hành, hoàn tất, ký và chuyển bệnh nhân không lẫn đơn; hủy đơn trống; chỉ định chưa trả kết quả chặn hoàn tất. Đã xem bố cục trên màn hình hẹp, không có cuộn ngang. Kiểm tra đọc trên ứng dụng đang chạy xác nhận màn mới hiển thị với dữ liệu hiện có. Nghiệm thu ghi xuyên suốt vào SQL cho giao diện mới còn mở.

Tự lưu nháp, gộp hoàn tất/ký và chuyển phòng điện tử thuộc các đợt tiếp theo.

**Giới hạn kế thừa từ API hiện có:** workspace Nhà thuốc trả tối đa 150 đơn gần nhất và 300 thuốc đang hoạt động. Đợt này lọc đơn theo lượt và tìm thuốc trên danh sách đó. Cần bổ sung truy vấn đơn theo lượt khám và tìm thuốc trên máy chủ khi nghiệm thu dữ liệu lớn; kiểm tra hoàn tất ở SQL vẫn là nguồn quyết định cuối cùng.

## Lễ tân thu tiền và đóng dấu đỏ trước khi khám tiếp/nhận thuốc — 01/12/2026

Quy trình đã điều chỉnh theo yêu cầu: bác sĩ chỉ định/kê đơn → bệnh nhân đến lễ tân thanh toán và nhận dấu đỏ → phòng khám/nhà thuốc đối chiếu trước khi khám hoặc giao thuốc. Nhà thuốc soạn nội bộ để chốt giá lô; bước **Xác nhận giao thuốc** là xác nhận bàn giao thực tế, tách khỏi nghiệp vụ soạn/xuất tồn trước đó. Lễ tân có tab thu tiền thuốc, in phiếu thu có vùng ký/đóng dấu và hoàn khoản chưa bàn giao/chưa đối trừ hóa đơn. Hóa đơn cuối lượt đối trừ khoản thuốc đã thu. API bắt đầu khám kiểm tra phí dịch vụ ban đầu và xác nhận đã xem dấu; quyền gọi số ngoại lệ không bỏ qua thanh toán.

**Kiểm chứng:** 19 ca SQL trên database local đều đạt và tự rollback: thiếu xác nhận dấu khi khám; đã xác nhận nhưng chưa trả phí; thu khi chưa soạn xong; chưa trả tiền thuốc; số tiền thay đổi; retry cùng khóa không thu trùng; retry đổi payload; sai phiếu; chưa kiểm tra dấu; giao lặp; phiếu đã hoàn; hoàn quá tiền; hoàn sau giao; lô hết hạn sau soạn; hoàn một phần/thu lại; bác sĩ không có quyền thu lễ tân; đối trừ hóa đơn đúng một lần. Admin đạt 137 test; Clinic API đạt 161 test. Build/TypeScript, lint và OpenAPI lint đạt.

Trình duyệt ứng dụng đã chạy luồng thu thuốc → vẫn khóa giao khi chưa đối chiếu dấu → xác nhận dấu và giao bằng dữ liệu trong bộ nhớ. Đã xem bố cục và mở tab mới trên ứng dụng local: MAIN có phiếu chờ soạn, phiếu chờ thu và hóa đơn cũ đã thanh toán được nhận diện, không thu lại. Không ghi khoản thu, hoàn hay bàn giao thật vào các hồ sơ demo có sẵn trong lần kiểm tra giao diện này. Migration đã áp dụng vào database development đang chạy; nghiệm thu nhân viên đối chiếu dấu đỏ trên giấy còn cần thực hiện tại quầy.
