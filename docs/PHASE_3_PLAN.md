# Kế hoạch: nguồn nhạc mạng và đám mây, hoàn thiện iOS

Yêu cầu của chủ dự án 22/12/2026: SMB, UPnP/DLNA, hoàn thiện bản iOS, iCloud, Google Drive, OneDrive, link Google Drive công khai.

| Mốc | Nội dung | Cần chủ dự án |
|---|---|---|
| N1 | **Phát trực tuyến** từ link công khai (Google Drive, link https trỏ thẳng tới file); nhập file từ app Tệp đọc có điều phối | Một link thật để thử |
| N1b | **Thư viện đám mây**: thêm thư mục Drive/OneDrive vào thư viện, **quét lười**: thêm vào chỉ liệt kê file (và ảnh `folder.jpg`); thẻ và ảnh nhúng đọc theo đoạn khi bài hiện trên màn hình hoặc được phát (chủ dự án chọn 22/12/2026). **Chủ dự án báo chạy tốt trên iPhone (chưa rõ đã thử cả Drive lẫn OneDrive)** | Xong |
| N2 | iCloud Drive, SMB, Google Drive, OneDrive qua app Tệp: file chưa tải về, mất mạng, tải trước khi phát | Thử với tài khoản và máy chủ thật |
| N3 | Màn hình thông tin âm thanh, ảnh bìa nét hơn, VoiceOver, tiếng Anh | — |
| N4 | UPnP/DLNA: nhập địa chỉ thiết bị bằng tay trước; tự dò cần entitlement multicast | Model loa/streamer; xin entitlement với Apple |
| N5 | Đăng nhập Google Drive, OneDrive ngay trong app; phát trực tuyến, kể cả mục "Được chia sẻ với tôi". **Đã viết 22/12/2026. Chủ dự án thử phát trực tuyến trên iPhone: phát tốt.** Chưa xác nhận riêng từng nguồn (Drive, "Được chia sẻ với tôi", OneDrive, link) | Đăng ký API: [hướng dẫn](CLOUD_SETUP.md) |

## Giới hạn đã biết

- Link Google Drive không cần đăng nhập dùng địa chỉ tải không thuộc API chính thức, Google có thể đổi. Cách chính thức (Drive API) cần API key.
- Link **thư mục** Drive cần API key hoặc đăng nhập.
- Theo yêu cầu 22/12/2026, nhạc đám mây **phát trực tuyến**: đệm trong bộ nhớ, không ghi ra đĩa, cùng đường giải mã với file trên máy (test so từng mẫu WAV, AIFF, ALAC, FLAC).
- Mọi bài trực tuyến chưa phát liền mạch với bài kế.
- Bài mở thẳng từ màn hình duyệt hoặc từ link (chưa thêm vào thư viện) không có thẻ, ảnh bìa, yêu thích, playlist, khôi phục hàng đợi.
- Bài đám mây chưa được xem hay phát chỉ có tên file và tên thư mục, nên chưa tìm được theo nghệ sĩ hay thể loại.
- Thư viện đám mây chỉ quét lại khi bấm "Quét lại" hoặc kéo để làm mới, không tự quét khi mở app.
- Google xếp quyền đọc toàn bộ Drive vào loại hạn chế. Chủ dự án chọn đăng nhập trong app, người dùng tự đăng ký API (22/12/2026), không phụ thuộc app Drive/OneDrive cài trên máy.
- Chưa kiểm chứng: app Tệp có cho chọn **thư mục** của Google Drive và OneDrive hay không (chọn file thì thường được).
