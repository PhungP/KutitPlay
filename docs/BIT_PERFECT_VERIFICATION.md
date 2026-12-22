# Chiến lược xác minh Bit-perfect

## 1. Nguyên tắc

1. Mỗi khái niệm là một trục riêng, không suy ra lẫn nhau.
2. Thiếu thông tin thì kết luận "Unknown", không đoán.
3. Sample rate khớp chỉ được gọi là "Rate matched".
4. Mọi biến đổi app biết được đều phải vào mô hình trạng thái.

| Trục | Giá trị | App tự biết trên iOS? |
|---|---|---|
| Native sample-rate output | khớp / lệch / không rõ | Một phần: chỉ rate của session |
| DSP bypass (trong app) | có / không | Có |
| Original PCM preserved (tới output của app) | có / không / không rõ | Có, nhờ test và cấu hình |
| Direct output / Exclusive USB | — | Luôn "Not Supported" |
| Bit-perfect | đã đo / chưa | **Không**; chỉ từ phép đo ngoài |

## 2. Bốn trạng thái

| Trạng thái | Điều kiện (tất cả phải đúng) |
|---|---|
| **Bit-perfect Verified** | Tổ hợp {model máy, bản iOS, bản engine, DAC, rate, bit depth} có hồ sơ đo ngoài đạt; DAC được app nhận diện đúng; route là USB; rate đọc lại khớp; volume 1.0; không DSP; không lỗi decode/underrun |
| **Original PCM Preserved** | App giao đúng mẫu nguồn cho hệ thống (lossless, không DSP, ≤ 24-bit); route USB; rate đọc lại khớp; volume 1.0. **Không** nói gì về phía sau app |
| **System Audio Processing** | Có bằng chứng biến đổi: rate lệch, Bluetooth, AirPlay, loa trong, nguồn lossy, DSD→PCM, DSP, nguồn 32-bit int qua đường float |
| **Unknown / Not Verified** | Mọi trường hợp còn lại, gồm volume < 1.0 (không biết là hardware hay số) |

Ghi chú:
- App có thể không đọc được VID/PID của DAC trên iOS (Unverified). Nếu chỉ nhận diện theo lời người dùng chọn, **không** cấp "Verified"; hiện "Original PCM Preserved" kèm "bạn đã chọn hồ sơ đã đo".
- Nâng bản iOS hoặc engine làm hồ sơ hết hiệu lực.
- Lần phát hành đầu gần như sẽ không có hồ sơ nào, nên không có nhãn Verified. Đó là đúng thiết kế.
- Chạm âm thông báo trong lúc phát: app không phát hiện được. Giới hạn này phải ghi trong màn hình Verification.

Màn hình Verification hiển thị ba nhóm: **App xác nhận**, **Hệ thống/thiết bị báo cáo**, **Chưa biết**; kèm phương pháp và ngày đo của hồ sơ.

## 3. Phương pháp kiểm chứng

| Lớp | Phương pháp | Chứng minh | Không chứng minh |
|---|---|---|---|
| L1 | Unit test decoder so từng mẫu | Decode trong app | Sau output của app |
| L2 | Capture buffer tại render callback | Đường dữ liệu trong app | Hệ thống, USB |
| L3a | USB protocol analyzer giữa iPhone và DAC | Payload, rate, alt setting thật tới DAC đó | Xử lý trong DAC |
| L3b | DAC có bit test (ví dụ RME ADI-2) | Pattern tới DAC đó nguyên vẹn | DAC khác |
| L3c | Interface USB→S/PDIF, ghi trên máy khác, so từng mẫu | iOS + USB với interface đó | SU-1 |
| — | Đèn/màn hình sample rate | Rate khớp | Bit-perfect |
| — | Đèn MQA của SU-1 | Gợi ý cho file MQA đó (Unverified) | Trường hợp tổng quát |

Chỉ L3 mới đủ để tạo hồ sơ "Verified".

### Tín hiệu đo
Nhiễu giả ngẫu nhiên có seed, 16 và 24-bit, mỗi rate 44,1–192 kHz, có các giá trị cực trị; đầu file có chuỗi đồng bộ để căn thời gian. **Phát ở full-scale: tháo tai nghe và loa khỏi DAC khi đo**, hoặc dùng bản pattern mức thấp chỉ đổi các bit thấp.

### Thiết bị đo
Đã có SMSL PO100 (bản thường): đèn màu cho biết nhóm sample rate, đủ cho spike S1, **không đủ** để cấp Verified. Cổng S/PDIF của nó mở đường cho L3c, nhưng MacBook Air M2 không có ngõ vào số nên còn thiếu bộ ghi S/PDIF. Để có L3, chọn thêm một: analyzer (L3a, mạnh nhất), DAC có bit test (L3b), hoặc interface có ngõ vào S/PDIF (L3c, dùng cùng PO100).

## 4. Mỗi phép thử ghi lại

Thiết bị, OS, bản app, file nguồn (hash), thiết bị ra, phương pháp, số mẫu khác nhau, giới hạn.
