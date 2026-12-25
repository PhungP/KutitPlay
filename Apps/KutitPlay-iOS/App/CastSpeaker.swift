@preconcurrency import GoogleCast
import KutitCore
import SwiftUI

/// Google Cast through Google's sender SDK and its Default Media Receiver. The speaker fetches the
/// files itself. The SDK is only started when a Cast button is first shown.
@MainActor
enum Cast {
    private static var started = false
    private static let listener = Listener()

    static func setUp(_ model: AppModel) {
        listener.model = model
        guard !started else { return }
        started = true
        let criteria = GCKDiscoveryCriteria(applicationID: kGCKDefaultMediaReceiverApplicationID)
        let options = GCKCastOptions(discoveryCriteria: criteria)
        options.disableAnalyticsLogging = true
        // Songs go on with the phone locked, and it can still be controlled from there.
        options.suspendSessionsWhenBackgrounded = false
        options.stopReceiverApplicationWhenEndingSession = true
        GCKCastContext.setSharedInstanceWith(options)
        GCKCastContext.sharedInstance().sessionManager.add(listener)
    }

    static var session: GCKCastSession? {
        started ? GCKCastContext.sharedInstance().sessionManager.currentCastSession : nil
    }

    static func end() {
        if session != nil { GCKCastContext.sharedInstance().sessionManager.endSessionAndStopCasting(true) }
    }

    /// Stands for a Cast device where the app keeps its speakers.
    static func isCast(_ renderer: MediaRenderer) -> Bool { renderer.control.scheme == "cast" }

    private static func renderer(_ device: GCKDevice) -> MediaRenderer? {
        var address = URLComponents()
        (address.scheme, address.host, address.path) = ("cast", "device", "/" + device.deviceID)
        return address.url.map { MediaRenderer(name: device.friendlyName ?? "Google Cast", control: $0) }
    }

    @MainActor private final class Listener: NSObject, @preconcurrency GCKSessionManagerListener {
        weak var model: AppModel?

        /// The user picked a device in Google's dialog: send it what is open here.
        func sessionManager(_ manager: GCKSessionManager, didStart session: GCKCastSession) {
            if let renderer = Cast.renderer(session.device) { model?.playOnSpeaker(renderer) }
        }

        /// The app was opened again while the device was still playing.
        func sessionManager(_ manager: GCKSessionManager, didResumeCastSession session: GCKCastSession) {
            Task {
                // What it is playing arrives a moment after the connection.
                for _ in 0..<5 where model?.speaker.track == nil {
                    try? await Task.sleep(for: .seconds(1))
                    await model?.speaker.reconnect()
                }
            }
        }

        func sessionManager(_ manager: GCKSessionManager, didEnd session: GCKCastSession, withError error: (any Error)?) {
            // Only when it is the device in use; its connection is already gone.
            guard let speaker = model?.speaker, speaker.renderer == Cast.renderer(session.device) else { return }
            Task { await speaker.release() }
        }

        func sessionManager(_ manager: GCKSessionManager, didFailToStart session: GCKCastSession, withError error: any Error) {
            model?.message = String(localized: "Không kết nối được loa Cast: \(error.localizedDescription)")
        }
    }
}

/// Google's own button: it lists the devices, connects, and sets their volume.
struct CastButton: UIViewRepresentable {
    let model: AppModel

    func makeUIView(context: Context) -> GCKUICastButton {
        Cast.setUp(model)
        let button = GCKUICastButton(frame: CGRect(x: 0, y: 0, width: 28, height: 28))
        button.tintColor = UIColor(Theme.accent)
        return button
    }

    func updateUIView(_ button: GCKUICastButton, context: Context) {}
}

/// The list on a Cast device. It holds the queue itself, so it goes on with the phone locked.
@MainActor
final class CastSpeaker: SpeakerDriver {
    private let songs: [RendererSong]
    private(set) var status = SpeakerSession.Status()
    /// The songs the device has been given; sending thousands at once is refused.
    private var given = 0..<0
    /// The device has been seen on one of these songs.
    private var confirmed = false
    private var waiting = 0

    init(songs: [RendererSong]) {
        self.songs = songs
    }

    private var media: GCKRemoteMediaClient? { Cast.session?.remoteMediaClient }

