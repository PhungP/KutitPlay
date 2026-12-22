# iOS và USB DAC: đánh giá khả thi

Ngày: 22/12/2026. **Chưa thử trên thiết bị Apple nào.** Mọi kết luận dựa trên tài liệu và nguồn web; trang tài liệu Apple được đọc qua bản tóm lược tự động, cần mở lại trước khi trích nguyên văn. "(search)" = chỉ đọc qua tóm tắt tìm kiếm.

## 1. Trả lời ngắn

| Câu hỏi | Trả lời | Mức |
|---|---|---|
| Chiếm USB DAC độc quyền trên iPhone? | Không có public API | **Not Supported** |
| Xin được sample rate theo file? | Gửi yêu cầu được; hệ thống coi là gợi ý | **Confirmed** (là gợi ý) |
| iOS có thật sự chạy DAC trên 48 kHz theo yêu cầu? | Nguồn mâu thuẫn | **Unverified** — rủi ro số 1 |
| Đọc được bit depth đang gửi qua USB? | Không thấy API | **Likely** không đọc được |
| Chặn âm hệ thống trộn vào? | Không chặn được | **Likely** |
| App đặt được system volume? | Không | **Confirmed** |
| Native DSD? | Không thấy đường nào | **Likely** không hỗ trợ |
| DoP? | Một số app bên thứ ba công bố làm được | **Unverified** với SU-1 |

## 2. Các đường "độc quyền" đã xét

