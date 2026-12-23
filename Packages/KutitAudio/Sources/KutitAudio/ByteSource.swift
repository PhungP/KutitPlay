import Foundation

/// Random access to a file that may still be on its way.
public protocol ByteSource: AnyObject, Sendable {
    var size: Int64 { get }
    /// Blocks until the bytes are there. Returns how many were copied, nil if they cannot be had.
    func read(at offset: Int64, into buffer: UnsafeMutableRawPointer, count: Int) -> Int?
    /// True when the next stretch can be read without waiting.
    var isReady: Bool { get }
}

/// A remote file read in chunks, with read-ahead. Chunks stay in memory; nothing is written to disk.
public final class ChunkedSource: ByteSource, @unchecked Sendable {
    /// The bytes asked for and the size of the whole file.
    public typealias Answer = Result<(data: Data, total: Int64), any Error>
    /// Answers with the bytes from `offset`, at most `length`. Must not rely on Swift's task pool:
    /// the thread waiting for the answer may be one of that pool's.
    public typealias Fetch = @Sendable (_ offset: Int64, _ length: Int,
                                        _ done: @escaping @Sendable (Answer) -> Void) -> Void

    public struct Failure: LocalizedError, CustomStringConvertible, Equatable {
        public let reason: String
        public var description: String { reason }
        public var errorDescription: String? { reason }

        public init(reason: String) {
            self.reason = reason
        }
    }

    private static let attempts = 5
    private static let parallel = 3

    private let fetch: Fetch
    private let chunkSize: Int
    private let readAhead: Int
    private let timeout: TimeInterval
    private let retryDelay: TimeInterval
    /// Guards everything below.
    private let condition = NSCondition()
    private var chunks: [Int: Data] = [:]
    private var loading: Set<Int> = []
    private var failures: [Int: Int] = [:]
    private var lastError = String(localized: "không tải được")
    private var cursor: Int64 = 0
    private var total: Int64 = 0
    private var closed = false

    /// Fetches the first chunk before returning, which also gives the size.
    public init(chunkSize: Int = 512 * 1024, readAhead: Int = 16, timeout: TimeInterval = 20,
                retryDelay: TimeInterval = 0.5, fetch: @escaping Fetch) throws {
        self.fetch = fetch
        self.chunkSize = chunkSize
        self.readAhead = readAhead
        self.timeout = timeout
        self.retryDelay = retryDelay
        condition.lock()
        defer { condition.unlock() }
        request(0)
        try wait(for: 0)
    }

    public var size: Int64 {
        condition.withLock { total }
    }

    public var isReady: Bool {
        condition.withLock {
            let first = Int(cursor / Int64(chunkSize))
            var ready = true
            for index in first...(first + 1) where Int64(index) * Int64(chunkSize) < total {
                // A chunk that keeps failing counts as ready, so that reading it reports the error.
                if chunks[index] == nil && failures[index, default: 0] < Self.attempts {
                    request(index)
                    ready = false
                }
            }
            return ready
        }
    }

    public func read(at offset: Int64, into buffer: UnsafeMutableRawPointer, count: Int) -> Int? {
        condition.lock()
        defer { condition.unlock() }
        var copied = 0
        while copied < count && offset + Int64(copied) < total {
            let position = offset + Int64(copied)
            let index = Int(position / Int64(chunkSize))
            let start = Int(position % Int64(chunkSize))
            if chunks[index] == nil {
                request(index)
                do { try wait(for: index) } catch { return nil }
            }
            guard let chunk = chunks[index], chunk.count > start else { return nil }
            let n = min(count - copied, chunk.count - start)
            chunk.withUnsafeBytes { buffer.advanced(by: copied).copyMemory(from: $0.baseAddress! + start, byteCount: n) }
            copied += n
        }
        cursor = offset + Int64(copied)
        prefetch()
        return copied
    }

    /// Stops asking for more.
    public func close() {
        condition.withLock {
            closed = true
            chunks = [:]
            condition.broadcast()
        }
    }

    // MARK: - With `condition` held

    private func wait(for index: Int) throws {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while chunks[index] == nil {
            if closed || failures[index, default: 0] >= Self.attempts || !condition.wait(until: deadline) {
                // Let a later read try again.
                failures[index] = nil
                throw Failure(reason: lastError)
            }
            if chunks[index] == nil { request(index) }
        }
    }

    private func request(_ index: Int) {
        guard !closed, chunks[index] == nil, !loading.contains(index),
              failures[index, default: 0] < Self.attempts else { return }
        loading.insert(index)
        let offset = Int64(index) * Int64(chunkSize)
        fetch(offset, chunkSize) { [weak self] answer in
            // Never on the caller's stack, which holds the lock.
            DispatchQueue.global(qos: .userInitiated).async {
                switch answer {
                case .success(let answer): self?.store(answer.data, total: answer.total, at: index)
                case .failure(let error): self?.fail(index, error.localizedDescription)
                }
            }
        }
    }

    private func prefetch() {
        let first = Int(cursor / Int64(chunkSize))
        for index in first...(first + readAhead) where Int64(index) * Int64(chunkSize) < total {
            if loading.count >= Self.parallel { break }
            request(index)
        }
        // Keep the start, the end (headers live there) and a window around the reader.
        let last = Int(max(0, total - 1) / Int64(chunkSize))
        chunks = chunks.filter { $0.key == 0 || $0.key == last || ($0.key >= first - 2 && $0.key <= first + readAhead) }
    }

    private func store(_ data: Data, total: Int64, at index: Int) {
        condition.withLock {
            loading.remove(index)
            guard !closed else { return }
            self.total = total
            chunks[index] = data
            failures[index] = nil
            condition.broadcast()
        }
    }

    private func fail(_ index: Int, _ reason: String) {
        let delay = condition.withLock {
            failures[index, default: 0] += 1
            lastError = reason
            // 0.5, 1, 2, 4 s: enough to ride out a brief loss of the network.
            return retryDelay * Double(1 << (failures[index, default: 1] - 1))
        }
        // The chunk stays in `loading` meanwhile, so nothing asks for it early.
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            condition.withLock {
                loading.remove(index)
                condition.broadcast()
            }
        }
    }
}