    func play(at index: Int) async {
        guard songs.indices.contains(index) else { return }
        let volume = status.volume
        status = SpeakerSession.Status(index: index, isPlaying: true, duration: songs[index].duration ?? 0)
        status.volume = volume
        (confirmed, waiting) = (false, 0)
        guard let media else { return fail(.unreachable) }
        given = max(0, index - 10)..<min(songs.count, index + 40)
        let queue = GCKMediaQueueDataBuilder(queueType: .playlist)
        queue.items = songs[given].map(Self.item)
        queue.startIndex = UInt(index - given.lowerBound)
        let request = GCKMediaLoadRequestDataBuilder()
        request.queueData = queue.build()
        media.loadMedia(with: request.build())
    }

    private static func item(_ song: RendererSong) -> GCKMediaQueueItem {
        let metadata = GCKMediaMetadata(metadataType: .musicTrack)
        metadata.setString(song.title, forKey: kGCKMetadataKeyTitle)
        if let artist = song.artist { metadata.setString(artist, forKey: kGCKMetadataKeyArtist) }
        let info = GCKMediaInformationBuilder(contentURL: song.url)
        info.streamType = .buffered
        info.contentType = AVTransport.mimeType(song.fileExtension)
        info.metadata = metadata
        if let duration = song.duration { info.streamDuration = duration }
        let item = GCKMediaQueueItemBuilder()
        item.mediaInformation = info.build()
        item.autoplay = true
        item.preloadTime = 8
        return item.build()
    }

    func next() async { await move(by: 1) }

    func previous() async { await move(by: -1) }

    private func move(by step: Int) async {
        let target = status.index + step
        guard songs.indices.contains(target) else { return }
        guard confirmed, given.contains(target), let media else { return await play(at: target) }
        if step > 0 { media.queueNextItem() } else { media.queuePreviousItem() }
        (status.index, status.position, status.duration) = (target, 0, songs[target].duration ?? 0)
    }

    func toggle() async {
        guard status.problem == nil, let media, media.mediaStatus?.playerState != .idle else {
            return await play(at: status.index)
        }
        if status.isPlaying { media.pause() } else { media.play() }
        status.isPlaying.toggle()
    }

    func seek(to seconds: Double) async {
        guard status.problem == nil, let media else { return }
        let options = GCKMediaSeekOptions()
        options.interval = max(0, status.duration > 0 ? min(seconds, status.duration) : seconds)
        media.seek(with: options)
        status.position = options.interval
    }

    /// Ending the connection, which `SpeakerOutput` does, is what stops the device.
    func stop() async {
        media?.stop()
        status.isPlaying = false
    }

    func adopt() async -> Bool {
        guard let playing = media?.mediaStatus, let url = playing.mediaInformation?.contentURL,
              let index = songs.firstIndex(where: { $0.url == url }) else {
            _ = media?.requestStatus()
            return false
        }
        status.index = index
        status.isPlaying = playing.playerState != .paused && playing.playerState != .idle
        status.problem = nil
        given = max(0, index - 10)..<min(songs.count, index + 40)
        confirmed = true
        await refresh()
        return true
    }

    func refresh() async {
        guard status.problem == nil else { return }
        guard let media else { return fail(.unreachable) }
        guard let playing = media.mediaStatus else { return wait() }
        if let url = playing.mediaInformation?.contentURL {
            // The same file can be in the list twice: the one nearest is meant.
            let found = songs.indices.filter { songs[$0].url == url }
                .min { abs($0 - status.index) < abs($1 - status.index) }
            if let found {
                status.index = found
                confirmed = true
            } else if confirmed {
                return fail(.takenOver)
            } else {
                return wait()
            }
        }
        switch playing.playerState {
        case .playing, .buffering, .loading:
            status.isPlaying = true
        case .paused:
            status.isPlaying = false
        case .idle:
            switch playing.idleReason {
            case .error: return fail(.refused)
            case .finished:
                // The end of what was given; go on if the list does.
                if status.index == given.upperBound - 1, given.upperBound < songs.count {
                    return await play(at: given.upperBound)
                }
                status.isPlaying = false
            default: return wait()
            }
        default:
            break
        }
        status.position = media.approximateStreamPosition()
        if let length = playing.mediaInformation?.streamDuration, length.isFinite, length > 0 { status.duration = length }
    }

    private func wait() {
        guard !confirmed else { return }
        waiting += 1
        if waiting >= 15 { fail(.refused) }
    }

    func refreshVolume() async {
        if let session = Cast.session { status.volume = Int((session.currentDeviceVolume * 100).rounded()) }
    }

    func setVolume(_ value: Int) async {
        guard let session = Cast.session else { return }
        let value = min(max(value, 0), 100)
        session.setDeviceVolume(Float(value) / 100)
        status.volume = value
    }

    private func fail(_ problem: SpeakerSession.Problem) {
        status.problem = problem
        status.isPlaying = false
    }
}
