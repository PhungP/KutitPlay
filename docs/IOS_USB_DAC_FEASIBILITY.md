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
| SMSL PO100 (**bản thường**, không phải PRO) | Bộ chuyển USB-C → quang/đồng trục, không có DAC analog. Cắm vào iPhone chưa sáng đèn (22/12/2026, cách nối chưa xác nhận) |
| SMSL SU-1 | DAC, không báo rate |
| iPhone 14 Plus, iOS 26 | Cổng Lightning: cần adapter Lightning → USB (nên dùng loại "USB 3 Camera Adapter" có cấp nguồn) |
| MacBook Air M2, macOS 15.8.5 | Máy build |
| "iPad 4" | Chưa rõ đời. iPad thế hệ 4 (2012) không chạy được iOS 17 |

PO100 bản thường: chưa đọc được manual của hãng. Theo [HiFiGo](https://hifigo.com/blogs/news/s-m-s-l-po100-latest-usb-type-c-digital-audio-interface) (nguồn thứ cấp): 44,1–192 kHz, 16/24-bit, DoP64; đèn xanh dương cho 44,1/48, đỏ cho 88,2–192 và DSD; dùng được với iOS. Nguồn khác ghi màu khác (xanh lá / xanh dương / đỏ), nên **hiệu chuẩn màu trên Mac trước** (Audio MIDI Setup, đổi từng rate, ghi màu). Đèn chỉ trả lời được rate trên 48 kHz có tới hay không, không chứng minh bit-perfect.

**Đo trên MacBook Air M2, macOS 15.8.5 (22/12/2026, `prototypes/macos-device-probe`)** — Confirmed cho những gì thiết bị **khai báo** qua Core Audio:

- Tên `SMSL USB AUDIO`, USB VID `0x152a`, PID `0x85dd`, firmware 3.84, High Speed.
- Sample rate: 44,1 / 48 / 88,2 / 96 / 176,4 / 192 / 352,8 / 384 / 705,6 / 768 kHz.
- Physical format: int 24-bit và 32-bit, 2 kênh, có cả dạng non-mixable.

Danh sách này rộng hơn số của HiFiGo ở trên (192 kHz, 24-bit). Khai báo qua USB không chứng minh cổng quang/đồng trục xuất được các rate cao, cũng không chứng minh bit-perfect.

**Đèn LED (chủ dự án quan sát trên Mac, 22/12/2026):** màu đổi theo sample rate đúng như sách hướng dẫn, nên dùng được làm chỉ báo nhóm rate cho S1. Chủ dự án chưa có Lightning to USB Camera Adapter, nên S1 trên iPhone **đang chờ cáp**.

**Chạy thử app đo trên loa trong (iPhone 14 Plus, iOS 26.2.1, 22/12/2026)** — Confirmed cho route `Speaker`, không nói gì về USB:

- RemoteIO xin 44,1 / 48 / 96 / 192 kHz và AVAudioEngine xin 44,1 / 96 / 192 kHz: session luôn đọc lại 48 kHz, dù `preferredSampleRate` giữ đúng số đã xin.
- Đầu ra RemoteIO đọc lại 48 kHz, 32-bit, format flags 41 (float, packed, non-interleaved).

**Bài đổi rate trên Mac (`prototypes/macos-rate-switch`, 22/12/2026)**:

- App giành được hog mode, đổi 44,1 / 48 / 88,2 / 96 kHz thành công (đọc lại khớp), rồi trả rate cũ và nhả quyền.
- 176,4 kHz trở lên bị từ chối (`!dat`). Lần cắm này macOS thấy PO100 ở **Full Speed (12 Mb/s)** và chỉ khai báo tối đa 96 kHz; lần đo trước là High Speed (480 Mb/s), tối đa 768 kHz. Nguyên nhân (cổng, cáp hay tiếp xúc): **chưa xác định**.
- Cắm lại (cổng như lần đầu): High Speed, và **cả 8 mức 44,1 → 384 kHz đều đổi được**, đọc lại khớp, trong hog mode. Đèn không được theo dõi trong lần chạy này. Chưa đo bằng tín hiệu; 705,6 và 768 kHz chưa thử.
- Hệ quả cho thiết kế: phải đọc lại danh sách rate mỗi lần thiết bị được cắm, không lưu cố định theo VID/PID.

**Đèn PO100 trên iPhone 15 Pro Max (chủ dự án quan sát, 30/12/2026)** — iOS 26.2.1, cổng USB-C, KutitPlay (RemoteIO), file thử 1 kHz 24-bit −40 dBFS:

| Tần số của file | Màu đèn |
|---|---|
| 44,1 / 48 kHz | Xanh lá |
| 88,2 / 96 kHz | Xanh dương |
| 176,4 / 192 kHz | Đỏ |

- **Confirmed** cho tổ hợp này: PO100 nhận ba nhóm tần số khác nhau, tức iOS **không** giới hạn đường USB này ở 44,1/48 kHz.
- **Confirmed** (chủ dự án báo, đọc trên màn Thông tin âm thanh): "Tần số hệ thống báo" đúng bằng tần số của file ở 88,2 và 96 kHz, hai mức được hỏi riêng. Các mức còn lại chưa có báo cáo từng giá trị.
- **Unverified:** bit depth gửi qua USB, và tính bit-perfect (chưa có phép đo ngoài).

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

Công cụ: [OutputProbeApp.swift](../prototypes/ios-output-probe/OutputProbeApp.swift) — đã chạy trên iPhone 14 Plus với loa trong (22/12/2026), **chưa thử với USB DAC**.

| # | Thử | Ghi lại |
|---|---|---|
| S1 | Xin 44,1 → 192 kHz bằng RemoteIO và AVAudioEngine | Rate yêu cầu, rate đọc lại, rate đo ngoài |
| S2 | `.default` / `.measurement` / `.longFormAudio` | Khác biệt ở S1 |
| S3 | Rút/cắm DAC, cuộc gọi, thông báo, khoá máy | Route event, engine có tự dừng không |
| S4 | Volume hệ thống với SU-1 | Hardware hay số |
| S5 | Nguồn điện từ iPhone | Có cần hub cấp nguồn |

Cách làm S1: iPhone → Lightning to USB Camera Adapter → cáp USB-A sang USB-C → PO100; bấm từng rate trong app, ghi màu đèn. Không cần loa hay SU-1.

**Kết quả S1 quyết định sản phẩm:** nếu rate >48 kHz không tới được DAC, KutitPlay iOS chỉ có thể nói "phát file hi-res, đầu ra theo iOS", và mục tiêu Hi-End chuyển trọng tâm sang macOS.
