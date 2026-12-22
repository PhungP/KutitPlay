import AVFoundation
import KutitAudio
import MediaPlayer
import UIKit

/// Lock Screen, Control Center and headset buttons.
@MainActor
final class SystemMediaControls {
    private unowned let model: AppModel
    private var gate = RemoteStartGate()
    private var artwork: (name: String, item: MPMediaItemArtwork)?
    private var routeObserver: Task<Void, Never>?

    private enum Command: Sendable {
        case play, pause, toggle, next, previous
        case seek(Double)
    }

    init(model: AppModel) {
        self.model = model
        routeObserver = Task { [weak self] in
            let changes = NotificationCenter.default.notifications(named: AVAudioSession.routeChangeNotification)
                .map { $0.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt }
            for await reason in changes
            where reason == AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue {
                self?.gate.deviceAdded(at: ProcessInfo.processInfo.systemUptime)
            }
        }
        let center = MPRemoteCommandCenter.shared()
        register(center.playCommand) { _ in .play }
        register(center.pauseCommand) { _ in .pause }
        register(center.togglePlayPauseCommand) { _ in .toggle }
        register(center.nextTrackCommand) { _ in .next }
        register(center.previousTrackCommand) { _ in .previous }
        register(center.changePlaybackPositionCommand) {
            ($0 as? MPChangePlaybackPositionCommandEvent).map { .seek($0.positionTime) }
        }
    }

    /// Call after every playback change; the system extrapolates the position in between.
    func update(_ playback: PlaybackSnapshot, position: Double) {
        let center = MPNowPlayingInfoCenter.default()
        guard let track = playback.track else { return center.nowPlayingInfo = nil }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyPlaybackDuration: playback.format?.duration ?? 0,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: playback.state == .playing ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyPlaybackQueueIndex: playback.queuePosition,
            MPNowPlayingInfoPropertyPlaybackQueueCount: playback.queueCount,
        ]
        info[MPMediaItemPropertyArtist] = track.metadata.artist
        info[MPMediaItemPropertyAlbumTitle] = track.metadata.album
        if let name = track.artwork {
            if artwork?.name != name,
               let image = UIImage(contentsOfFile: model.artwork.url(for: name).path) {
                artwork = (name, Self.item(image))
            }
            if artwork?.name == name { info[MPMediaItemPropertyArtwork] = artwork?.item }
        }
        center.nowPlayingInfo = info
    }

    // MediaPlayer calls these closures off the main actor, so they must not be isolated to it.
    private nonisolated static func item(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private func register(_ command: MPRemoteCommand,
                          _ parse: @escaping @Sendable (MPRemoteCommandEvent) -> Command?) {
        let handler: @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus = { [weak self] event in
            guard let parsed = parse(event) else { return .commandFailed }
            Task { @MainActor in self?.perform(parsed) }
            return .success
        }
        command.addTarget(handler: handler)
    }

    private func perform(_ command: Command) {
        guard model.playback.track != nil else { return }
        let starts = switch command {
        case .play: true
        case .toggle: model.playback.state != .playing
        default: false
        }
        if starts && !gate.allowsStart(at: ProcessInfo.processInfo.systemUptime) { return }
        model.command { controller in
            switch command {
            case .play: await controller.play()
            case .pause: await controller.pause()
            case .toggle: await controller.toggle()
            case .next: await controller.next()
            case .previous: await controller.previous()
            case .seek(let seconds): await controller.seek(to: seconds)
            }
        }
    }
}
