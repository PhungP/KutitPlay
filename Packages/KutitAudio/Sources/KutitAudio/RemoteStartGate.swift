/// Drops remote "play" commands that arrive right after an output device is connected.
/// Some DACs and headsets send one on their own, and the new output may be a loud one.
public struct RemoteStartGate: Sendable {
    private let quietPeriod: Double
    private var deviceAddedAt: Double?

    public init(quietPeriod: Double = 2) {
        self.quietPeriod = quietPeriod
    }

    /// Times are seconds from any monotonic clock.
    public mutating func deviceAdded(at time: Double) {
        deviceAddedAt = time
    }

    public func allowsStart(at time: Double) -> Bool {
        deviceAddedAt.map { time - $0 >= quietPeriod } ?? true
    }
}
