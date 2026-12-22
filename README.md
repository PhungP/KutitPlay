# KutitPlay

Trình phát nhạc Hi-End Apple-native (iOS trước, macOS sau).

> Build for Audio Fidelity. Design for Elegance. Verify Before Claiming.

**Trạng thái:** Phase 0. Kiến trúc đã duyệt. Chưa có ứng dụng; chưa thử trên thiết bị Apple.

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
| `prototypes/ios-output-probe` | App đo sample rate trên iPhone + DAC | **Chưa compile** |

Chạy phép đo PCM:

```bash
mkdir -p build && swiftc -O prototypes/pcm-integrity/main.swift -o build/pcm-integrity && build/pcm-integrity build/pcm-work
```
