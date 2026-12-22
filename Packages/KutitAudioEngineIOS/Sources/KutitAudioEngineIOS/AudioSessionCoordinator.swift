#if os(iOS)
import AVFoundation
import KutitAudio

/// Session category, preferred rate and the events that must pause playback.
final class AudioSessionCoordinator: @unchecked Sendable {
    private var observers: [NSObjectProtocol] = []
    private var session: AVAudioSession { .sharedInstance() }

    init(onPause: @escaping @Sendable (PauseReason) -> Void) {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil) { note in
                guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                      let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
                // Category and configuration changes are caused by our own activation.
                switch reason {
                case .newDeviceAvailable, .oldDeviceUnavailable, .override, .noSuitableRouteForCategory:
                    onPause(.routeChanged)
                default:
                    break
                }
            },
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { note in
                let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                if raw == AVAudioSession.InterruptionType.began.rawValue { onPause(.interrupted) }
            },
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                               object: nil, queue: nil) { _ in onPause(.servicesReset) },
        ]
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    /// The preferred rate is only a hint; callers read `sampleRate` back.
    func activate(preferredSampleRate: Double) throws {
        try session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
        try session.setPreferredSampleRate(preferredSampleRate)
        try session.setActive(true)
    }

    var sampleRate: Double { session.sampleRate }

    var output: (name: String, port: String)? {
        session.currentRoute.outputs.first.map { ($0.portName, $0.portType.rawValue) }
    }
}
#endif
