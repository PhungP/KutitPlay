import Foundation

/// Whether a source on the network answers right now.
public enum SourceProbe {
    /// A media server's folder: the server must list it.
    public static func server(_ folder: MediaFolder, timeout: TimeInterval = 4,
                              send: @Sendable (URLRequest) async throws -> Data) async -> Bool {
        var request = UPnP.browseRequest(MediaServer(name: "", control: folder.control),
                                         folder: folder.folderID, start: 0)
        request.timeoutInterval = timeout
        guard let data = try? await send(request) else { return false }
        return (try? UPnP.page(data)) != nil
    }

    /// A folder from the Files app, which may sit on an SMB share. Listing one that has gone
    /// away can block for a long time, so the answer is not waited for past `timeout`.
    public static func folder(_ url: URL, timeout: TimeInterval = 4) async -> Bool {
        await withCheckedContinuation { continuation in
            let once = Once(continuation)
            DispatchQueue.global(qos: .utility).async {
                once.resume((try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil)
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) { once.resume(false) }
        }
    }
}

/// Resumes a continuation with whichever answer comes first: the work, or the clock.
final class Once<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?

    init(_ continuation: CheckedContinuation<Value, Never>) { self.continuation = continuation }

    func resume(_ value: Value) {
        lock.lock()
        defer { lock.unlock() }
        continuation?.resume(returning: value)
        continuation = nil
    }
}
