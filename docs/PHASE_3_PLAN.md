# Kế hoạch: nguồn nhạc mạng và đám mây, hoàn thiện iOS

Yêu cầu của chủ dự án 22/12/2026: SMB, UPnP/DLNA, hoàn thiện bản iOS, iCloud, Google Drive, OneDrive, link Google Drive công khai.

| Mốc | Nội dung | Cần chủ dự án |
|---|---|---|
| N1 | **Phát trực tuyến** từ link công khai (Google Drive, link https trỏ thẳng tới file); nhập file từ app Tệp đọc có điều phối | Một link thật để thử |
| N1b | **Thư viện đám mây**: thêm thư mục Drive/OneDrive vào thư viện, **quét lười**: thêm vào chỉ liệt kê file (và ảnh `folder.jpg`); thẻ và ảnh nhúng đọc theo đoạn khi bài hiện trên màn hình hoặc được phát (chủ dự án chọn 22/12/2026). **Chủ dự án báo chạy tốt trên iPhone (chưa rõ đã thử cả Drive lẫn OneDrive)** | Xong |
| N2 | iCloud Drive, SMB, Google Drive, OneDrive qua app Tệp: file chưa tải về, mất mạng, tải trước khi phát. **Đã viết 23/12/2026, chưa thử với iCloud hay máy chủ thật**: quét không tải file chưa có trên máy; bấm phát thì tải rồi phát; bài kế được tải trước; nhạc trực tuyến thử lại khi mạng chập chờn, lỗi thì bấm phát để tiếp từ chỗ dừng | Thử với tài khoản và máy chủ thật |
| N3 | Màn hình thông tin âm thanh, ảnh bìa nét hơn, VoiceOver, tiếng Anh. **Đã viết 23/12/2026: thông tin âm thanh, ảnh bìa 1200 px (file cũ được đọc lại), thêm nhãn VoiceOver. Tiếng Anh theo ngôn ngữ của máy (chuỗi trong `Resources/en.lproj`; thêm chữ mới thì thêm bản dịch ở đó). Chưa kiểm tra bằng VoiceOver thật** | — |
| N4 | **Máy chủ NAS/UPnP (DLNA)**: quét mạng (hỏi từng địa chỉ, không cần entitlement multicast) hoặc nhập IP, duyệt thư mục, phát trực tuyến. **Đã viết 23/12/2026, mới thử với máy chủ giả lập trên Simulator.** Thêm được thư mục vào thư viện theo thông tin máy chủ cung cấp (không đọc thẻ trong file). **Phát ra loa/streamer (UPnP AVTransport), viết 23/12/2026:** tìm loa, gửi bài từ máy chủ NAS/UPnP, phát/tạm dừng/chuyển bài/tua, chỉnh âm lượng loa (chỉ khi người dùng chạm), nối lại khi mở lại app. Chủ dự án báo chạy tốt trên JBL L75ms. Điều khiển từ màn hình khoá và gửi sẵn bài kế (`SetNextAVTransportURI`): đã viết, chưa thử với loa thật | Thử với NAS thật |
| N5 | Đăng nhập Google Drive, OneDrive ngay trong app; phát trực tuyến, kể cả mục "Được chia sẻ với tôi". **Đã viết 22/12/2026. Chủ dự án thử phát trực tuyến trên iPhone: phát tốt.** Chưa xác nhận riêng từng nguồn (Drive, "Được chia sẻ với tôi", OneDrive, link) | Đăng ký API: [hướng dẫn](CLOUD_SETUP.md) |

## Giới hạn đã biết

