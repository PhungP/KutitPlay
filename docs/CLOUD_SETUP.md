# Thiết lập Google Drive và OneDrive

App không kèm khoá API nào. Người dùng tự đăng ký và điền trong **+ → Google Drive, OneDrive → Thiết lập API**.
Thông tin và token được lưu trong Keychain trên máy. Tên các mục trên trang của Google và Microsoft có thể đã đổi.

## Google Drive

1. Vào <https://console.cloud.google.com>, tạo một project.
2. **APIs & Services → Library**: bật **Google Drive API**.
3. **Link thư mục công khai** (không đăng nhập): **Credentials → Create credentials → API key**.
   Nên giới hạn key: chỉ Drive API, và ứng dụng iOS `com.kutitplay.app`. Điền vào ô **API key**.
4. **Đăng nhập Drive của mình**:
   - **OAuth consent screen**: loại External, thêm email của bạn vào **Test users**.
   - **Credentials → Create credentials → OAuth client ID**, loại **iOS**, bundle ID `com.kutitplay.app`.
   - Điền **Client ID** vào app. Loại iOS không có khoá bí mật, để trống ô đó.

Khi project còn ở trạng thái **Testing**, Google cho phiên đăng nhập hết hạn sau 7 ngày. Phát hành cho người khác
dùng chung một client thì quyền `drive.readonly` phải qua thẩm định của Google.

## OneDrive

1. Vào <https://entra.microsoft.com> → **App registrations → New registration**.
2. Chọn hỗ trợ tài khoản tổ chức và tài khoản cá nhân Microsoft.
3. **Authentication → Add a platform → Mobile and desktop applications**, redirect URI `kutitplay://auth`.
4. **API permissions**: Microsoft Graph, delegated, `Files.Read` và `offline_access`.
5. Điền **Application (client) ID** vào app. Để trống khoá bí mật: Microsoft từ chối khoá bí mật từ app di động.

## Giới hạn

- Chủ dự án báo phát trực tuyến tốt (22/12/2026); đăng nhập Google và OneDrive **chưa được xác nhận riêng**.
- Nhạc được phát trực tuyến, cần mạng trong lúc nghe. Trên dữ liệu di động sẽ tốn dung lượng như tải cả file.
- Link thư mục OneDrive chưa hỗ trợ: đăng nhập rồi duyệt tới thư mục.
- Khoá bí mật nếu điền vào chỉ nằm trên máy của người dùng.
