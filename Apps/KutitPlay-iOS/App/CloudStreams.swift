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
    /// No disk cache: streamed audio stays in memory.
    private static let session = URLSession(configuration: .ephemeral)

    /// A track that streams `fileName` from wherever `request` points.
    func track(fileName: String, request: @escaping Request) -> Track {
        var parts = URLComponents()
        parts.scheme = Self.scheme
        parts.host = "stream"
        parts.path = "/\(UUID().uuidString)/\(fileName)"
        let url = parts.url!
        requests.withLock { $0[url] = request }
        var metadata = TrackMetadata()
        metadata.title = (fileName as NSString).deletingPathExtension
        return Track(url: url, metadata: metadata, ref: TrackRef(rootID: Self.rootID, path: url.absoluteString))
    }

    func decoder(for url: URL) throws -> PCMDecoder {
        guard url.scheme == Self.scheme else { return try PCMDecoder(url: url) }
        guard let request = requests.withLock({ $0[url] }) else {
            throw ChunkedSource.Failure(reason: "Mở lại bài này từ đám mây")
        }
        let source = try ChunkedSource { Self.fetch(request, offset: $0, length: $1, done: $2) }
        return try PCMDecoder(source: source, fileExtension: url.pathExtension)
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
                ? "Máy chủ không hỗ trợ phát trực tuyến" : "Máy chủ báo lỗi \(status)")))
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
