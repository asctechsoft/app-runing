# Development Package — Nhập hoạt động từ GPX/TCX

Theo quy trình AI-assisted development (Plan → Context → Implement → Test → Review → Quality Gate). Ngày: 2026-12-04.

## 1. Development Context
- Nguồn ý tưởng: đối chiếu với *Running Tracker Pro* (`biz.cloudex.android.running_tracker_pro`) và *Running App – GPS Run Tracker* (`running.tracker.gps.map`) trên Google Play.
- STRIDE đã có: xuất GPX/CSV, splits, biểu đồ pace/độ cao, interval, cảm biến nhịp tim BLE, mục tiêu, kỷ lục, huy hiệu, chuỗi, câu lạc bộ/thử thách, live share.
- Khoảng trống chọn làm: **nhập** GPX/TCX (app tham chiếu có nhập GPX/TCX; STRIDE chỉ xuất được).
- Chưa làm (cần quyết định riêng): quản lý giày/xe + số km, thùng rác 30 ngày (khôi phục cần xử lý `revision` của tombstone đã đẩy lên Firestore), giáo án chạy (cờ `workout.plans`, F01 cần Product duyệt nội dung), ghost pacer.
- Ràng buộc áp dụng: offline-first, hoạt động mặc định riêng tư, không giả lập dữ liệu thiếu, không chữ cứng (en + vi), không đưa tọa độ vào analytics.

## 2. Coding Plan (task decomposition)
| # | Task | Tệp |
|---|---|---|
| 1 | Bộ đọc GPX/TCX + dựng hoạt động (hàm thuần) | `lib/utils/calc/track_import.dart` |
| 2 | Ghi nguyên tử activity + segment + điểm + outbox; chống trùng | `lib/repository/activity_repository.dart` (`importActivity`, `hasActivityStartedAt`) |
| 3 | Chọn tệp, báo lỗi/kết quả | `lib/controller/activity/activity_actions.dart` (`importTrackFile`) |
| 4 | Nút nhập ở History | `lib/presentation/screen_history/history_screen.dart` |
| 5 | Chuỗi en/vi (`history_import_*`) | `xml_strings/values*/strings.xml` |
| 6 | Test | `test/activity/track_import_test.dart` |

Quyết định thiết kế:
- Chỉ dùng dữ liệu có trong tệp. Điểm thiếu giờ, tọa độ ngoài miền hoặc 0/0 bị bỏ; không nội suy.
- Quãng đường và moving time tính lại từ điểm; khoảng trống > 60 s là tạm dừng (không cộng thời gian, không nối quãng giữa các segment).
- Calo chỉ ước tính khi có cân nặng trong hồ sơ, ghi model `met-v1`; không có thì để trống.
- Hoạt động nhập luôn `onlyMe` và có nguồn riêng `DistanceSource.imported` (không phải `gps`): tệp tự tạo không xác minh được nên **không tính** cho chuỗi, nhóm, thử thách, kỷ lục (`streakIneligibility` → `noGps`); không bị gắn nhãn "estimated" vì quãng đường tính từ điểm trong tệp. Máy cũ đọc giá trị lạ sẽ lùi về `gps` (ảnh hưởng nhỏ, chỉ khi dữ liệu đồng bộ sang bản app cũ).
- Chống nhập trùng theo (owner, thời điểm bắt đầu), bỏ qua hoạt động đã xóa.
- Giới hạn: 20 MB/tệp, 100.000 điểm.
- Thêm phụ thuộc: `file_picker ^13.4.1` (chọn tệp). `xml` chuyển từ dev_dependencies sang dependencies (đã cùng khoảng phiên bản với `asc_common`).

## 3. Source Code
Xem các tệp ở bảng trên.

## 4. Unit Test Results
- `flutter test test/activity/track_import_test.dart`: 17/17 đạt (GPX, TCX, điểm lỗi, sắp xếp lại, nhiều segment, tạm dừng, quãng ngắn, calo thiếu cân nặng, rollback khi lỗi giữa chừng, chống trùng).
- `flutter test` toàn bộ: **611/611 đạt**. `flutter analyze`: *No issues found*. `strings_xml_test` (đủ khóa en/vi, không chữ cứng) đạt.

## 5. AI Review Summary
- Rủi ro đã xử lý: nhập trùng; tệp lớn; giờ/tọa độ sai; calo bịa; lỗi giữa chừng để lại bản ghi dở (transaction + test rollback).
- Rủi ro còn lại, cần người xem:
  - Chưa chạy trên máy thật: hộp chọn tệp Android/iOS (cần thử tệp từ Drive/Downloads, iOS có thể cần khai báo kiểu tệp), múi giờ gán theo múi giờ hiện tại của máy (không phải nơi ghi tệp).
  - Tệp có nhiều `Activity` (TCX nhiều buổi) hiện gộp thành một hoạt động; tách buổi chưa làm.
  - Đồng bộ lên Firestore chưa kiểm chứng với Firestore thật (FB04).
  - Hoạt động nhập không có sự kiện phiên (`session_events`); các màn đọc moving time từ `movingMs` đã lưu nên hiển thị đúng, nhưng chưa có test widget riêng cho chi tiết hoạt động nhập.

## 6. Quality Gate — kết luận
Đạt cổng tự động (analyze, format, test). **Chờ người quyết định** trước khi giao QA: thử trên máy thật theo các rủi ro ở mục 5, và chọn nhóm tính năng tiếp theo.
