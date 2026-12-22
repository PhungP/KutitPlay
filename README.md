# KutitPlay

Trình phát nhạc Hi-End Apple-native (iOS trước, macOS sau).

> Build for Audio Fidelity. Design for Elegance. Verify Before Claiming.

**Trạng thái:** Phase 1, mốc M0–M7. App iOS phát được nhạc trong máy, có thư viện với thông tin bài và ảnh bìa. Chưa đo USB DAC.

## Chạy

Mở `Apps/KutitPlay-iOS/KutitPlay.xcodeproj` bằng Xcode 26.3, chọn Team, chạy trên iPhone.

```bash
for p in KutitCore KutitVerification KutitAudio; do swift test --package-path Packages/$p; done
```

## Tài liệu
- [Audit dự án tham chiếu](docs/REFERENCE_PROJECT_AUDIT.md)
- [Kiến trúc](docs/ARCHITECTURE.md)
- [Audio engine](docs/AUDIO_ENGINE_RESEARCH.md)
- [iOS và USB DAC](docs/IOS_USB_DAC_FEASIBILITY.md)
- [Xác minh Bit-perfect](docs/BIT_PERFECT_VERIFICATION.md)
- [macOS](docs/MACOS_AUDIO_RESEARCH.md)
- [Rủi ro](docs/TECHNICAL_RISK_REGISTER.md)
- [Kế hoạch Phase 1](docs/PHASE_1_IMPLEMENTATION_PLAN.md)
- [Roadmap](docs/ROADMAP.md)

## Prototype
| Thư mục | Nội dung | Trạng thái |
|---|---|---|
| `prototypes/pcm-integrity` | So từng mẫu PCM qua decoder Apple | Đã chạy trên macOS 15.8.4 |
| `prototypes/macos-device-probe` | Liệt kê rate/format thiết bị ra (chỉ đọc) | Đã chạy |
| `prototypes/macos-rate-switch` | Đổi sample rate và hog mode trên USB DAC (không phát tiếng) | Đã chạy với PO100: 44,1 → 384 kHz (High Speed) |
| `prototypes/ios-output-probe` | App đo sample rate trên iPhone + DAC | Đã chạy trên iPhone 14 Plus (loa trong), chưa thử USB DAC |

Chạy phép đo PCM:

```bash
mkdir -p build && swiftc -O prototypes/pcm-integrity/main.swift -o build/pcm-integrity && build/pcm-integrity build/pcm-work
```
