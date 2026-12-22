import Foundation

public enum PauseReason: Sendable, Equatable {
    case routeChanged, interrupted, servicesReset
}

public enum PlaybackEvent: Sendable, Equatable {
    case finished(URL)
    /// The engine continued into the next track without stopping.
    case advanced(TrackStream.Advance)
    case paused(PauseReason)
    case failed(String)
}

/// What the system reports about the output, read back after activation.
public struct OutputInfo: Sendable, Equatable {
    public let sampleRate: Double
    public let routeName: String
    public let portType: String
    public let underruns: Int

    public init(sampleRate: Double, routeName: String, portType: String, underruns: Int) {
        self.sampleRate = sampleRate
        self.routeName = routeName
        self.portType = portType
        self.underruns = underruns
    }
}

public protocol PlaybackEngine: AnyObject, Sendable {
    /// Events from the engine. Set once, before `prepare`.
    func setEventHandler(_ handler: @escaping @Sendable (PlaybackEvent) -> Void)
    /// Stops whatever is loaded and opens `url` paused at the start.
    func prepare(_ url: URL) throws -> SourceFormat
    /// The track to continue into without a gap, when the engine can.
    func setNext(_ url: URL?)
    func play() throws
    func pause()
    func seek(to seconds: Double) throws
    func stop()
    var position: Double { get }
    var outputInfo: OutputInfo? { get }
}
