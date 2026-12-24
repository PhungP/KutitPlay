# Kiến trúc KutitPlay (đã duyệt 22/12/2026)

## 1. Nguyên tắc

- Swift, SwiftUI, chỉ public API.
- Logic thuần tách khỏi nền tảng và có test.
- Hai audio engine riêng cho iOS và macOS, chung một protocol.
- Chỉ tạo module khi có nhu cầu thật.

## 2. Module

Đề bài gợi ý 9 package. Đề xuất bắt đầu với **4**, tách thêm khi cần (ranh giới vẫn giữ bằng thư mục):

```
KutitPlay/
├── Apps/KutitPlay-iOS/        App, Features, UI, Resources
├── Packages/
│   ├── KutitCore/             Models, Metadata, Library, Playlist, Queue, Artwork, Settings
│   ├── KutitAudio/            Decoder, ring buffer, protocol PlaybackEngine, state machine
│   ├── KutitVerification/     Mô hình bằng chứng và trạng thái (thuần)
│   └── KutitAudioEngineIOS/   RemoteIO, AVAudioSession, route, interruption
├── prototypes/
└── docs/
```

Phase 3 thêm `KutitNetwork` (SMB, UPnP). Phase 4 là giao diện iPad, dùng chung engine với iPhone (đổi từ macOS ngày 23/12/2026); `KutitAudioEngineMacOS` để sau.

Phụ thuộc một chiều: `App → Core, Audio, Verification, EngineIOS`; `EngineIOS → Audio → Core`; `Verification → Core`. Core và Verification không import UIKit, AppKit, AVAudioSession.

## 3. Thành phần chính

| Thành phần | Vai trò |
|---|---|
| `PlaybackController` (actor) | Hàng đợi, shuffle/repeat, chuyển trạng thái; nguồn sự thật duy nhất |
| `PlaybackEngine` (protocol) | `prepare(source)`, `play`, `pause`, `seek`, `setNext`; phát sự kiện |
| `AudioSessionCoordinator` | Category, preferred rate, đọc lại, route, interruption |
| `Decoder` | `ExtAudioFile` → Int32; sau này DSD |
| `VerificationEvaluator` | Hàm thuần: snapshot → trạng thái + lý do |
| `LibraryStore` | Chỉ mục thư viện, quét tăng dần |
| `UserDataStore` | Playlist, favorites, history, queue |
| UI | `@Observable` view model theo màn hình |

Luồng dữ liệu: UI → intent → `PlaybackController` → engine; engine và session → sự kiện → controller → snapshot → UI và `VerificationEvaluator`.

Thread thời gian thực: không cấp phát, không lock, không actor, không log.

## 4. Dữ liệu

- File nhạc: import vào Documents, hoặc tham chiếu thư mục ngoài qua security-scoped bookmark (xử lý stale/thu hồi).
- Thư viện: **SwiftData hay SQLite (GRDB)** — dùng SQLite qua GRDB; tìm kiếm bỏ dấu hiện chạy trong bộ nhớ (`LibraryIndex`), chuyển sang FTS nếu đo trên máy thật thấy chậm. GRDB là dependency bên thứ ba, đã được duyệt.
- Dữ liệu người dùng: không bao giờ ghi đè bằng rỗng khi đọc lỗi.
- Target tối thiểu đề xuất: iOS 17 (cần cho `@Observable`).

## 5. Network audio (Phase 3)

| Phần | Ghi chú |
|---|---|
| Nguồn SMB | Qua Files trước; client riêng sau. [SMBClient](https://github.com/kishikawakatsumi/SMBClient) MIT (SMB2); [AMSMB2](https://github.com/amosavian/AMSMB2) LGPL-2.1, phải cân nhắc pháp lý |
| UPnP/DLNA | SSDP cần [entitlement multicast](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.networking.multicast) do Apple duyệt và quyền Local Network ([TN3179](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)). **Xin sớm** |
| Renderer | Máy trạng thái và quirks từ GRAPE2Play |
| Phát file từ iPhone cho renderer | HTTP server trên máy bị giới hạn khi chạy nền (Likely); ưu tiên để renderer kéo thẳng từ server |
| AirPlay | Không bao giờ gắn bit-perfect. [Apple](https://support.apple.com/en-us/118295): cần DAC ngoài để nghe trên 48 kHz |

## 6. UI: Luxury Hybrid

| Token | Giá trị đề xuất |
|---|---|
| Nền | `#000000` |
| Bề mặt | `#0B0A09`, `#14110F` |
| Màu nhấn | `#29B6FF` (xanh lấy từ logo của chủ dự án, đổi 22/12/2026; thay champagne `#CBA36B`) |
| Chữ | `#F2EFE8`, phụ `#918B82` |
| Đường kẻ | `#3A3125` |

New York cho tiêu đề, SF Pro cho nội dung, số monospaced; SF Symbols; Dynamic Type, VoiceOver, Reduce Motion. Màu trạng thái verification tách khỏi màu nhấn và luôn kèm chữ.

Điều hướng iPhone: tab Library · Playlists · Devices · Settings, mini-player cố định, Now Playing dạng sheet toàn màn. Library chứa Albums, Artists, Tracks, Genres. Queue, Audio Info, Verification mở từ Now Playing. Lock Screen dùng `MPNowPlayingInfoCenter`; Live Activity chưa cần cho v1.

Now Playing: artwork → tên bài/nghệ sĩ/album → timeline → điều khiển → một dòng kỹ thuật (`FLAC · 24/96 · → USB 96 kHz`) và chip trạng thái. Chạm để xem chi tiết. Đầu ra luôn hiển thị rate **đọc lại**, không hiển thị rate yêu cầu.

## An toàn âm lượng

Bắt buộc, rút từ sự cố ở GRAPE2Play (xem audit):

1. App không tự nâng âm lượng, không có chế độ "đẩy full-scale bỏ qua volume".
2. Không tự viết driver USB.
3. Rút thiết bị hoặc đổi route thì pause; không tự phát tiếp.
4. Trước khi bật Hi-End Mode với DAC mới, cảnh báo hạ âm lượng ampli; Hi-End Mode hiển thị rõ volume hệ thống.
5. DoP chỉ bật khi đã xác nhận trên DAC đó; tắt khi route đổi.
6. Tín hiệu thử trong app ở mức ≤ −40 dBFS.
7. Lọc lệnh remote bất thường ngay sau khi cắm DAC.
