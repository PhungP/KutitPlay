import Foundation
import KutitCore

/// Feeds one ring from the current track and, when the sample rate matches, the track after it,
/// with no frame added or dropped between them. Not thread-safe: the producer side of the ring.
public final class TrackStream {
    public struct Advance: Sendable, Equatable {
        public let from: URL
        public let to: URL
        public let format: SourceFormat
    }

    private static let chunkFrames = 4096

    public let ring: RingBuffer
    /// The track being heard.
    public private(set) var url: URL
    public private(set) var format: SourceFormat
    private var decoder: PCMDecoder
    /// The track to continue with.
    private var next: URL?
    /// Set once `next` is being written; `boundary` is its first frame in the ring.
    private var appended: (url: URL, decoder: PCMDecoder, boundary: Int64)?
    /// Ring frame at which the heard track's frame zero sits.
    private var base: Int64 = 0
    private var written: Int64 = 0
    private var reachedEnd = false
    private var chunk = [Int32](repeating: 0, count: chunkFrames * 2)

    public typealias Open = @Sendable (URL) throws -> PCMDecoder

    public init(url: URL, open: Open = { try PCMDecoder(url: $0) }) throws {
        let decoder = try open(url)
        self.url = url
        self.decoder = decoder
        format = decoder.format
        // About 1.5 s of audio.
        ring = RingBuffer(minimumFrames: max(65_536, Int(decoder.format.sampleRate * 1.5)))
    }

    /// What is needed to tell the position from any thread.
    public struct Clock: Sendable {
        let ring: RingBuffer
        let base: Int64
        let boundary: Int64?
        let rate: Double

        public var position: Double {
            var start = base
            let read = ring.framesRead
            if let boundary, read > boundary { start = boundary }
            return Double(read - start) / rate
        }

        public var underruns: Int { ring.underruns }
    }

    public var clock: Clock {
        Clock(ring: ring, base: base, boundary: appended?.boundary, rate: format.sampleRate)
    }

    public var position: Double { clock.position }

    /// Everything has been written and played.
    public var isFinished: Bool { reachedEnd && ring.readableFrames == 0 }

    /// Returns true when audio of a different next track is already buffered;
    /// the caller must then stop the consumer and `seek` to the current position.
    public func setNext(_ url: URL?) -> Bool {
        next = url
        // Fetch it ahead, so that it can follow without a gap.
        if let url, url.isFileURL, !FileAccess.isDownloaded(url) {
            Task.detached { try? await FileAccess.download(url) }
        }
        if let appended { return appended.url != url }
        if reachedEnd && url != nil {
            reachedEnd = false
            ring.unmarkEnd()
        }
        return false
    }

    public func fill() throws {
        while !reachedEnd && ring.writableFrames >= Self.chunkFrames {
            let source = appended?.decoder ?? decoder
            // Never wait for the network here: play what is buffered and come back.
            guard source.isReady else { return }
            let count: Int
            do {
                count = try chunk.withUnsafeMutableBufferPointer {
                    try source.read(into: $0.baseAddress!, frames: Self.chunkFrames)
                }
            } catch {
                // A damaged next track must not stop the one being heard.
                guard appended != nil else { throw error }
                count = 0
            }
            if count > 0 {
                written += Int64(chunk.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: count) })
            } else if appended == nil, let next, next.isFileURL, FileAccess.isDownloaded(next),
                      let following = try? PCMDecoder(url: next),
                      following.format.sampleRate == format.sampleRate {
                appended = (next, following, written)
            } else {
                reachedEnd = true
                ring.markEnd()
            }
        }
    }

    /// Reports, once, that playback has moved into the next track.
    public func advance() -> Advance? {
        guard let appended, ring.framesRead > appended.boundary else { return nil }
        let result = Advance(from: url, to: appended.url, format: appended.decoder.format)
        url = appended.url
        format = appended.decoder.format
        decoder = appended.decoder
        base = appended.boundary
        next = nil
        self.appended = nil
        return result
    }

    /// Only while the consumer is stopped.
    public func seek(to seconds: Double) throws {
        let frame = Int64(max(0, min(seconds, format.duration)) * format.sampleRate)
        try decoder.seek(toFrame: frame)
        ring.reset()
        appended = nil
        base = -frame
        written = 0
        reachedEnd = false
    }
}
