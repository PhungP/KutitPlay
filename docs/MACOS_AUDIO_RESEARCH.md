# macOS audio: nghiên cứu ban đầu

Ngày: 22/12/2026. Chưa thử với USB DAC (không có DAC nào cắm vào máy khi đo).

## 1. Khả năng

| Việc | API | Mức |
|---|---|---|
| Chiếm thiết bị (hog) | `kAudioDevicePropertyHogMode`, `AudioHardwareDevice` ([docs](https://developer.apple.com/documentation/coreaudio/audiohardwaredevice)) | Confirmed (API có) |
| Đổi nominal sample rate | `kAudioDevicePropertyNominalSampleRate` | Confirmed (API có) |
| Chọn physical format integer | `kAudioStreamPropertyPhysicalFormat` | Confirmed (API có) |
| Ghi thẳng qua HAL IOProc | Core Audio HAL | Likely là đường tốt nhất; AUHAL có converter nội bộ ([TN2091](https://developer.apple.com/library/archive/technotes/tn2091/_index.html)) |
| Hog trong sandbox / Mac App Store | — | **Unverified**, thử đầu Phase 4 |
| Integer mode trên macOS 26/27 | — | Người dùng app khác báo lỗi (search, Unverified): [Audirvana](https://community.audirvana.com/t/integer-mode-not-working-on-macos-tahoe-no-sound-during-playback/45241), [JRiver](https://yabb.jriver.com/interact/index.php?topic=144307.0) |
| DoP | — | Unverified |
| Process tap | [Core Audio taps](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps) | Điểm đo phần mềm, không chứng minh bit trên dây |

## 2. Đo trên máy này

[macos-device-probe](../prototypes/macos-device-probe/main.swift) (chỉ đọc) chạy được, thấy loa trong: rate 44,1/48/88,2/96 kHz, physical format 32-bit float, không tiến trình nào giữ hog. Chạy lại khi cắm SU-1 để lấy danh sách rate và format thật.

## 3. Kiến trúc đề xuất

`KutitAudioEngineMacOS` tách riêng: chọn DAC → lưu cấu hình cũ → hog → đặt rate → đọc lại → đặt physical format → IOProc → khôi phục khi dừng, thoát, hoặc rút thiết bị. Có đường dự phòng không hog, không integer, và báo đúng trạng thái. Dùng chung với iOS: decoder, ring buffer, mô hình verification.

macOS có nhiều quyền kiểm soát hơn iOS, nên là nền tảng có khả năng đạt "Verified" cao hơn (Likely).

**An toàn:** khi hog và integer, không có mixer hệ thống để giảm âm. Áp dụng yêu cầu âm lượng trong [ARCHITECTURE.md](ARCHITECTURE.md#an-toàn-âm-lượng).
