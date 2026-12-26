import Foundation
import KutitAudio
import KutitCore
import os

/// The cloud files that can be played. The engine asks here when a queued track is not a local file.
final class CloudStreams: Sendable {
    static let scheme = "kpcloud"
    static let rootID = "cloud"

    typealias Request = @MainActor @Sendable () async throws -> URLRequest

    private let requests = OSAllocatedUnfairLock(initialState: [URL: Request]())
    private let cloud: CloudAccounts

    init(cloud: CloudAccounts) {
        self.cloud = cloud
    }

    /// No disk cache: streamed audio stays in memory.
    private static let session = URLSession(configuration: .ephemeral)

    /// A track that streams `fileName` from wherever `request` points.
    /// The address a speaker can fetch the track from by itself: plain HTTP with nothing to
    /// sign in with, which is what a media server gives. Nil for everything else.
    /// `secure` also takes an HTTPS address, unless it carries the user's own key or token.
    func speakerURL(_ url: URL, secure: Bool = false) async -> URL? {
        if let resource = MediaTrackURL.resource(url) { return resource }
        guard let request = request(for: url), let real = try? await request(),
              let address = real.url, real.allHTTPHeaderFields?.isEmpty ?? true else { return nil }
        let secrets = URLComponents(url: address, resolvingAgainstBaseURL: false)?.queryItems?
            .contains { ["key", "access_token"].contains($0.name) } ?? false
        guard address.scheme == "http" || (secure && address.scheme == "https" && !secrets) else { return nil }
        return real.url
    }

    func track(fileName: String, metadata known: TrackMetadata = TrackMetadata(),
               request: @escaping Request) -> Track {
        var parts = URLComponents()
        parts.scheme = Self.scheme
        parts.host = "stream"
        parts.path = "/\(UUID().uuidString)/\(fileName)"
        let url = parts.url!
        requests.withLock { $0[url] = request }
        var metadata = known
        metadata.title = metadata.title ?? (fileName as NSString).deletingPathExtension
        return Track(url: url, metadata: metadata, ref: TrackRef(rootID: Self.rootID, path: url.absoluteString))
    }

    func decoder(for url: URL) throws -> PCMDecoder {
        guard url.scheme == Self.scheme else { return try PCMDecoder(url: url) }
        guard let request = request(for: url) else {
            throw ChunkedSource.Failure(reason: String(localized: "Mở lại bài này từ link"))
        }
        let source = try ChunkedSource { Self.fetch(request, offset: $0, length: $1, done: $2) }
        return try PCMDecoder(source: source, fileExtension: url.pathExtension)
    }

    /// Where a streamed track really is; nil when that is no longer known.
    private func request(for url: URL) -> Request? {
        if let (provider, item) = CloudTrackURL.parse(url) {
            // A library track: its address says everything needed to fetch it.
            return { [cloud] in try await cloud.contentRequest(provider, item) }
        }
        if let resource = MediaTrackURL.resource(url) { return { URLRequest(url: resource) } }
        return requests.withLock { $0[url] }
    }

    /// The bytes of a track, for serving it to a speaker that cannot fetch it by itself.
    func reader(for url: URL) -> PhoneServer.Reader? {
        if url.isFileURL { return PhoneServer.reader(file: url) }
        guard url.scheme == Self.scheme, let request = request(for: url) else { return nil }
        return PhoneServer.reader(request: { try await request() }, session: Self.session)
    }

    /// How the library scanner reaches a media server.
    static func access(_ server: MediaServer) -> MediaScanner.Access {
        MediaScanner.Access(
            list: { try await mediaItems(server, folder: $0) },
            data: { try await session.data(for: URLRequest(url: $0, timeoutInterval: 15)).0 })
    }

    /// Everything directly inside a server's folder.
    static func mediaItems(_ server: MediaServer, folder: String) async throws -> [MediaItem] {
        var items: [MediaItem] = []
        var start = 0
        while true {
            let request = UPnP.browseRequest(server, folder: folder, start: start)
            let page = try UPnP.page(try await session.data(for: request).0)
            items += page.items
            start += page.count
            // Some servers do not say how many there are: stop at an empty page, or at a sane size.
            if page.count == 0 || start >= 5000 || (page.total > 0 && start >= page.total) { return items }
        }
    }

    /// How the library scanner reaches a provider.
    func access(_ provider: CloudProvider) -> CloudScanner.Access {
        CloudScanner.Access(
            list: { [cloud] in try await cloud.list(provider, $0) },
            reader: { [cloud] item in
                let request: Request = { try await cloud.contentRequest(provider, item) }
                // Small chunks: only the tags and the cover are wanted.
                let source = try ChunkedSource(chunkSize: 128 * 1024, readAhead: 0) {
                    Self.fetch(request, offset: $0, length: $1, done: $2)
                }
                return MetadataReader.Bytes(size: source.size) { offset, count in
                    var data = Data(count: count)
                    let copied = data.withUnsafeMutableBytes {
                        source.read(at: offset, into: $0.baseAddress!, count: count)
                    }
                    return copied.map { data.prefix($0) }
                }
            },
            data: { [cloud] item in
                let request = try await cloud.contentRequest(provider, item)
                let (data, response) = try await Self.session.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                    throw ChunkedSource.Failure(reason: String(localized: "Không tải được ảnh bìa"))
                }
                return data
            })
    }

    /// The thread waiting for these bytes belongs to the task pool, so nothing here may need it:
    /// the request is built on the main actor and the transfer ends in a callback.
    private static func fetch(_ request: @escaping Request, offset: Int64, length: Int,
                              done: @escaping @Sendable (ChunkedSource.Answer) -> Void) {
        Task { @MainActor in
            do {
                var request = try await request()
                request.setValue("bytes=\(offset)-\(offset + Int64(length) - 1)", forHTTPHeaderField: "Range")
                session.dataTask(with: request, completionHandler: answer(done)).resume()
            } catch {
                done(.failure(error))
            }
        }
    }

    // Called on the session's queue, so it must not be isolated to an actor.
    private nonisolated static func answer(
        _ done: @escaping @Sendable (ChunkedSource.Answer) -> Void
    ) -> @Sendable (Data?, URLResponse?, (any Error)?) -> Void {
        { data, response, error in
            if let error { return done(.failure(error)) }
            let http = response as? HTTPURLResponse
            if let data, http?.statusCode == 206,
               let total = http?.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last
                .flatMap({ Int64($0) }) {
                return done(.success((data, total)))
            }
            let status = http?.statusCode ?? 0
            done(.failure(ChunkedSource.Failure(reason: status == 200
                ? String(localized: "Máy chủ không hỗ trợ phát trực tuyến") : String(localized: "Máy chủ báo lỗi \(status)"))))
        }
    }

    /// Name of the file behind a plain link; nil when the link gives a web page.
    static func fileName(of url: URL) async throws -> String? {
        var request = URLRequest(url: url)
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        let (_, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 206, response.mimeType != "text/html" else { return nil }
        return response.suggestedFilename
    }
}
