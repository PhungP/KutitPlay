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

### Tiến độ 22/12/2026

- **M0:** bốn package, design tokens, workflow test (chưa chạy trên GitHub vì chưa push).
- **M1:** test so từng mẫu WAV/AIFF/ALAC/FLAC 16 và 24-bit đạt trên macOS và iOS Simulator. App phát được trên Simulator (tự chuyển bài, dừng cuối danh sách). Đã cài lên iPhone 14 Plus; chủ dự án xác nhận trên máy thật (22/12/2026): file thử và file nhạc nhập vào đều phát có tiếng.
- **M2:** thư viện GRDB, quét tăng dần, bookmark cho thư mục ngoài, metadata (FLAC: parser riêng; MP3/M4A: AVFoundation) và ảnh bìa. Đo trên MacBook Air M2 với 10.000 file WAV nhỏ không tag: quét lần đầu 6,4 s, quét lại 1,0 s, tải danh sách 0,3 s. **Chưa đo** thư viện thật lớn trên iPhone. Tag ID3 của MP3 chưa có test tự động. Tìm kiếm thuộc M3. Chủ dự án thử trên iPhone 14 Plus (22/12/2026): chạy tốt.
- **M3:** duyệt Album / Nghệ sĩ / Bài hát / Thể loại và tìm kiếm bỏ dấu (kể cả đ → d). Khóa album: tên album + album artist (hoặc nghệ sĩ duy nhất), nếu không có thì theo thư mục; thư mục CD1/Disc 2 được gộp. Hạn chế đã biết: hai album trùng tên, không có album artist, nằm chung một thư mục sẽ bị gộp thành một bản tuyển tập. Chỉ mục 10.000 bài trên MacBook Air M2 (bản release): dựng khoảng 1,0 s ở luồng nền, tìm 0,04 s; chưa đo trên iPhone. Chủ dự án thử M3 trên iPhone 14 Plus: chạy tốt.
- **M4:** playlist, yêu thích, lưu hàng đợi trong `userdata.sqlite` (tách khỏi chỉ mục thư viện). Không đọc được thì giữ nguyên file, không ghi đè. Vị trí đang nghe lưu mỗi 5 giây. Trên Simulator: tắt cưỡng bức giữa bài rồi mở lại, app khôi phục đúng bài ở trạng thái tạm dừng. Chưa thử kéo sắp xếp, đổi tên, xoá playlist trên giao diện (logic có test). Chủ dự án thử M4 trên iPhone 14 Plus: chạy tốt.
- **M5:** mini-player, Now Playing (tua, trộn, lặp, yêu thích, thông số đầu ra đọc lại), hàng đợi. Đã thử trên Simulator, kể cả cỡ chữ trợ năng lớn. **Chưa thử bằng VoiceOver**; ảnh bìa lưu tối đa 600 px nên có thể hơi mềm ở màn hình lớn. Chủ dự án thử M5 trên iPhone 14 Plus: chạy tốt.
- **M6:** thông tin và nút điều khiển cho màn hình khoá, Control Center, tai nghe; bỏ qua lệnh "phát" trong 2 giây sau khi cắm thiết bị đầu ra; sau cuộc gọi không tự phát lại. Trên Simulator: nhạc chạy tiếp khi app ở nền. Chủ dự án thử M6 trên iPhone 14 Plus theo danh sách (khoá máy, tự chuyển bài, Control Center, nút tai nghe, rút tai nghe, cuộc gọi): chạy tốt. Rút USB DAC chưa thử (chưa có cáp).
- **M7:** phát liền mạch khi hai bài cùng tần số lấy mẫu (`TrackStream`); khác tần số thì dừng và cấu hình lại đầu ra. Test so từng mẫu trên đường ring buffer mà callback đọc (chạy trên Mac, chưa capture trên thiết bị). Simulator phát lặp khoảng 9 phút: còn phát, bộ nhớ không tăng. Chủ dự án thử trên iPhone 14 Plus: báo chạy tốt. **Chưa có số liệu** cho phát 4 giờ và mức pin; MP3/AAC liền mạch chưa xác nhận.
- Chưa làm trong M1: gapless (M7), Lock Screen (M6), import bằng bookmark và metadata (M2).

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