| Đường | Kết luận | Nguồn |
|---|---|---|
| AVAudioSession | Không thấy API exclusive hay chọn bit depth (Likely) | [AVAudioSession](https://developer.apple.com/documentation/avfaudio/avaudiosession) |
| IOUSBHost | Không có trên iOS (Confirmed) | [IOUSBHost](https://developer.apple.com/documentation/iousbhost) |
| USBDriverKit / AudioDriverKit | macOS và iPad chip M; không có iPhone (Confirmed phạm vi iPad) | [USBDriverKit](https://developer.apple.com/documentation/usbdriverkit) |
| ExternalAccessory | Chỉ accessory MFi, không áp dụng cho SU-1 (Likely) | [ExternalAccessory](https://developer.apple.com/documentation/externalaccessory) |
| API mới iOS 27 | Không tìm thấy; release notes mới đọc một phần (Unverified) | [Release notes](https://developer.apple.com/documentation/ios-ipados-release-notes/ios-ipados-27-release-notes) |

iPad chip M + DriverKit là hướng nghiên cứu xa, cần entitlement, chưa rõ có giành được interface khỏi driver hệ thống. Không đưa vào kế hoạch.

## 3. Sample rate

Quy trình đúng ([QA1631](https://developer.apple.com/library/archive/qa/qa1631/_index.html), tài liệu archive): đặt preferred rate khi session chưa active → activate → **đọc lại** `sampleRate`. Đổi cấu hình thì I/O dừng rồi chạy lại.

`session.sampleRate` khớp **không** chứng minh DAC nhận đúng rate, càng không chứng minh bit-perfect.

Bằng chứng bên thứ ba, mâu thuẫn nhau:

| Nguồn | Nội dung |
|---|---|
| [Benefic, 04/2026](https://benefic.com/blog/why-ios-caps-usb-dacs-at-48khz) | iOS giới hạn 44,1/48 kHz; một log xin 768 kHz nhận 44,1 kHz |
| [Neutron FAQ](https://neutroncode.com/faq/38-bit-perfect-output) | Thiết bị Apple "normally" chỉ 44,1/48 kHz |
| [Neutron App Store](https://apps.apple.com/us/app/neutron-music-player/id766858884) | Công bố tới 1,536 MHz, có sửa lỗi cho iOS 18+ |
| [RME forum](https://forum.rme-audio.de/viewtopic.php?id=40649) (search, trang timeout) | iPhone 16 Pro, iOS 18.1.1: Onkyo HF Player qua được bit test 16/24/32-bit; Apple Music và Neutron thì không |
| [Head-Fi](https://www.head-fi.org/threads/ios-26-3-breaks-44-1khz-sample-rate-output-for-audioquest-dragonfly-cobalt.979582/) (search) | Một bản iOS làm 44,1 kHz phát thành 48 kHz |

Đánh giá: chuyển rate cao **Likely** khả thi trên một số tổ hợp iOS + DAC; với SU-1 và iOS hiện hành là **Unverified**. Hành vi có thể đổi theo bản iOS, nên app phải đọc lại và báo cáo lúc chạy.

## 4. SMSL SU-1

Theo [manual chính hãng](https://www.smsl-audio.com/upload/portal/download/SU1Manual.pdf):

- USB async, XMOS XU316, AK4493S; PCM 44,1–768 kHz; DSD tới DSD512 (**Confirmed**).
- **Không có màn hình; chỉ có đèn input và đèn MQA** (Confirmed theo sơ đồ linh kiện; một câu trong phần MQA lại nhắc màn hình hiển thị rate).
- Danh sách hệ điều hành không có iOS. Chạy với iPhone là **Likely** (class-compliant).
- DoP, hardware volume, nguồn điện lấy từ iPhone: **Unverified**.

**Hệ quả:** SU-1 gần như không cho biết nó đang nhận gì. Chỉ mình SU-1 thì **không kiểm chứng được** sample rate trên iOS. Cần thêm ít nhất một công cụ ở mục "Thiết bị đo" trong [BIT_PERFECT_VERIFICATION.md](BIT_PERFECT_VERIFICATION.md). Bạn hãy xác nhận lại trên máy thật.

## 4b. Thiết bị thử hiện có (chủ dự án cung cấp 22/12/2026)

| Thiết bị | Ghi chú |
|---|---|
| SMSL PO100 (giả định bản **PRO**, cần xác nhận) | Bộ chuyển USB → S/PDIF/I2S, không có DAC analog |
| SMSL SU-1 | DAC, không báo rate |
| iPhone 14 Plus, iOS 26 | Cổng Lightning: cần adapter Lightning → USB (nên dùng loại "USB 3 Camera Adapter" có cấp nguồn) |
| MacBook Air M2, macOS 15.8.5 | Máy build |
| "iPad 4" | Chưa rõ đời. iPad thế hệ 4 (2012) không chạy được iOS 17 |

PO100 PRO theo [manual](https://www.smsl-audio.com/upload/portal/download/PO100PROManual.pdf) (Confirmed): liệt kê iOS; 5 V / 100 mA; USB async, công tắc UAC1/UAC2 (đặt **UAC2**, khởi động lại sau khi đổi); quang/đồng trục tới 192 kHz/24-bit; đèn rate theo màu:

| Màu | Rate (kHz) |
|---|---|
| Xanh lá | 44,1 / 48 |
| Xanh dương | 88,2 / 96 |
| Đỏ | 176,4 / 192 |
| Cyan | 352,8 / 384 |
| Vàng | 705,6 / 768 |
| Trắng | DSD |

Vậy PO100 PRO **trả lời được spike S1** (rate trên 48 kHz có tới thiết bị không). Giới hạn: đèn không phân biệt 44,1 với 48, 88,2 với 96, 176,4 với 192, và không nói gì về bit-perfect. Kết quả với PO100 cũng chỉ là bằng chứng cho PO100; SU-1 có thể được iOS xử lý khác (Likely giống, chưa kiểm chứng).

## 5. Session, volume, xử lý của hệ thống

| Mục | Kết luận |
|---|---|
| `.playback` + background "Audio" | Phát khi khoá máy (Confirmed) |
| `.measurement` | Giảm tối đa xử lý tín hiệu hệ thống (Confirmed); có giúp đường USB hay không: Unverified, cần A/B |
| `.longFormAudio` | Route chung với Music/Podcasts (Confirmed); ảnh hưởng tới rate: Unverified |
| `mixWithOthers` | Không bật |
| Hardware volume | DAC có Feature Unit thì iOS dùng ([TN3190](https://developer.apple.com/documentation/technotes/tn3190-usb-audio-device-design-considerations), Confirmed); không có thì có thể giảm volume số (Likely) |
| Async feedback | SU-1 dùng async, không vướng giới hạn adaptive (Confirmed theo TN3190) |

## 6. DSD / DoP

DoP đóng gói DSD vào PCM 24-bit, carrier = DSD rate / 16: DSD64 = 176,4 kHz, DSD128 = 352,8 kHz, DSD256 = 705,6 kHz. Mọi thay đổi mẫu (volume, resample, mix) phá marker và có thể phát ra nhiễu lớn.

Vì iOS không độc quyền thiết bị, âm thông báo trộn vào sẽ phá DoP. Đề xuất: DoP là tuỳ chọn thử nghiệm, bật theo từng DAC, **chỉ sau khi đo được**; mặc định DSD → PCM. DSD512 cần native DSD: không làm.

## 7. Spike bắt buộc (Gate 0)

Công cụ: [OutputProbeApp.swift](../prototypes/ios-output-probe/OutputProbeApp.swift) — **chưa compile, chưa chạy** (máy này không có Xcode).

| # | Thử | Ghi lại |
|---|---|---|
| S1 | Xin 44,1 → 192 kHz bằng RemoteIO và AVAudioEngine | Rate yêu cầu, rate đọc lại, rate đo ngoài |
| S2 | `.default` / `.measurement` / `.longFormAudio` | Khác biệt ở S1 |
| S3 | Rút/cắm DAC, cuộc gọi, thông báo, khoá máy | Route event, engine có tự dừng không |
| S4 | Volume hệ thống với SU-1 | Hardware hay số |
| S5 | Nguồn điện từ iPhone | Có cần hub cấp nguồn |

Cách làm S1: iPhone → adapter → PO100 PRO (UAC2); bấm từng rate trong app, ghi màu đèn. Không cần loa hay SU-1.

**Kết quả S1 quyết định sản phẩm:** nếu rate >48 kHz không tới được DAC, KutitPlay iOS chỉ có thể nói "phát file hi-res, đầu ra theo iOS", và mục tiêu Hi-End chuyển trọng tâm sang macOS.
