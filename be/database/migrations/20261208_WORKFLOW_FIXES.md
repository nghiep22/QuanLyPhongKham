# Cập nhật nghiệp vụ ngày 08/12/2026 — đợt 1

Đợt này xử lý NV-02, NV-05 và phần tự cập nhật của NV-06 trong báo cáo rà soát. Chưa xử lý hủy chỉ định/hoàn tiền dịch vụ, đính chính kết quả đã chốt hoặc trả thuốc sau giao.

## Triển khai

Áp dụng hai migration trên database hiện có trước khi dùng API và Admin Web mới. Không chạy lại toàn bộ baseline trên database đã có dữ liệu.

```powershell
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -I -f 65001 -i .\be\database\migrations\20261208_clinical_diagnosis_correction.sql
sqlcmd -S localhost -d PrivateClinicManagement -E -C -b -I -f 65001 -i .\be\database\migrations\20261208_medicine_refund_permission.sql
npx tsx be/database/tests/diagnosis-correction.test.mts
```

Baseline `quan_ly_phong_kham.sql` đã đồng bộ để khởi tạo database mới. Các migration không sửa dữ liệu bệnh án hay khoản thu hiện có.

## Hành vi mới

- Bác sĩ phụ trách có thể sửa mã, tên, loại và lựa chọn chẩn đoán chính trong lượt IN_PROGRESS. Chuyển chẩn đoán chính tự bỏ cờ chính của chẩn đoán trước trong cùng transaction; index duy nhất tiếp tục bảo vệ dữ liệu.
- Bắt buộc lý do từ 10 đến 500 ký tự và If-Match của lượt khám. Sửa thành công tăng rowversion của lượt; thêm chẩn đoán cũng tăng rowversion để vô hiệu bản sửa cũ. Mọi thay đổi được ghi audit với trước/sau và lý do; không cho sửa lượt đã hoàn tất/ký/hủy.
- Giao diện giữ nội dung sửa khi API từ chối. Nếu gặp xung đột, đối chiếu hồ sơ mới, hủy bản sửa rồi chọn lại chẩn đoán để sửa trên phiên bản mới.
- Hoàn ứng trước thuốc kiểm tra PAYMENT_REFUND tại SQL, độc lập với ENCOUNTERS_CREATE. Giao diện ẩn nút hoàn và chặn submit hoàn khi tài khoản không có quyền này. Không tự cấp thêm quyền cho lễ tân.
- Chi tiết lượt khám đang mở được tải lại mỗi 10 giây. Nội dung khám chưa lưu tiếp tục được giữ/đối chiếu qua cơ chế bản nháp và If-Match. Hàng công việc điều dưỡng/kỹ thuật viên tự cập nhật mỗi 10 giây khi không nhập dở; tạm ngừng tải định kỳ lúc có bản nháp.

## Kiểm tra đã thực hiện

- 385 test workspace đạt, gồm 5 ca API mới về lý do/If-Match, chuyển chẩn đoán chính, xung đột và ánh xạ lỗi quyền/trạng thái/tài nguyên.
- Typecheck toàn workspace, lint, OpenAPI lint, sinh lại SDK/types và production build Admin Web đạt.
- Bổ sung bộ kiểm thử SQL có fixture rollback: chuyển chẩn đoán chính, phiên bản cũ, lượt đã hoàn tất, bác sĩ khác, chẩn đoán không thuộc lượt và mã trùng.

## Giới hạn kiểm chứng

Kết nối SQL Server local từ phiên thực thi bị từ chối (Named Pipes, lỗi 5/login timeout). Chưa áp dụng hai migration và chưa chạy bộ test SQL mới. Vì vậy chưa coi NV-02/NV-05 là đã nghiệm thu trên database đang chạy. Chưa thử giao diện mới bằng phiên bác sĩ/điều dưỡng/kỹ thuật viên hoặc mô phỏng hai trình duyệt đồng thời.

Cần nghiệm thu sau triển khai: sửa chẩn đoán sơ bộ thành cuối cùng; chuyển chính/phụ; hai bác sĩ/phiên cùng sửa; chặn sửa sau hoàn tất; tài khoản chỉ có ENCOUNTERS_CREATE bị từ chối hoàn thuốc; tài khoản có PAYMENT_REFUND đúng chi nhánh được hoàn; kỹ thuật viên trả kết quả thì chi tiết bác sĩ cập nhật mà không mất nội dung đang nhập.
