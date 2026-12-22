# Audit dự án tham chiếu (Phase 0)

Ngày: 22/12/2026. Phương pháp: đọc tĩnh bản clone mới; **không build, không chạy test, không sửa** repo tham chiếu.

Nhãn: **Confirmed** (thấy trong mã/tài liệu đã đọc; không đồng nghĩa đã chạy trên phần cứng) · **Likely** · **Unverified** · **Not Supported**.

| Repo | Commit đã đọc | Bản chất |
|---|---|---|
| GRAPE2Play | `main` 980b06a (3.9.1) và `release-3.9.1-usb-exclusive` b9c8f06 | Trình phát Android (TV, phone), Kotlin/Java/C++ |
| Kutit | `main` 77e7ff2 (2.5.3) | Trình phát mạng cho Samsung TV Tizen (JavaScript). README gọi sản phẩm là **"KutitPlay"** |
| KutitPlay (GitHub) | — | Chưa tồn tại lúc audit; đã tạo (private, trống) ngày 22/12/2026 |

**Trùng tên:** "KutitPlay" đang là tên hiển thị của ứng dụng trong repo Kutit. **Đã quyết định (22/12/2026): dùng chung tên.**

## 1. GRAPE2Play: kiến trúc

Confirmed:
- Một module `:app`, package phẳng `com.grape.play`; chỉ `wiim/` tách thành sub-package.
- State: singleton `object` + `StateFlow` + Compose state; một Activity.
- Logic thuần (quét, hàng đợi, playlist, gộp kết quả, tìm kiếm) tách bằng Java và có test.
- Lưu trữ chống mất dữ liệu: ghi tạm rồi rename, giữ `.bak`, dữ liệu hỏng thì khóa ghi; hàng đợi có magic + CRC32.
- Thư viện: Compose, Media3 1.3.1, smbj, commons-net, okhttp, zxing. Phụ thuộc Android: foreground service, Leanback/tvprovider, MulticastLock, NsdManager, AndroidKeyStore, MediaMetadataRetriever, AudioManager.

Đánh giá: nên giữ cách tách logic thuần; không sao chép singleton.

## 2. GRAPE2Play: audio

| Chủ đề | Hiện trạng | Mức |
|---|---|---|
| Đường phát | ExoPlayer → DefaultAudioSink → AudioTrack → mixer/HAL | Confirmed |
| FLAC | Decoder Java tự viết, kiểm CRC, khung hỏng thay bằng im lặng và đếm | Confirmed |
| WAV / ALAC | WAV do ExoPlayer; ALAC chỉ qua `.m4a` + decoder nền tảng | Phát ALAC: Unverified |
| AIFF | Không được quét (`Models.kt:3`) | Confirmed |
| DSD | DSF/DFF → PCM 24-bit; DoP chỉ cho UPnP; không Native DSD qua USB | Confirmed |
| Gapless | Dựa vào buffer và ExoPlayer; chưa đo | Unverified |
| Sample rate | Không resampler trong app; không đặt rate cho HAL | Confirmed |
| Bit depth | Mặc định `hires=false`: 24/32-bit bị hạ 16-bit | Confirmed |
| DSP | EQ 10 băng + preamp + balance; bypass thì chép nguyên byte | Confirmed |
| Chọn thiết bị | Chỉ là "ưu tiên"; rút thiết bị thì pause | Confirmed |
| USB exclusive (nhánh riêng) | Chỉ VID:PID 06cb:1594; gain mềm bắt buộc −60…−20 dB; không đọc feedback endpoint; không đặt volume phần cứng | Confirmed |

### Sự cố an toàn (quan trọng)

