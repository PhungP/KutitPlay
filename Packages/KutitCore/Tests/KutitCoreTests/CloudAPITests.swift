import Foundation
import KutitCore
import Testing

private let google = CloudCredentials(clientID: "123-abc.apps.googleusercontent.com")

@Test func signInUsesPKCEAndTheReversedClientID() throws {
    // RFC 7636, appendix B.
    #expect(CloudAPI.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    let url = try CloudAPI.authorizationURL(.googleDrive, google, state: "s", verifier: "v").absoluteString
    #expect(url.contains("redirect_uri=com.googleusercontent.apps.123-abc:/oauth2redirect"))
    #expect(url.contains("code_challenge_method=S256"))
    #expect(throws: CloudError.invalidClientID) { try CloudAPI.callbackScheme(.googleDrive, clientID: "abc") }
    #expect(try CloudAPI.redirectURI(.oneDrive, clientID: "x") == "kutitplay://auth")
}

@Test func callbackMustCarryTheSameState() throws {
    #expect(try CloudAPI.code(from: URL(string: "kutitplay://auth?code=c&state=s")!, state: "s") == "c")
    for bad in ["kutitplay://auth?code=c&state=other", "kutitplay://auth?error=access_denied&state=s"] {
        #expect(throws: CloudError.self) { try CloudAPI.code(from: URL(string: bad)!, state: "s") }
    }
}

@Test func secretIsSentOnlyWhenGiven() throws {
    func body(_ c: CloudCredentials) -> String {
        String(decoding: CloudAPI.refreshRequest(.googleDrive, c, refreshToken: "r+/=").httpBody!, as: UTF8.self)
    }
    #expect(body(google).contains("refresh_token=r%2B%2F%3D"))
    #expect(!body(google).contains("client_secret"))
    var withSecret = google
    withSecret.clientSecret = "shh"
    #expect(body(withSecret).contains("client_secret=shh"))
}

@Test func tokenKeepsThePreviousRefreshToken() throws {
    let data = Data(#"{"access_token":"a","expires_in":3600}"#.utf8)
    let token = try CloudAPI.token(from: data, now: Date(timeIntervalSince1970: 0), previous: "r")
    #expect(token.refreshToken == "r" && token.expires == Date(timeIntervalSince1970: 3600))
}

@Test func listingsOfBothProvidersAreRead() throws {
    let drive = try CloudAPI.list(.googleDrive, from: Data(#"""
    {"nextPageToken":"n","files":[{"id":"1","name":"Album","mimeType":"application/vnd.google-apps.folder"},
    {"id":"2","name":"a.flac","mimeType":"audio/flac","size":"42"}]}
    """#.utf8))
    #expect(drive.items.map(\.isFolder) == [true, false] && drive.items[1].size == 42 && drive.next == "n")
    let graph = try CloudAPI.list(.oneDrive, from: Data(#"""
    {"value":[{"id":"A!1","name":"Album","folder":{}},{"id":"A!2","name":"a.flac","size":7}]}
    """#.utf8))
    #expect(graph.items.map(\.isFolder) == [true, false] && graph.next == nil)
}

@Test func requestsCarryTheRightAuthorisation() {
    let folder = CloudItem(id: "F", name: "f", isFolder: true, resourceKey: "k")
    let keyed = CloudAPI.listRequest(.googleDrive, folder: folder, page: nil, auth: .apiKey("K"))
    #expect(keyed.url!.absoluteString.contains("key=K"))
    #expect(keyed.value(forHTTPHeaderField: "X-Goog-Drive-Resource-Keys") == "F/k")
    let signed = CloudAPI.downloadRequest(.oneDrive, CloudItem(id: "A!2", name: "a", isFolder: false),
                                          auth: .bearer("t"))
    #expect(signed.value(forHTTPHeaderField: "Authorization") == "Bearer t")
    // A next-page link pointing elsewhere must not receive the token.
    let page = CloudAPI.listRequest(.oneDrive, folder: nil, page: "https://evil.example/x", auth: .bearer("t"))
    #expect(page.url!.host == "graph.microsoft.com")
}

@Test func downloadedNamesStayInsideTheFolder() {
    #expect(CloudItem(id: "1", name: "../../a/b.flac", isFolder: false).fileName == "-..-a-b.flac")
}

@Test func sharedWithMeAndShortcutsAreListed() throws {
    let folder = CloudItem(id: CloudAPI.sharedWithMeID, name: "s", isFolder: true)
    let url = CloudAPI.listRequest(.googleDrive, folder: folder, page: nil, auth: .bearer("t")).url!
    #expect(url.query()!.contains("sharedWithMe%20%3D%20true") || url.query()!.contains("sharedWithMe%20=%20true"))
    let items = try CloudAPI.list(.googleDrive, from: Data(#"""
    {"files":[{"id":"s","name":"Album","mimeType":"application/vnd.google-apps.shortcut",
    "shortcutDetails":{"targetId":"T","targetMimeType":"application/vnd.google-apps.folder"}}]}
    """#.utf8)).items
    #expect(items.first?.id == "T" && items.first?.isFolder == true)
}
