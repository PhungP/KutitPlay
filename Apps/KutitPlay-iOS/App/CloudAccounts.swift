import AuthenticationServices
import Foundation
import KutitCore
import Observation
import Security
import UIKit

/// The user's own API registrations and sign-in tokens. Everything is kept in the Keychain.
@MainActor
@Observable
final class CloudAccounts {
    private(set) var credentials: [CloudProvider: CloudCredentials] = [:]
    private(set) var signedIn: Set<CloudProvider> = []
    @ObservationIgnored private var tokens: [CloudProvider: CloudToken] = [:]
    @ObservationIgnored private var session: ASWebAuthenticationSession?
    @ObservationIgnored private let anchor = Anchor()

    init() {
        for provider in CloudProvider.allCases {
            credentials[provider] = Keychain.read("credentials.\(provider.rawValue)")
            tokens[provider] = Keychain.read("token.\(provider.rawValue)")
            if tokens[provider] != nil { signedIn.insert(provider) }
        }
    }

    /// Changing the client signs out: a token belongs to the client that got it.
    func save(_ new: CloudCredentials, for provider: CloudProvider) throws {
        let new = new.trimmed
        if new.clientID != credentials[provider]?.clientID { signOut(provider) }
        try Keychain.write(new, "credentials.\(provider.rawValue)")
        credentials[provider] = new
    }

    func signOut(_ provider: CloudProvider) {
        Keychain.delete("token.\(provider.rawValue)")
        tokens[provider] = nil
        signedIn.remove(provider)
    }

    /// Opens the provider's own page; the app never sees the password.
    func signIn(_ provider: CloudProvider) async throws {
        let client = credentials[provider] ?? CloudCredentials()
        guard !client.clientID.isEmpty else { throw CloudError.signIn(String(localized: "chưa nhập Client ID")) }
        let state = UUID().uuidString
        let verifier = UUID().uuidString + UUID().uuidString
        let url = try CloudAPI.authorizationURL(provider, client, state: state, verifier: verifier)
        let scheme = try CloudAPI.callbackScheme(provider, clientID: client.clientID)
        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme,
                                                     completionHandler: Self.completion(continuation))
            session.presentationContextProvider = anchor
            self.session = session
            if !session.start() { continuation.resume(throwing: CloudError.signIn(String(localized: "không mở được trang đăng nhập"))) }
        }
        let code = try CloudAPI.code(from: callback, state: state)
        let data = try await Self.send(CloudAPI.tokenRequest(provider, client, code: code, verifier: verifier))
        try keep(try CloudAPI.token(from: data, now: .now), for: provider)
    }

    // The system calls this off the main actor.
    private nonisolated static func completion(
        _ continuation: CheckedContinuation<URL, Error>
    ) -> @Sendable (URL?, Error?) -> Void {
        { url, error in
            if let url { continuation.resume(returning: url) }
            else { continuation.resume(throwing: error ?? CloudError.signIn(String(localized: "đã huỷ"))) }
        }
    }

    /// A signed-in token when there is one, otherwise Google's API key.
    func auth(for provider: CloudProvider) async throws -> CloudAuth {
        guard var token = tokens[provider] else {
            if provider == .googleDrive, let key = credentials[provider]?.apiKey, !key.isEmpty { return .apiKey(key) }
            throw CloudError.signIn(String(localized: "hãy đăng nhập \(provider.name) trước"))
        }
        if token.expires < .now.addingTimeInterval(60) {
            guard let refresh = token.refreshToken, let client = credentials[provider] else {
                signOut(provider)
                throw CloudError.signIn(String(localized: "phiên đã hết hạn, hãy đăng nhập lại"))
            }
            let data = try await Self.send(CloudAPI.refreshRequest(provider, client, refreshToken: refresh))
            token = try CloudAPI.token(from: data, now: .now, previous: refresh)
            try keep(token, for: provider)
        }
        return .bearer(token.accessToken)
    }

    /// A request for the content of one file, with a token that is still valid.
    func contentRequest(_ provider: CloudProvider, _ item: CloudItem) async throws -> URLRequest {
        Self.identified(CloudAPI.downloadRequest(provider, item, auth: try await auth(for: provider)))
    }

    func name(ofDriveFile item: CloudItem) async throws -> String {
        let request = CloudAPI.metadataRequest(item, auth: try await auth(for: .googleDrive))
        return try CloudAPI.name(from: try await Self.send(request))
    }

    /// Every item of one folder.
    func list(_ provider: CloudProvider, _ folder: CloudItem?) async throws -> [CloudItem] {
        if folder?.id == CloudAPI.savedLinksID {
            return SavedLink.load().compactMap { link in
                guard link.inLibrary, let id = link.driveID else { return nil }
                return CloudItem(id: id, name: link.name, isFolder: false, resourceKey: link.resourceKey)
            }
        }
        var items: [CloudItem] = []
        var page: String?
        repeat {
            let request = CloudAPI.listRequest(provider, folder: folder, page: page,
                                               auth: try await auth(for: provider))
            let answer = try CloudAPI.list(provider, from: try await Self.send(request))
            items += answer.items
            page = answer.next
        } while page != nil
        return items
    }

    private func keep(_ token: CloudToken, for provider: CloudProvider) throws {
        try Keychain.write(token, "token.\(provider.rawValue)")
        tokens[provider] = token
        signedIn.insert(provider)
    }

    /// Adds the header Google requires for API keys restricted to one iOS app.
    static func identified(_ request: URLRequest) -> URLRequest {
        var request = request
        request.setValue(Bundle.main.bundleIdentifier, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        return request
    }

    private static func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: identified(request))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw CloudError.server(status, CloudAPI.errorMessage(from: data)) }
        return data
    }

    private final class Anchor: NSObject, ASWebAuthenticationPresentationContextProviding {
        func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
            MainActor.assumeIsolated {
                let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                return scenes.compactMap(\.keyWindow).first ?? ASPresentationAnchor()
            }
        }
    }
}

private enum Keychain {
    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.kutitplay.cloud",
         kSecAttrAccount as String: account]
    }

    static func read<T: Decodable>(_ account: String) -> T? {
        var query = query(account)
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func write(_ value: some Encodable, _ account: String) throws {
        delete(account)
        var item = query(account)
        item[kSecValueData as String] = try JSONEncoder().encode(value)
        // Stays on this device: not in backups restored elsewhere.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw CloudError.signIn(String(localized: "không lưu được vào Keychain (\(status))")) }
    }

    static func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