- Phổ tần (màn "Thông tin âm thanh") là spectrogram kiểu Spek trên toàn bộ file, thang 0 đến -120 dB, trộn hai kênh làm một. Bài trực tuyến chỉ đo khi bấm "Tính phổ tần" và phải tải hết file.
- Ẩn thư mục ghi theo đường dẫn: đổi tên thư mục ở nguồn thì nó hiện lại. Trong "Được chia sẻ với tôi", chỉ ẩn được ngay khi duyệt ở cấp đầu; cấp sâu hơn ẩn trong mục Thư mục của thư viện.
- Link đã lưu: mọi link https tới file nhạc đều lưu được; chỉ link Google Drive thêm được vào thư viện, và cần đăng nhập hoặc API key.
- Quét thư mục đám mây: thư mục con không mở được thì bỏ qua, và lần quét đó không xoá bài nào. Chưa thử với "Được chia sẻ với tôi" trên tài khoản thật.
- Nguồn trong mạng (máy chủ NAS/UPnP, thư mục SMB thêm qua app Tệp) không trả lời thì nhạc của nó tạm ẩn khỏi thư viện; playlist vẫn giữ. Kiểm tra khi mở app, khi mạng đổi và mỗi 30 giây. Nhạc đám mây không bị ẩn khi mất Internet. Chưa thử với thư mục SMB thật.
- Link Google Drive không cần đăng nhập dùng địa chỉ tải không thuộc API chính thức, Google có thể đổi. Cách chính thức (Drive API) cần API key.
- Link **thư mục** Drive cần API key hoặc đăng nhập.
- Theo yêu cầu 22/12/2026, nhạc đám mây **phát trực tuyến**: đệm trong bộ nhớ, không ghi ra đĩa, cùng đường giải mã với file trên máy (test so từng mẫu WAV, AIFF, ALAC, FLAC).
- Mọi bài trực tuyến chưa phát liền mạch với bài kế.
- Phát ra loa: chỉ gửi được bài từ máy chủ NAS/UPnP (file trên máy cần app tự chạy máy chủ HTTP, chưa làm). Khi app bị iOS tạm ngưng (khoá máy), loa chỉ sang được một bài đã gửi sẵn rồi dừng; loa không nhận bài kế thì dừng sau bài đang phát. Màn hình khoá chỉ hiện khi trước đó app đã phát nhạc trên máy trong lần mở này (chưa kiểm chứng trên máy thật). Đang phát ra loa mà chọn bài khác thì bài đó phát trên iPhone và loa dừng.
- Thư mục SMB chỉ thêm được qua app Tệp: iOS không có API SMB công khai cho app.
- Bài mở thẳng từ màn hình duyệt hoặc từ link (chưa thêm vào thư viện) không có thẻ, ảnh bìa, yêu thích, playlist, khôi phục hàng đợi.
- Bài đám mây chưa được xem hay phát chỉ có tên file và tên thư mục, nên chưa tìm được theo nghệ sĩ hay thể loại.
- Thư viện đám mây chỉ quét lại khi bấm "Quét lại" hoặc kéo để làm mới, không tự quét khi mở app.
- Google xếp quyền đọc toàn bộ Drive vào loại hạn chế. Chủ dự án chọn đăng nhập trong app, người dùng tự đăng ký API (22/12/2026), không phụ thuộc app Drive/OneDrive cài trên máy.
- Chưa kiểm chứng: app Tệp có cho chọn **thư mục** của Google Drive và OneDrive hay không (chọn file thì thường được).

## Google Cast

- SDK chính thức `google-cast-ios-sdk` 4.8.6 (bản dynamic, qua Swift Package), kèm `gtm-session-fetcher`. Chủ dự án đồng ý tải ngày 2026-12-23. Đây là phụ thuộc đóng, theo điều khoản Google Cast SDK.
- Dùng Default Media Receiver (không cần đăng ký) và nút Cast chính thức. SDK chỉ khởi động khi nút Cast được hiện hoặc khi lần trước đang phát ra loa Cast. Đã tắt analytics logging; SDK vẫn thu dữ liệu chẩn đoán và sử dụng, cần khai trong App Privacy.
- Thiết bị tự giữ hàng đợi (gửi tối đa khoảng 50 bài mỗi lần), tự tải file qua HTTP/HTTPS. Chưa phát được file trong máy; link có kèm khoá API hoặc token không được gửi.
- **Confirmed** (chủ dự án thử trên thiết bị thật, 2026-12-25): phát ra loa Cast tốt.
- **Unverified:** tự sang bài khi khoá máy, nối lại sau khi đóng app, chuyển giữa hai thiết bị Cast.

## AirPlay

- Dùng `AVRoutePickerView` của Apple; app vẫn phát qua RemoteIO, hệ thống gửi đi. Không phải chế độ đệm dài của AirPlay 2.
- Đổi đầu ra thì tạm dừng, không tự phát lại (quy tắc an toàn âm lượng). Không bao giờ gắn bit-perfect.
- **Confirmed** (chủ dự án thử trên loa thật, 2026-12-25): phát ra loa AirPlay tốt.

## Nguồn ảnh bìa

- MusicBrainz + Cover Art Archive, iTunes Search API, Deezer. Ba nguồn được hỏi cùng lúc, gộp một danh sách. Mở màn tìm là gửi ngay từ khoá lấy từ thông tin bài (thử tối đa 3 gợi ý); mỗi dòng ghi kích thước ảnh.
- **Rủi ro điều khoản**, đọc ngày 2026-12-25, chủ dự án vẫn yêu cầu thêm:
  - Apple: ảnh chỉ được dùng để quảng bá nội dung trên cửa hàng, kèm huy hiệu dẫn đến nơi mua ([Search API](https://performance-partners.apple.com/search-api)).
  - Deezer: không được tạo bản sao cục bộ nội dung, chỉ dùng phi thương mại, cần được duyệt ([điều khoản](https://developers.deezer.com/termsofuse)).
- **Trước khi phát hành công khai:** gỡ hai nguồn này hoặc xin phép bằng văn bản.

## iPhone chuyển nhạc cho loa (`PhoneServer`)

- Dùng khi loa không tự tải được: file trong máy, Drive/OneDrive có đăng nhập, link cần khoá; với UPnP thêm link HTTPS. NAS vẫn để loa tải thẳng.
- Địa chỉ ngẫu nhiên cho từng bài trong danh sách đang gửi; không đi qua mạng di động; token và khoá ở lại trên máy; tắt khi thôi phát ra loa.
- **Confirmed** (chủ dự án, 2026-12-26): JBL L75ms phát được qua UPnP nhạc từ iPhone.
- **Unverified:** nhạc Drive/OneDrive và Cast qua đường này; tua, sang bài; khoá máy hoặc rời app (iOS tạm ngưng app); app bị đóng hẳn thì địa chỉ cũ mất.
