import Foundation
import KutitCore
import Testing
@testable import KutitAudio

private final class FakeEngine: PlaybackEngine, @unchecked Sendable {
    var prepared: [String] = []
    var isPlaying = false
    var failing: Set<String> = []
    var position = 0.0
    var outputInfo: OutputInfo? { nil }

    var next: String?
    func setNext(_ url: URL?) { next = url?.lastPathComponent }
    func setEventHandler(_ handler: @escaping @Sendable (PlaybackEvent) -> Void) {}
    func prepare(_ url: URL) throws -> SourceFormat {
        isPlaying = false
        prepared.append(url.lastPathComponent)
        if failing.contains(url.lastPathComponent) { throw DecoderError.cannotOpen(-1) }
        return SourceFormat(sampleRate: 44_100, channels: 2, integerBits: 16, isLossless: true, totalFrames: 44_100)
    }
    func play() throws { isPlaying = true }
    func pause() { isPlaying = false }
    func seek(to seconds: Double) throws { position = seconds }
    func stop() { isPlaying = false }
}

private let tracks = ["a.wav", "b.wav"].map { Track(url: URL(fileURLWithPath: "/t/\($0)")) }

@Test func finishedTrackAdvancesAndStopsAtTheEnd() async {
    let engine = FakeEngine()
    let controller = PlaybackController(engine: engine)
    await controller.start(tracks, at: 0)
    await controller.handle(.finished(tracks[0].url))
    #expect(await controller.snapshot.track == tracks[1])
    await controller.handle(.finished(tracks[0].url))  // late event: ignored
    #expect(engine.prepared == ["a.wav", "b.wav"])
    await controller.handle(.finished(tracks[1].url))
    #expect(await controller.snapshot.state == .paused)
    #expect(!engine.isPlaying)
}

@Test func routeChangePausesAndNothingResumesIt() async {
    let engine = FakeEngine()
    let controller = PlaybackController(engine: engine)
    await controller.start(tracks, at: 0)
    await controller.handle(.paused(.routeChanged))
    #expect(await controller.snapshot.state == .paused)
    #expect(await controller.snapshot.pauseReason == .routeChanged)
    await controller.handle(.finished(tracks[0].url))
    #expect(await controller.snapshot.track == tracks[0])
}

@Test func nextWhilePausedStaysPaused() async {
    let engine = FakeEngine()
    let controller = PlaybackController(engine: engine)
    await controller.start(tracks, at: 0)
    await controller.pause()
    await controller.next()
    #expect(await controller.snapshot.state == .paused)
    #expect(!engine.isPlaying)
}

@Test func unreadableFileReportsFailure() async {
    let engine = FakeEngine()
    engine.failing = ["a.wav"]
    let controller = PlaybackController(engine: engine)
    await controller.start(tracks, at: 0)
    guard case .failed = await controller.snapshot.state else { return #expect(Bool(false)) }
    #expect(!engine.isPlaying)
}

@Test func restoredQueueIsPausedAtItsPosition() async {
    let engine = FakeEngine()
    let controller = PlaybackController(engine: engine)
    var queue = PlaybackQueue()
    queue.replace(with: tracks, startingAt: 1)
    await controller.restore(queue, seconds: 7)
    #expect(await controller.snapshot.state == .paused)
    #expect(await controller.snapshot.track == tracks[1])
    #expect(engine.position == 7 && !engine.isPlaying)
    #expect(await controller.resumePoint.seconds == 7)
}

@Test func restoreDoesNotReplaceWhatTheUserStarted() async {
    let engine = FakeEngine()
    let controller = PlaybackController(engine: engine)
    await controller.start(tracks, at: 0)
    var queue = PlaybackQueue()
    queue.replace(with: tracks, startingAt: 1)
    await controller.restore(queue, seconds: 7)
    #expect(await controller.snapshot.track == tracks[0])
    #expect(engine.isPlaying)
}

@Test func jumpingInTheQueuePlaysThatTrack() async {
    let engine = FakeEngine()
    let controller = PlaybackController(engine: engine)
    await controller.start(tracks, at: 0)
    await controller.jump(to: 1)
    #expect(await controller.snapshot.track == tracks[1])
    #expect(await controller.snapshot.queuePosition == 1)
    #expect(engine.isPlaying)
}

@Test func gaplessAdvanceMovesTheQueueWithoutReloading() async {
    let engine = FakeEngine()
    let controller = PlaybackController(engine: engine)
    await controller.start(tracks, at: 0)
    #expect(engine.next == "b.wav")
    let format = SourceFormat(sampleRate: 44_100, channels: 2, integerBits: 16, isLossless: true, totalFrames: 1)
    await controller.handle(.advanced(.init(from: tracks[0].url, to: tracks[1].url, format: format)))
    #expect(await controller.snapshot.track == tracks[1])
    #expect(await controller.snapshot.state == .playing)
    #expect(engine.prepared == ["a.wav"])
    #expect(engine.next == nil)
    await controller.setRepeatMode(.all)
    #expect(engine.next == "a.wav")
}

@Test func aFileThatIsNotDownloadedIsFetchedThenPlayed() async throws {
    let engine = FakeEngine()
    let controller = PlaybackController(engine: engine, files: .init(
        isDownloaded: { $0.lastPathComponent != "a.wav" },
        download: { _ in try await Task.sleep(for: .milliseconds(50)) }))
    await controller.start(tracks, at: 0)
    #expect(await controller.snapshot.state == .loading)
    #expect(engine.prepared.isEmpty)
    // A busy machine can take far longer than the download itself.
    for _ in 0..<500 where await controller.snapshot.state != .playing {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(await controller.snapshot.state == .playing)
    #expect(engine.prepared == ["a.wav"])
}

@Test func choosingAnotherTrackAbandonsTheDownload() async throws {
    let engine = FakeEngine()
    let controller = PlaybackController(engine: engine, files: .init(
        isDownloaded: { $0.lastPathComponent != "a.wav" },
        download: { _ in try await Task.sleep(for: .milliseconds(50)) }))
    await controller.start(tracks, at: 0)
    await controller.next()
    try await Task.sleep(for: .milliseconds(300))
    #expect(engine.prepared == ["b.wav"])
    #expect(await controller.snapshot.state == .playing)
}

@Test func playingAfterAFailureContinuesWhereItStopped() async {
    let engine = FakeEngine()
    let controller = PlaybackController(engine: engine, files: .init(isDownloaded: { _ in true },
                                                                    download: { _ in }))
    await controller.start(tracks, at: 0)
    engine.position = 42
    await controller.handle(.failed("mất mạng"))
    engine.position = 0
    await controller.play()
    #expect(engine.position == 42)
    #expect(await controller.snapshot.state == .playing)
}

@Test func decoderFailuresReadAsSentences() {
    let text = DecoderError.cannotOpen(2003334207).localizedDescription
    #expect(text.contains("2003334207") && !text.contains("cannotOpen"))
    #expect(DecoderError.unsupportedChannels(6).localizedDescription.contains("6"))
}
