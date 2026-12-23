import CryptoKit
import Foundation

public enum CloudProvider: String, Codable, Sendable, CaseIterable, Identifiable {
    case googleDrive, oneDrive

    public var id: String { rawValue }
    public var name: String { self == .googleDrive ? "Google Drive" : "OneDrive" }
}

/// What the user registered with the provider. Nothing is built into the app.
public struct CloudCredentials: Codable, Sendable, Equatable {
    public var clientID = ""
    /// Public (mobile) clients have none; sent only when filled in.
    public var clientSecret = ""
    /// Google only: lists publicly shared folders without signing in.
    public var apiKey = ""

    public init(clientID: String = "", clientSecret: String = "", apiKey: String = "") {
        self.clientID = clientID
        self.clientSecret = clientSecret
        self.apiKey = apiKey
    }

    public var trimmed: CloudCredentials {
        func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        return CloudCredentials(clientID: trim(clientID), clientSecret: trim(clientSecret), apiKey: trim(apiKey))
    }
}

public struct CloudToken: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String?
    public var expires: Date
}

public struct CloudItem: Sendable, Equatable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let isFolder: Bool
    public let size: Int64?
    /// Needed by some older Google links.
    public let resourceKey: String?
    public var modified: Date? = nil

    public init(id: String, name: String, isFolder: Bool, size: Int64? = nil, resourceKey: String? = nil) {
        self.id = id
        self.name = name
        self.isFolder = isFolder
        self.size = size
        self.resourceKey = resourceKey
    }

    /// A name that cannot leave the folder it is saved in.
    public var fileName: String {
        let clean = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return String(clean.drop { $0 == "." })
    }
}

public enum CloudAuth: Sendable, Equatable {
    case bearer(String)
    case apiKey(String)
}

public enum CloudError: Error, Equatable, LocalizedError {
    case invalidClientID
    case signIn(String)
    case server(Int, String)
    case badResponse

    public var errorDescription: String? {
        switch self {
        case .invalidClientID: String(localized: "Client ID Google phải có đuôi .apps.googleusercontent.com")
        case .signIn(let reason): String(localized: "Đăng nhập không thành công: \(reason)")
        case .server(let status, let message): String(localized: "Máy chủ báo lỗi \(status): \(message)")
        case .badResponse: String(localized: "Máy chủ trả về dữ liệu không đọc được")
        }
    }
}

/// Builds requests and reads answers for Drive v3 and Microsoft Graph. No I/O.
public enum CloudAPI {
    private static let googleSuffix = ".apps.googleusercontent.com"
    private static let folderType = "application/vnd.google-apps.folder"
    private static let shortcutType = "application/vnd.google-apps.shortcut"
    /// Stands for Google Drive's "Shared with me", which is a query rather than a folder.
    public static let sharedWithMeID = "sharedWithMe"
    /// Stands for the single files the user kept from Drive links.
    public static let savedLinksID = "savedLinks"

    public static func callbackScheme(_ provider: CloudProvider, clientID: String) throws -> String {
        guard provider == .googleDrive else { return "kutitplay" }
        guard clientID.hasSuffix(googleSuffix), clientID.count > googleSuffix.count else {
            throw CloudError.invalidClientID
        }
        // Google's iOS clients redirect to the reversed client ID.
        return "com.googleusercontent.apps." + clientID.dropLast(googleSuffix.count)
    }

    public static func redirectURI(_ provider: CloudProvider, clientID: String) throws -> String {
        let scheme = try callbackScheme(provider, clientID: clientID)
        return provider == .googleDrive ? "\(scheme):/oauth2redirect" : "\(scheme)://auth"
    }