Commit b9c8f06 ghi: tester báo méo tiếng, **cháy DAC và hỏng tai nghe** với bản `3.9.1-usb2` (đường USB exclusive, chế độ 0 dB). Chế độ đó đã bị gỡ. **Nguyên nhân chưa xác định.** Yêu cầu rút ra cho KutitPlay nằm ở [ARCHITECTURE.md](ARCHITECTURE.md#an-toàn-âm-lượng).

### Trạng thái Bit-perfect hiện tại

| Nhãn | Cơ sở thực tế |
|---|---|
| VERIFIED – END_TO_END | Không bao giờ đạt: không chỗ nào đặt `pathProof` |
| VERIFIED – CONFIG | Suy luận từ thông số và danh mục thiết bị, không đo |
| VERIFIED – USER | Người dùng tự khai |
| NOT VERIFIED / UNKNOWN / NOT BIT-PERFECT | Mặc định / thiếu dữ liệu / app biết chắc có biến đổi |

Lỗ hổng (đọc từ mã, chưa chạy test): VERIFIED – CONFIG không chặn khi mixer rate khác sink rate (`BitPerfect.java:139-140` chỉ ghi hint); nguồn 32-bit int đổi sang float có thể mất bit mà vẫn đạt nhãn (`:127`).

Nên giữ: tách "khả năng công bố / định dạng quan sát / bằng chứng dữ liệu bị đổi"; thiếu thông tin thì không kết luận. Nên bỏ: chữ "Verified" cho mức không đo.

Tài liệu cũ hơn mã: `BITPERFECT.md` mục 7–8, `AUDIO_CORE_AUDIT.md`, `TEST_REPORT.md` (đề 3.4.1), README (còn ghi WebDAV đã gỡ).

## 3. GRAPE2Play: thư viện nhạc

Quy tắc nên giữ (Confirmed):
- Bỏ thư mục ẩn và thư mục hệ thống; dùng lại cache khi size + mtime không đổi; đọc tag lỗi thì giữ tag cũ.
- Chỉ xoá bản ghi khi file mất **và** thư mục cha đọc được; nguồn rỗng bất thường thì giữ cache; ổ rời offline thì ẩn, không xoá.
- Relink khi file đổi chỗ (khớp duy nhất theo size, duration, title, artist, album).
- Không bịa ngày thêm; tính một lượt nghe khi ≥ min(30 s, 50%), sàn 5 s.
- Sắp xếp disc → track → tên file kiểu natural.
- Hàng đợi khôi phục ở trạng thái tạm dừng.
- Tìm kiếm bỏ dấu (NFD, đ→d). Sửa tag hiển thị không ghi vào file.

Phải sửa:
- Gom album theo **tên** ở một nơi, theo artist+album ở nơi khác. KutitPlay dùng một khóa: albumArtist + album + thư mục gốc album.
- Ba định nghĩa Hi-Res mâu thuẫn. KutitPlay dùng một: lossless và (bit depth > 16 hoặc sample rate > 48 kHz); DSD gắn nhãn riêng.

Không có ở cả hai dự án (trong phạm vi đã tìm): CUE sheet; chuyển mã tiếng Việt cũ (VNI, TCVN3, CP1258). Đây là việc làm mới.

## 4. Network audio

- Nguồn: SMB, FTP/FTPS, DLNA, Google Drive, OneDrive. Renderer: UPnP, Google Cast. WiiM HTTP API.
- Máy trạng thái UPnP đáng tái sử dụng về ý tưởng: Stop trước SetAVTransportURI; retry có chọn lọc; `SetNextAVTransportURI`; nhận biết controller khác giành quyền; chỉ coi hết bài khi cách cuối ≤ 10 s.
- TLS trust-all trong CastClient: **không** mang sang.

Quirks thiết bị (do tác giả dự án đo và ghi lại; audit này không đo):

| Thiết bị | Ghi nhận |
|---|---|
| JBL L75ms | Cổng điều khiển đổi sau mỗi lần bật; unicast SSDP ổn định, multicast thất thường; phản hồi chậm ~8 s sau idle; không khai báo ALAC |
| WiiM Ultra | Trả lời multicast, không trả lời unicast; HTTPS API chứng chỉ tự ký; artwork có thể là URL loopback; DSD qua DLNA ra PCM |
| Yamaha WXC-50 | Chỉ có dữ liệu catalog; **chưa thử**; không có mã YXC |

## 5. UI/UX

### Hiện trạng
- GRAPE2Play: Thư viện, Đang phát (phone một màn hình; TV chia đôi với 6 ô thông số và "đường tín hiệu"), queue, device picker, audio info, trạng thái bit-perfect, cài đặt. Phone không có Home riêng.
- Kutit: rail trái, grid album, Now Playing tối giản, chế độ Pure Listening/Ambient, chống burn-in.

### Màu

| Vai trò | GRAPE2Play Liquid Glass | Kutit Luxury |
|---|---|---|
| Nền | `#000000` | `#000000` |
| Accent | `#EAC25C` (sáng `#F8D97E`) | `#CBA36B` |
| Chữ | `#FAF7EF` | `#F2EFE8` |
| Đường kẻ / mờ | `#9C8040` | `#3A3125`, `#918B82` |

### Đánh giá
| Tiêu chí | Nhận xét |
|---|---|
| Typography | Serif tiêu đề + sans nội dung hợp hướng Luxury; trên Apple dùng New York + SF Pro, số monospaced |
| Icon | Material → SF Symbols |
| Spacing / hierarchy | Kutit rõ hơn (thang 8/16/24/40, viền hairline) |
| Artwork | Lớn, viền mảnh, halo nhẹ: giữ ý tưởng |
| Animation | Ngắn (120–180 ms), tôn trọng Reduce Motion |
| OLED | Nền đen thuần tốt; tránh mảng vàng tĩnh lớn; Kutit có pixel shift và dim |
| Trung thực | Waveform và visualizer trong hai dự án có vẻ chỉ trang trí (Likely). KutitPlay không vẽ đồ họa giả như dữ liệu đo |
| Pháp lý | Ảnh badge "Hi-Res AUDIO" giống logo có đăng ký (Likely). Không dùng nếu chưa có giấy phép |

## 6. Phân loại tái sử dụng

| Nhóm A: giữ về ý tưởng | Nhóm B: thiết kế lại (SwiftUI) | Nhóm C: xây lại (công nghệ Apple) |
|---|---|---|
| Quy tắc quét, relink, play count | Toàn bộ UI, navigation, component | Audio engine, decoding |
| Playlist, favorites, queue | Now Playing, artwork | USB route, sample-rate |
| Tìm kiếm bỏ dấu, thứ tự bài | Device selector, settings | Audio session, interruption, background |
| Persistence không mất dữ liệu | Audio info, verification UI | DSP bypass, PCM verification |
| Mô hình bằng chứng Bit-perfect | State management | Truy cập file, SMB, discovery |
| Quirks UPnP/WiiM/JBL | | |

**Không port:** AudioTrack/Media3, AudioMixerAttributes, driver usbfs, mẹo giữ phím âm lượng (`SilentKeepTrack`, `SystemVolumePark`), ContentProvider, tự cập nhật APK, TV launcher, AndroidKeyStore.

## 7. Đối chiếu tính năng

"v1" = Phase 1. Số Phase theo [ROADMAP.md](ROADMAP.md).

| Tính năng | GRAPE2Play | Kutit | KutitPlay Apple |
|---|---|---|---|
| Nhạc local / USB | Có | Có | v1 (Files, import) |
| FLAC, WAV, MP3, AAC | Có | Có | v1 |
| ALAC | Một phần | Một phần | v1 |
| AIFF | Không | Chưa rõ | v1 |
| DSD | Có (PCM/DoP) | Có | Phase 2, sau prototype |
| CUE | Không | Không thấy | Chưa xếp lịch, cần quyết định |
| Encoding Việt cũ | Không | Không | v1 (đề xuất) |
| Album/Artist/Genre | Có | Có | v1 |
| Playlist, Favorites, Queue | Có | Có | v1 |
| Gapless | Chưa đo | Một phần | v1, có đo |
| Background, Lock Screen | Có (Android) | — | v1 |
| EQ/DSP | Có | Không | Đề xuất không làm (cần quyết định) |
| Bit-perfect report | Suy luận | Không tuyên bố | Phase 2, theo bằng chứng |
| SMB, DLNA | Có | DLNA | Phase 3 |
| UPnP renderer | Có | Có | Phase 3 |
| Google Cast | Có | Có | Không lên kế hoạch |
| Cloud drive | Có | Một phần | Không lên kế hoạch (dùng Files) |
| FTP/FTPS | Có | Không | Không lên kế hoạch |

## 8. Chưa đọc hoặc chưa kiểm chứng

`Upnp.kt`, `UpnpAv.kt`, `CastClient.kt` chỉ đọc một phần; `BurnIn.kt`, `Spectrogram`, `SourcesPage`, `FolderBrowser`, `DeviceRegistry.java`, mã test, 5 screenshot chưa xem. Mọi hành vi phần cứng đều chưa được audit này kiểm chứng.
