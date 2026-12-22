import CKutitRing

/// Owner of the C ring. The render callback uses `raw` directly.
public final class RingBuffer: @unchecked Sendable {
    public let raw: OpaquePointer

    public init(minimumFrames: Int) {
        raw = kp_ring_create(UInt32(minimumFrames))!
    }

    deinit { kp_ring_destroy(raw) }

    public var writableFrames: Int { Int(kp_ring_writable(raw)) }
    public var readableFrames: Int { Int(kp_ring_readable(raw)) }
    public var framesRead: Int64 { Int64(kp_ring_frames_read(raw)) }
    public var underruns: Int { Int(kp_ring_underruns(raw)) }

    public func write(_ frames: UnsafePointer<Int32>, count: Int) -> Int {
        Int(kp_ring_write(raw, frames, UInt32(count)))
    }

    public func read(into out: UnsafeMutablePointer<Int32>, count: Int) -> Int {
        Int(kp_ring_read(raw, out, UInt32(count)))
    }

    public func markEnd() { kp_ring_set_ended(raw) }
    public func unmarkEnd() { kp_ring_clear_ended(raw) }

    /// Only while neither the producer nor the consumer is running.
    public func reset() { kp_ring_reset(raw) }
}
