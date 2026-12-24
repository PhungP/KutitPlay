# Phase 4: KutitPlay trên iPad (kế hoạch và thiết kế, chờ duyệt)

Chủ dự án chọn iPadOS thay cho macOS (23/12/2026). [Nghiên cứu macOS](MACOS_AUDIO_RESEARCH.md) giữ lại để dùng sau.

## 1. Hiện trạng

- App đã khai báo cho cả iPhone và iPad (`TARGETED_DEVICE_FAMILY = "1,2"`), tối thiểu iPadOS 17, đủ 4 hướng màn hình.
- Toàn bộ engine, thư viện và nguồn nhạc dùng chung, không cần viết lại.
- Giao diện là giao diện iPhone phóng to: một cột, mọi màn phụ là sheet. Lưới album tự co giãn.
- **Chưa xem và chưa chạy thử trên iPad** (thật hay Simulator).

## 2. iPad nào

iPad của chủ dự án dùng cổng **Lightning** (báo ngày 23/12/2026). Chưa biết đời máy và bản iPadOS. App cần iPadOS 17 trở lên: trước đây ghi "iPad4", mà iPad thế hệ 4 (2012) dừng ở iOS 10 và **không cài được**. Mốc I0 xác định đời máy khi cắm vào Mac.

Thử DAC trên máy này cần **Lightning to USB Camera Adapter**, chưa có. Vì vậy I3 để lại, giống việc thử trên iPhone.

## 3. Khác với macOS

iPadOS dùng cùng đường âm thanh với iPhone: không chiếm độc quyền thiết bị, không chọn physical format, tần số lấy mẫu chỉ là **đề nghị** và phải đọc lại. Vì vậy trạng thái cao nhất app tự xác nhận được là "Original PCM Preserved" ([xác minh](BIT_PERFECT_VERIFICATION.md)). Quy tắc [an toàn âm lượng](ARCHITECTURE.md#an-toàn-âm-lượng) giữ nguyên.

## 4. Thiết kế giao diện

Chọn theo bề rộng cửa sổ (`horizontalSizeClass`), không theo loại máy, để Split View hẹp tự về kiểu iPhone.

| Màn | Cửa sổ rộng | Cửa sổ hẹp |
|---|---|---|
| Thư viện | `NavigationSplitView`: thanh bên (Album, Nghệ sĩ, Bài hát, Thể loại, Thư mục, Playlist, các nguồn nhạc) và nội dung | Như hiện nay |
| Thanh phát | Một thanh chạy suốt bề ngang, có thời gian và âm lượng loa | Như hiện nay |
| Đang phát | Toàn màn hình; nằm ngang thì ảnh bìa bên trái, điều khiển bên phải | Như hiện nay |
| Thông tin âm thanh | Sheet rộng, phổ tần cao hơn | Như hiện nay |

Bàn phím ngoài: phím cách để phát/tạm dừng, mũi tên để chuyển bài.

## 5. Các mốc

| Mốc | Nội dung | Kiểm tra | Cần chủ dự án |
|---|---|---|---|
| I0 | Chạy app hiện tại trên iPad, ghi các chỗ hỏng | Simulator và máy thật | Cắm iPad vào Mac, bấm Tin cậy |
| I1 | Thanh bên và thanh phát cho cửa sổ rộng | Ngang, dọc, Split View | Dùng thử |
| I2 | Đang phát và Thông tin âm thanh bố cục rộng, phím tắt | Như trên; iPhone không đổi | Dùng thử |
| I3 | USB DAC với PO100 (spike S1 của Phase 2), **để lại đến khi có adapter** | Đèn PO100 theo rate; rate đọc lại | Adapter, xem đèn, báo sẵn sàng nghe |

Ước tính I0–I2: ít hơn nhiều so với Mac vì không viết engine mới. I3 tuỳ kết quả đo.

## 6. Cần duyệt

Phạm vi I0–I2 như trên; I3 chờ adapter.
