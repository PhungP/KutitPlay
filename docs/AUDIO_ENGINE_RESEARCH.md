# So sánh audio engine

Ngày: 22/12/2026. Phần đo chạy trên macOS 15.8.4 trong bộ nhớ tiến trình; **không** phải đo trên iOS hay USB.

## 1. Phương án

| Phương án | Giữ nguyên mẫu (phía app) | Gapless | Nhận xét | Mức |
|---|---|---|---|---|
| **RemoteIO + ring buffer riêng** | Ít lớp nhất; vẫn qua mixer hệ thống | Tự làm, chính xác tới mẫu | **Đề xuất** | Likely |
| AVAudioEngine + AVAudioSourceNode | Tương đương nếu nối đúng format | Cùng cách làm | Dự phòng, code gọn | Likely |
| AVAudioEngine + PlayerNode + mainMixer | Mixer tự đổi rate khi lệch format ([AVAudioMixerNode](https://developer.apple.com/documentation/avfaudio/avaudiomixernode), Confirmed) | Được | Tránh cho đường hi-end | Likely |
| AVPlayer / AVQueuePlayer | Không kiểm soát được chuỗi | Không có cam kết | Không dùng | Unverified |
| AVSampleBufferAudioRenderer | Chưa có bằng chứng | Được | Để dành cho AirPlay 2 | Unverified |

Lý do chọn RemoteIO: đường ngắn nhất, client format số nguyên, đọc được format phần cứng của audio unit, không có mixer ẩn do app tạo ra. Đánh đổi: phải tự viết ring buffer, gapless, xử lý route/interruption. **Quyết định này là tạm thời** cho tới spike S1–S3; engine nằm sau một protocol để đổi được.

## 2. Đo đã thực hiện

Công cụ: [pcm-integrity](../prototypes/pcm-integrity/main.swift). 131.072 frame stereo nhiễu giả ngẫu nhiên có cả các giá trị cực trị.

| Nguồn | ExtAudioFile → Int32 | AVAudioFile → Float32 |
|---|---|---|
| WAV, AIFF, ALAC 16/44,1 và 24/48, 96, 192 | Giống hệt | Giống hệt |
| FLAC 16/44,1 và 24/48, 96, 192 | Giống hệt | Giống hệt |
| WAV, AIFF, ALAC 32/96 | Giống hệt | **Khác** 253.032 / 262.144 mẫu |
| FLAC 32/96 | Không kết luận: `afconvert` tạo file FLAC 24-bit nên khác biệt do bộ mã hoá | — |

AVAudioEngine chế độ offline (PlayerNode → mainMixer): volume 1.0 cho kết quả giống hệt đầu vào float; volume 0.99 (đối chứng) khác gần như toàn bộ. Kết quả offline cùng rate **không** nói gì về đường ra thiết bị thật.

Kết luận:
- **Confirmed (macOS 15.8.4):** decoder Apple giữ nguyên PCM 16/24-bit của WAV, AIFF, ALAC, FLAC; đường Int32 giữ nguyên cả 32-bit WAV/AIFF/ALAC.
- **Likely:** iOS cho kết quả giống; cần chạy lại trong XCTest trên iOS.
- **Confirmed (toán học + đo):** Float32 không chứa đủ số nguyên 32-bit.

## 3. Thiết kế đường phát

```
File → ExtAudioFile (Int32, căn trái) → ring buffer (SPSC, không khoá)
     → render callback RemoteIO (không cấp phát, không lock) → iOS → USB DAC
```

- Không gain, dither, EQ, resample trong app ở chế độ Hi-End.
- Cùng rate/format: ghép liền trong ring buffer (gapless). Khác rate: dừng, đặt preferred rate, activate, đọc lại, chạy tiếp; chấp nhận khoảng lặng ngắn.
- Rate không được chấp nhận: hệ thống sẽ đổi rate. App **không** tự resample, và ghi trạng thái "System Audio Processing".
- Nguồn 32-bit integer: không hứa giữ nguyên sau khi giao cho iOS (mixer hệ thống có thể dùng float; Likely).
- Route change, configuration change, interruption, media services reset: dừng, dựng lại, không tự phát tiếp vào đầu ra mới.

## 4. Giải mã và thư viện bên thứ ba

Dùng decoder của Apple cho FLAC, ALAC, WAV, AIFF, MP3, AAC: không thêm dependency. DSF/DFF phải tự viết (Phase 2). Đọc tag FLAC (Vorbis comment, picture) có thể cần tự viết parser; đánh giá ở Phase 1.
