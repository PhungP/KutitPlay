import Foundation
import Testing
@testable import KutitCore

@Test func phoneServerReadsARangeFromTheRequest() {
    let request = PhoneServer.parse("GET /abc/track.flac HTTP/1.1\r\nHost: x\r\nRange: bytes=10-\r\n\r\n")
    #expect(request == .init(method: "GET", token: "abc", range: (10, nil)))
    #expect(PhoneServer.parse("HEAD /a HTTP/1.1\r\nrange: bytes=-5\r\n\r\n")?.range?.first == -5)
    #expect(PhoneServer.parse("GET /a HTTP/1.1\r\nRange: bytes=0-1,4-5\r\n\r\n")?.range == nil)
    #expect(PhoneServer.parse("nonsense") == nil)
}

@Test func phoneServerServesAFileWholeAndInParts() async throws {
    // Larger than one chunk, so that it is read in several.
    let bytes = Data((0..<1_300_000).map { UInt8(truncatingIfNeeded: $0 &* 7) })
    let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).flac")
    try bytes.write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }

    let server = PhoneServer()
    try await server.start()
    let url = try #require(await server.add(fileName: "Bài hát.FLAC", host: "127.0.0.1",
                                            read: PhoneServer.reader(file: file)))
    #expect(url.lastPathComponent == "track.flac")
    let session = URLSession(configuration: .ephemeral)
    func get(_ range: String?, method: String = "GET", _ address: URL) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: address)
        request.httpMethod = method
        request.setValue(range, forHTTPHeaderField: "Range")
        let (data, response) = try await session.data(for: request)
        return (data, try #require(response as? HTTPURLResponse))
    }

    let whole = try await get(nil, url)
    #expect(whole.0 == bytes && whole.1.statusCode == 200)
    #expect(whole.1.value(forHTTPHeaderField: "Content-Type") == AVTransport.mimeType("flac"))
    let part = try await get("bytes=600000-600009", url)
    #expect(part.0 == bytes[600_000...600_009] && part.1.statusCode == 206)
    #expect(part.1.value(forHTTPHeaderField: "Content-Range") == "bytes 600000-600009/1300000")
    #expect(try await get("bytes=-3", url).0 == bytes.suffix(3))
    #expect(try await get(nil, method: "HEAD", url).1.value(forHTTPHeaderField: "Content-Length") == "1300000")
    #expect(try await get("bytes=2000000-", url).1.statusCode == 416)
    let guess = url.deletingLastPathComponent().deletingLastPathComponent().appending(path: "guess/track.flac")
    #expect(try await get(nil, guess).1.statusCode == 404)

    // Another server can relay it, as it would a file from the cloud.
    let relay = PhoneServer()
    try await relay.start()
    let relayed = try #require(await relay.add(fileName: "a.flac", host: "127.0.0.1",
                                               read: PhoneServer.reader(request: { URLRequest(url: url) })))
    #expect(try await get(nil, relayed).0 == bytes)
    await relay.stop()
    await server.stop()
}
