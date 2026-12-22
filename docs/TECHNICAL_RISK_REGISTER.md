# Sổ rủi ro kỹ thuật

Khả năng / Tác động: C = cao, V = vừa, T = thấp.

| ID | Rủi ro | KN | TĐ | Xử lý | Mức |
|---|---|---|---|---|---|
| R1 | iOS không đưa DAC lên quá 48 kHz | V | C | Spike S1 trước mọi việc Hi-End; nếu đúng, đổi định vị iOS | Unverified |
| R2 | Không có Exclusive USB trên iPhone | — | C | Không quảng cáo; khuyên bật Focus | Not Supported |
| R3 | Chưa có công cụ đo bit (PO100 chỉ báo nhóm rate, SU-1 không báo) | C | V | S1 dùng PO100; Verified cần thêm bộ ghi S/PDIF hoặc analyzer | Confirmed (manual) |
| R4 | Xcode 26.3 đã có (đang nằm trong Downloads, chưa chạy lần đầu); ổ đĩa còn khoảng 45 GB | C | C | Cài Xcode 26.x chạy được trên macOS 15; thử trên iPhone 14 Plus | Confirmed |
| R5 | Hỏng thiết bị do âm lượng | T | C | Yêu cầu an toàn âm lượng | Đã có sự cố ở dự án cũ |
| R6 | Âm hệ thống trộn vào, app không biết | C | V | Ghi rõ giới hạn; Focus | Likely |
| R7 | Cập nhật iOS đổi hành vi USB | V | C | Đo lúc chạy; hồ sơ verified gắn bản iOS | Likely |
| R8 | Engine tự dừng / lỗi khi cắm DAC | V | V | Dựng lại engine theo sự kiện | Unverified |
| R9 | DoP phát nhiễu lớn | V | C | Mặc định DSD→PCM; DoP sau khi đo | Likely |
| R10 | Entitlement multicast bị từ chối hoặc chậm | V | V | Xin sớm; dự phòng nhập IP, Bonjour | Confirmed (cần duyệt) |
| R11 | LGPL của thư viện SMB xung đột App Store | V | V | Ưu tiên MIT hoặc Files | Confirmed (giấy phép) |
| R12 | Hog/integer không chạy trong sandbox hoặc macOS mới | V | V | Thử sớm Phase 4; phát hành ngoài Store nếu cần | Unverified |
| R13 | Truy cập thư mục ngoài không ổn định, thư viện lớn chậm | V | V | Bookmark, quét tăng dần, đo sớm | Unverified |
| R14 | Tag tiếng Việt mã cũ hiển thị sai | V | T | Bộ dò encoding, cho sửa hiển thị | Likely |
| R15 | Badge/logo Hi-Res vi phạm nhãn hiệu | V | V | Chỉ dùng chữ cho tới khi có giấy phép | Likely |
| R16 | Trùng tên với app TV "KutitPlay" | C | T | Đã quyết dùng chung; còn phải kiểm tra tên trên App Store | Confirmed (repo Kutit) |
