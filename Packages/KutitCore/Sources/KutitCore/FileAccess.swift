import Foundation

/// Files of iCloud Drive, a server or a cloud app added through the Files app may be listed
/// without their content being on the device.
public enum FileAccess {
    /// Never touches the content, so it starts no download.
    public static func isDownloaded(_ url: URL) -> Bool {
        var url = url
        url.removeAllCachedResourceValues()
        let keys: Set<URLResourceKey> = [.ubiquitousItemDownloadingStatusKey, .fileSizeKey,
                                         .fileAllocatedSizeKey]
        guard let values = try? url.resourceValues(forKeys: keys) else {
            return !FileManager.default.fileExists(atPath: placeholder(url).path)
        }
        if values.ubiquitousItemDownloadingStatus == .notDownloaded { return false }
        // A file with a size but no blocks on disk has not been fetched.
        return !((values.fileSize ?? 0) > 0 && values.fileAllocatedSize == 0)
    }

    /// The hidden stand-in iCloud leaves for a file it has not downloaded.
    static func placeholder(_ url: URL) -> URL {
        url.deletingLastPathComponent().appending(path: ".\(url.lastPathComponent).icloud")
    }

    public struct Unavailable: LocalizedError, CustomStringConvertible {
        public var description: String { String(localized: "Chưa tải được file. Kiểm tra mạng rồi bấm phát lại.") }
        public var errorDescription: String? { description }
    }

    /// Has the provider fetch the file, giving up after `timeout`. Blocks no Swift task.
    public static func download(_ url: URL, timeout: TimeInterval = 120) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            // `cancel` may be called from any thread.
            nonisolated(unsafe) let coordinator = NSFileCoordinator()
            nonisolated(unsafe) let giveUp = DispatchWorkItem { coordinator.cancel() }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: giveUp)
            DispatchQueue.global(qos: .userInitiated).async {
                var failed: NSError?
                coordinator.coordinate(readingItemAt: url, options: [], error: &failed) { _ in }
                giveUp.cancel()
                if failed == nil && isDownloaded(url) {
                    done.resume()
                } else {
                    done.resume(throwing: Unavailable())
                }
            }
        }
    }
}
