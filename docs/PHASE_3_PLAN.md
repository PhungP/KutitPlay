# Kế hoạch: nguồn nhạc mạng và đám mây, hoàn thiện iOS

Yêu cầu của chủ dự án 22/12/2026: SMB, UPnP/DLNA, hoàn thiện bản iOS, iCloud, Google Drive, OneDrive, link Google Drive công khai.

| Mốc | Nội dung | Cần chủ dự án |
|---|---|---|
| N1 | **Phát trực tuyến** từ link công khai (Google Drive, link https trỏ thẳng tới file); nhập file từ app Tệp đọc có điều phối | Một link thật để thử |
| N2 | iCloud Drive, SMB, Google Drive, OneDrive qua app Tệp: file chưa tải về, mất mạng, tải trước khi phát | Thử với tài khoản và máy chủ thật |
| N3 | Màn hình thông tin âm thanh, ảnh bìa nét hơn, VoiceOver, tiếng Anh | — |
| N4 | UPnP/DLNA: nhập địa chỉ thiết bị bằng tay trước; tự dò cần entitlement multicast | Model loa/streamer; xin entitlement với Apple |
| N5 | Đăng nhập Google Drive, OneDrive ngay trong app; phát trực tuyến, kể cả mục "Được chia sẻ với tôi". **Đã viết 22/12/2026. Chủ dự án thử phát trực tuyến trên iPhone: phát tốt.** Chưa xác nhận riêng từng nguồn (Drive, "Được chia sẻ với tôi", OneDrive, link) | Đăng ký API: [hướng dẫn](CLOUD_SETUP.md) |

## Giới hạn đã biết

- Link Google Drive không cần đăng nhập dùng địa chỉ tải không thuộc API chính thức, Google có thể đổi. Cách chính thức (Drive API) cần API key.
- Link **thư mục** Drive cần API key hoặc đăng nhập.
- Theo yêu cầu 22/12/2026, nhạc đám mây **phát trực tuyến**: đệm trong bộ nhớ, không ghi ra đĩa, cùng đường giải mã với file trên máy (test so từng mẫu WAV, AIFF, ALAC, FLAC).
- Bài trực tuyến chưa có: liền mạch với bài kế, yêu thích, playlist, khôi phục hàng đợi sau khi mở lại app, thẻ và ảnh bìa (tên bài lấy từ tên file).
- Google xếp quyền đọc toàn bộ Drive vào loại hạn chế. Chủ dự án chọn đăng nhập trong app, người dùng tự đăng ký API (22/12/2026), không phụ thuộc app Drive/OneDrive cài trên máy.
- Chưa kiểm chứng: app Tệp có cho chọn **thư mục** của Google Drive và OneDrive hay không (chọn file thì thường được).
