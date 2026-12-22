# Kế hoạch Phase 1: iOS Core Music Player

Ước tính của đề bài: 4–6 tuần. Chỉ bắt đầu sau Gate 0.

## Gate 0

| Điều kiện | Trạng thái 22/12/2026 |
|---|---|
| Audit tham chiếu | Xong (đọc tĩnh) |
| Đề xuất kiến trúc | **Đã duyệt** 22/12/2026 (4 package, RemoteIO, iOS 17, GRDB, không EQ) |
| Làm rõ giới hạn iOS | Xong ở mức tài liệu |
| Kế hoạch kiểm thử | Có (bên dưới và BIT_PERFECT_VERIFICATION) |
| Báo cáo rủi ro | Xong |
| **Đánh giá thực tế USB DAC** | **Chưa** — cần Xcode, iPhone/iPad, DAC, công cụ đo |

Đề xuất: được phép làm M0–M5 (không phụ thuộc kết quả DAC) song song với spike; không làm Phase 2 trước khi S1 có kết quả.

## Chuẩn bị (bạn làm)

1. Cài **Xcode 26.x bản còn chạy trên macOS Sequoia** (26.0–26.3, yêu cầu 15.6+; Xcode mới hơn cần macOS 26), tải ở trang Apple Developer Downloads. Likely, kiểm tra lại [bảng yêu cầu](https://developer.apple.com/support/xcode). Debug trên iPhone chạy bản iOS 26 mới hơn SDK: Unverified.
2. Adapter Lightning → USB cho iPhone 14 Plus, cáp USB-C cho PO100.
3. Apple Developer account (trả phí mới xin được entitlement multicast).
4. Cho biết model iPad.

## Mốc

| Mốc | Nội dung | Nghiệm thu |
|---|---|---|
| M0 | Project, 4 package, CI test package, design tokens | `swift test` và build simulator đạt |
| M1 | Decoder + engine RemoteIO + `PlaybackController` | Test so từng mẫu WAV/AIFF/ALAC/FLAC 16 và 24-bit đạt trên iOS; phát được trên máy thật |
| M2 | Import, bookmark, quét, metadata, artwork | 10.000 bài quét được, không treo UI; file lỗi không làm hỏng thư viện |
| M3 | Albums, Artists, Tracks, Genres, tìm kiếm bỏ dấu | Đúng khóa album; test nhóm và tìm kiếm |
| M4 | Playlist, favorites, queue lưu/khôi phục | Khôi phục ở trạng thái pause sau khi bị kill; dữ liệu hỏng không bị ghi đè |
| M5 | Now Playing, mini-player, queue UI | Duyệt giao diện; Dynamic Type, VoiceOver |
| M6 | Background, Lock Screen, Control Center, interruption, rút thiết bị | Test tay trên máy thật; rút tai nghe/DAC thì pause |
| M7 | Gapless, ổn định, pin | Gapless cùng format đo bằng capture tại callback; phát 4 giờ không lỗi |

## Ngoài phạm vi Phase 1

Đổi rate thích ứng, verification UI, DSD, SMB client riêng, UPnP, macOS, EQ.

## Kiểm thử

| Lớp | Nội dung |
|---|---|
| Unit | Metadata, library, playlist, queue, verification logic, decoder so mẫu |
| Integration | Engine với session giả; route change; interruption |
| Hardware | S1–S5; chỉ kết quả trên máy thật mới ghi "Passed" |
| Performance | Bộ nhớ, CPU, pin, khởi động, quét thư viện lớn |

## Repository

Đã `git init` (nhánh `main`) và tạo [PhungP/KutitPlay](https://github.com/PhungP/KutitPlay) (private).