    public static func challenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func authorizationURL(_ provider: CloudProvider, _ credentials: CloudCredentials,
                                        state: String, verifier: String) throws -> URL {
        var parts = URLComponents(string: provider == .googleDrive
            ? "https://accounts.google.com/o/oauth2/v2/auth"
            : "https://login.microsoftonline.com/common/oauth2/v2.0/authorize")!
        parts.queryItems = [
            URLQueryItem(name: "client_id", value: credentials.clientID),
            URLQueryItem(name: "redirect_uri", value: try redirectURI(provider, clientID: credentials.clientID)),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: provider == .googleDrive
                ? "https://www.googleapis.com/auth/drive.readonly" : "Files.Read offline_access"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge(for: verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        return parts.url!
    }

    public static func code(from callback: URL, state: String) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if let error = value("error") { throw CloudError.signIn(error) }
        guard value("state") == state, let code = value("code") else { throw CloudError.signIn(String(localized: "phản hồi không hợp lệ")) }
        return code
    }

    public static func tokenRequest(_ provider: CloudProvider, _ credentials: CloudCredentials,
                                    code: String, verifier: String) throws -> URLRequest {
        post(provider, credentials, [
            "grant_type": "authorization_code", "code": code, "code_verifier": verifier,
            "redirect_uri": try redirectURI(provider, clientID: credentials.clientID),
        ])
    }

    public static func refreshRequest(_ provider: CloudProvider, _ credentials: CloudCredentials,
                                      refreshToken: String) -> URLRequest {
        post(provider, credentials, ["grant_type": "refresh_token", "refresh_token": refreshToken])
    }

    private static func post(_ provider: CloudProvider, _ credentials: CloudCredentials,
                             _ fields: [String: String]) -> URLRequest {
        var fields = fields
        fields["client_id"] = credentials.clientID
        if !credentials.clientSecret.isEmpty { fields["client_secret"] = credentials.clientSecret }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        var request = URLRequest(url: URL(string: provider == .googleDrive
            ? "https://oauth2.googleapis.com/token"
            : "https://login.microsoftonline.com/common/oauth2/v2.0/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(fields.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed)!)" }
            .joined(separator: "&").utf8)
        return request
    }

    /// `previous` keeps the refresh token when the answer does not repeat it.
    public static func token(from data: Data, now: Date, previous: String? = nil) throws -> CloudToken {
        struct Answer: Decodable { let access_token: String; let refresh_token: String?; let expires_in: Double }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw CloudError.badResponse }
        return CloudToken(accessToken: answer.access_token, refreshToken: answer.refresh_token ?? previous,
                          expires: now.addingTimeInterval(answer.expires_in))
    }

    /// `folder` nil is the top of the drive. `page` comes from the previous answer.
    public static func listRequest(_ provider: CloudProvider, folder: CloudItem?, page: String?,
                                   auth: CloudAuth) -> URLRequest {
        if provider == .oneDrive {
            if let page, let url = URL(string: page), url.host == "graph.microsoft.com" {
                return authorized(url, auth, folder)
            }
            let item = folder.map { "items/\(escaped($0.id))" } ?? "root"
            return authorized(URL(string:
                "https://graph.microsoft.com/v1.0/me/drive/\(item)/children?$top=200")!, auth, folder)
        }
        var parts = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
        let parent = (folder?.id ?? "root").replacingOccurrences(of: "'", with: "")
        parts.queryItems = [
            URLQueryItem(name: "q", value: (parent == sharedWithMeID ? "sharedWithMe = true"
                : "'\(parent)' in parents") + " and trashed = false"),
            URLQueryItem(name: "fields", value: "nextPageToken,files(id,name,mimeType,size,resourceKey,modifiedTime,"
                + "shortcutDetails(targetId,targetMimeType,targetResourceKey))"),
            URLQueryItem(name: "pageSize", value: "1000"),
            URLQueryItem(name: "orderBy", value: "folder,name"),
            URLQueryItem(name: "supportsAllDrives", value: "true"),
            URLQueryItem(name: "includeItemsFromAllDrives", value: "true"),
        ]
        if let page { parts.queryItems?.append(URLQueryItem(name: "pageToken", value: page)) }
        return authorized(parts.url!, auth, folder)
    }

