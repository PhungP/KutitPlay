import Foundation
import KutitCore

public struct PlaybackSnapshot: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case idle, paused, playing
        /// Fetching a file that is not on the device; it plays when it arrives.
        case loading
        case failed(String)
    }

    public var state: State = .idle
    public var track: Track?
    public var format: SourceFormat?
    public var pauseReason: PauseReason?
    public var isShuffled = false
    /// Index of the current track in play order.
    public var queuePosition = 0
    public var queueCount = 0
    public var repeatMode: RepeatMode = .off

    public var wantsToPlay: Bool { state == .playing || state == .loading }

    public init() {}
}

/// Single source of truth for playback: owns the queue and drives the engine.
public actor PlaybackController {
    private let engine: any PlaybackEngine
    private var queue = PlaybackQueue()
    private var current = PlaybackSnapshot()
    /// How files that are not on the device are recognised and fetched.
    public struct Files: Sendable {
        let isDownloaded: @Sendable (URL) -> Bool
        let download: @Sendable (URL) async throws -> Void

        public init(isDownloaded: @escaping @Sendable (URL) -> Bool,
                    download: @escaping @Sendable (URL) async throws -> Void) {
            self.isDownloaded = isDownloaded
            self.download = download
        }

        public static let system = Files(isDownloaded: { FileAccess.isDownloaded($0) },
                                         download: { try await FileAccess.download($0) })
    }

    private let files: Files
    /// The download being waited for.
    private var fetching: UUID?
    /// Where playback stopped working, to continue from there.
    private var resumeAt = 0.0
    private var observers: [UUID: AsyncStream<PlaybackSnapshot>.Continuation] = [:]

    public init(engine: any PlaybackEngine, files: Files = .system) {
        self.engine = engine
        self.files = files
        // One stream keeps engine events in the order they happened.
        let (events, continuation) = AsyncStream<PlaybackEvent>.makeStream()
        engine.setEventHandler { continuation.yield($0) }
        Task { [weak self] in
            for await event in events { await self?.handle(event) }
        }
    }

    public var snapshot: PlaybackSnapshot { current }
    public nonisolated var position: Double { engine.position }
    public nonisolated var outputInfo: OutputInfo? { engine.outputInfo }

    public func snapshots() -> AsyncStream<PlaybackSnapshot> {
        let (stream, continuation) = AsyncStream<PlaybackSnapshot>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        observers[id] = continuation
        continuation.onTermination = { [weak self] _ in Task { await self?.remove(id) } }
        continuation.yield(current)
        return stream
    }

    public func start(_ tracks: [Track], at index: Int) {
        queue.replace(with: tracks, startingAt: index)
        load(queue.current, autoplay: true)
    }

    /// The queue and position, for saving.
    public var resumePoint: (queue: PlaybackQueue, seconds: Double) {
        (queue, current.format == nil ? 0 : engine.position)
    }

    /// Loads a saved queue, always paused: nothing may start by itself.
    /// Ignored if the user has already started something.
    public func restore(_ saved: PlaybackQueue, seconds: Double) {
        guard current.track == nil, saved.current != nil else { return }
        queue = saved
        load(queue.current, autoplay: false, from: seconds)
    }

    public var upcoming: [Track] { queue.ordered }

    /// Plays the chosen item of `upcoming`.
    public func jump(to position: Int) {
        if let track = queue.jump(to: position) { load(track, autoplay: true) }
    }

    public func play() {
        guard current.track != nil, !current.wantsToPlay else { return }
        if fetching != nil {
            current.state = .loading
            return publish()
        }
        // After a failure the file must be opened again.
        if case .failed = current.state { return load(queue.current, autoplay: true, from: resumeAt) }
        do {
            try engine.play()
            current.state = .playing
            current.pauseReason = nil
        } catch {
            current.state = .failed(error.localizedDescription)
        }
        publish()
    }

    public func pause() {
        guard current.wantsToPlay else { return }
        engine.pause()
        current.state = .paused
        publish()
    }

    public func toggle() {
        current.wantsToPlay ? pause() : play()
    }

    public func next() {
        let playing = current.wantsToPlay
        if let track = queue.advance(automatic: false) { load(track, autoplay: playing) }
    }

    /// Restarts the track when more than three seconds in, otherwise goes to the previous one.
    public func previous() {
        if engine.position > 3 { return seek(to: 0) }
        let playing = current.wantsToPlay
        if let track = queue.goBack() { load(track, autoplay: playing) }
    }

    public func seek(to seconds: Double) {
        guard fetching == nil else { return }
        do { try engine.seek(to: seconds) } catch { current.state = .failed(error.localizedDescription) }
        publish()
    }

    public func setShuffled(_ on: Bool) {
        queue.setShuffled(on)
        publish()
    }

    public func setRepeatMode(_ mode: RepeatMode) {
        queue.repeatMode = mode
        publish()
    }

    func handle(_ event: PlaybackEvent) {
        switch event {
        case .finished(let url):
            // A late event from a track that was already replaced is ignored.
            guard url == current.track?.url, current.state == .playing else { return }
            if let track = queue.advance(automatic: true) {
                load(track, autoplay: true)
            } else {
                load(current.track, autoplay: false)
            }
        case .advanced(let advance):
            guard advance.from == current.track?.url, let track = queue.advance(automatic: true) else { return }
            // The queue changed just as the engine moved on: follow the queue.
            guard track.url == advance.to else { return load(track, autoplay: current.state == .playing) }
            current.track = track
            current.format = advance.format
            publish()
        case .paused(let reason):
            // Never resumed automatically: the new output may be a loud one.
            guard current.state == .playing else { return }
            current.state = .paused
            current.pauseReason = reason
            publish()
        case .failed(let message):
            resumeAt = engine.position
            current.state = .failed(message)
            publish()
        }
    }

    private func load(_ track: Track?, autoplay: Bool, from seconds: Double = 0) {
        guard let track else { return }
        current.track = track
        current.format = nil
        current.pauseReason = nil
        fetching = nil
        resumeAt = seconds
        if track.url.isFileURL && !files.isDownloaded(track.url) {
            return fetch(track, autoplay: autoplay)
        }
        do {
            current.format = try engine.prepare(track.url)
            if seconds > 0 { try engine.seek(to: seconds) }
            if autoplay { try engine.play() }
            current.state = autoplay ? .playing : .paused
        } catch {
            engine.stop()
            current.state = .failed(error.localizedDescription)
        }
        publish()
    }

    private func fetch(_ track: Track, autoplay: Bool) {
        engine.stop()
        let id = UUID()
        fetching = id
        current.state = autoplay ? .loading : .paused
        publish()
        Task { [files] in
            do {
                try await files.download(track.url)
                arrived(id, track, error: nil)
            } catch {
                arrived(id, track, error: error.localizedDescription)
            }
        }
    }

    /// Ignored when something else was chosen while this was downloading.
    private func arrived(_ id: UUID, _ track: Track, error: String?) {
        guard fetching == id else { return }
        fetching = nil
        if let error {
            current.state = .failed(error)
            return publish()
        }
        // `load` must not download again if the provider still reports it missing.
        let autoplay = current.state == .loading
        do {
            current.format = try engine.prepare(track.url)
            if resumeAt > 0 { try engine.seek(to: resumeAt) }
            if autoplay { try engine.play() }
            current.state = autoplay ? .playing : .paused
        } catch {
            engine.stop()
            current.state = .failed(error.localizedDescription)
        }
        publish()
    }

    private func publish() {
        engine.setNext(queue.following?.url)
        current.isShuffled = queue.isShuffled
        current.queuePosition = queue.playPosition
        current.queueCount = queue.tracks.count
        current.repeatMode = queue.repeatMode
        for observer in observers.values { observer.yield(current) }
    }

    private func remove(_ id: UUID) {
        observers[id] = nil
    }
}