    public static func downloadRequest(_ provider: CloudProvider, _ item: CloudItem, auth: CloudAuth) -> URLRequest {
        let url = provider == .googleDrive
            ? "https://www.googleapis.com/drive/v3/files/\(escaped(item.id))?alt=media&supportsAllDrives=true"
            : "https://graph.microsoft.com/v1.0/me/drive/items/\(escaped(item.id))/content"
        return authorized(URL(string: url)!, auth, item)
    }

    /// The name of one Google Drive file, for a pasted link.
    public static func metadataRequest(_ item: CloudItem, auth: CloudAuth) -> URLRequest {
        authorized(URL(string: "https://www.googleapis.com/drive/v3/files/\(escaped(item.id))"
            + "?fields=name&supportsAllDrives=true")!, auth, item)
    }

    public static func name(from data: Data) throws -> String {
        struct Answer: Decodable { let name: String }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw CloudError.badResponse }
        return answer.name
    }

    public static func list(_ provider: CloudProvider, from data: Data) throws -> (items: [CloudItem], next: String?) {
        struct Google: Decodable {
            struct File: Decodable {
                struct Shortcut: Decodable {
                    let targetId: String, targetMimeType: String
                    let targetResourceKey: String?
                }
                let id: String, name: String, mimeType: String
                let size: String?, resourceKey: String?, modifiedTime: String?
                let shortcutDetails: Shortcut?
            }
            let files: [File]
            let nextPageToken: String?
        }
        struct Graph: Decodable {
            struct Item: Decodable {
                struct Folder: Decodable {}
                let id: String, name: String
                let size: Int64?
                let folder: Folder?
                let lastModifiedDateTime: String?
            }
            let value: [Item]
            let next: String?
            enum CodingKeys: String, CodingKey { case value, next = "@odata.nextLink" }
        }
        do {
            if provider == .googleDrive {
                let answer = try JSONDecoder().decode(Google.self, from: data)
                return (answer.files.map { file in
                    // A shortcut stands for its target.
                    if file.mimeType == shortcutType, let target = file.shortcutDetails {
                        return CloudItem(id: target.targetId, name: file.name,
                                         isFolder: target.targetMimeType == folderType,
                                         resourceKey: target.targetResourceKey)
                    }
                    var item = CloudItem(id: file.id, name: file.name, isFolder: file.mimeType == folderType,
                                         size: file.size.flatMap { Int64($0) }, resourceKey: file.resourceKey)
                    item.modified = date(file.modifiedTime)
                    return item
                }, answer.nextPageToken)
            }
            let answer = try JSONDecoder().decode(Graph.self, from: data)
            return (answer.value.map {
                var item = CloudItem(id: $0.id, name: $0.name, isFolder: $0.folder != nil, size: $0.size)
                item.modified = date($0.lastModifiedDateTime)
                return item
            }, answer.next)
        } catch {
            throw CloudError.badResponse
        }
    }

    private static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let precise = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        return (try? precise.parse(text)) ?? (try? Date.ISO8601FormatStyle().parse(text))
    }

    /// The short reason inside an error answer of either provider.
    public static func errorMessage(from data: Data) -> String {
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        if let error = json?["error"] as? [String: Any], let message = error["message"] as? String { return message }
        return (json?["error_description"] as? String) ?? (json?["error"] as? String) ?? ""
    }

    private static func escaped(_ id: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_!")
        return id.addingPercentEncoding(withAllowedCharacters: allowed)!
    }

    private static func authorized(_ url: URL, _ auth: CloudAuth, _ item: CloudItem?) -> URLRequest {
        var url = url
        if case .apiKey(let key) = auth { url.append(queryItems: [URLQueryItem(name: "key", value: key)]) }
        var request = URLRequest(url: url)
        if case .bearer(let token) = auth { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let item, let key = item.resourceKey {
            request.setValue("\(item.id)/\(key)", forHTTPHeaderField: "X-Goog-Drive-Resource-Keys")
        }
        return request
    }
}
