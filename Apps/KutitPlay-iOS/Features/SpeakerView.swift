import AVKit
import KutitAudio
import KutitCore
import Observation
import SwiftUI

/// One speaker playing a list: a UPnP/DLNA one (`SpeakerSession`) or a Cast one (`CastSpeaker`).
protocol SpeakerDriver: AnyObject, Sendable {
    var status: SpeakerSession.Status { get async }
    func play(at index: Int) async
    func next() async
    func previous() async
    func toggle() async
    func seek(to seconds: Double) async
    func stop() async
    func adopt() async -> Bool
    func refresh() async
    func refreshVolume() async
    func setVolume(_ value: Int) async
}

extension SpeakerSession: SpeakerDriver {}

extension MediaRenderer {
    /// The name with the way it is reached: one speaker can answer to several.
    @MainActor var labelled: String { "\(name) · \(Cast.isCast(self) ? "Google Cast" : "UPnP/DLNA")" }
}

/// Sends songs to a speaker instead of playing them here.
@MainActor
@Observable
final class SpeakerOutput {
    private(set) var found: [MediaRenderer] = []
    private(set) var scanning = false
    private(set) var renderer: MediaRenderer?
    private(set) var songs: [RendererSong] = []
    /// The library tracks behind `songs`, in the same order.
    private var tracks: [Track] = []
    private(set) var status = SpeakerSession.Status() {
        didSet { if status != oldValue { changed?() } }
    }
    /// Told when what the speaker is doing changes, or it is let go.
    @ObservationIgnored var changed: (() -> Void)?
    private var session: (any SpeakerDriver)?
    /// Serves this session's songs from this device; nil when the speaker fetches them all itself.
    private var server: PhoneServer?
    private var polling: Task<Void, Never>?
    /// Goes up with every start and stop, so that a slow reconnection cannot undo one.
    private var turn = 0
    private var reconnecting = false

    /// What was sent to the speaker, kept so that the app can take it up again.
    private struct Saved: Codable {
        struct Item: Codable {
            var song: RendererSong
            var ref: TrackRef
            var url: URL
            var album: String?
            var artwork: String?
        }
        var renderer: MediaRenderer
        var items: [Item]
    }

    private static let savedKey = "speakerSession"

    /// The app was last playing to a Cast device, so the SDK is needed to find it again.
    static var lastWasCast: Bool {
        UserDefaults.standard.data(forKey: savedKey)
            .flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
            .map { Cast.isCast($0.renderer) } ?? false
    }

    /// The track the speaker is on; nil when nothing is sent to one.
    var track: Track? { tracks.indices.contains(status.index) ? tracks[status.index] : nil }

    func scan() async {
        guard !scanning else { return }
        scanning = true
        defer { scanning = false }
        let locations = await Task.detached {
            SSDP.locations(hosts: SSDP.localHosts(), search: SSDP.renderers)
        }.value
        for location in locations {
            guard let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: location, timeoutInterval: 8)),
                  let renderer = AVTransport.renderer(description: data, at: location),
                  !found.contains(renderer) else { continue }
            found.append(renderer)
        }
    }

    func start(on renderer: MediaRenderer, songs: [RendererSong], tracks: [Track], at index: Int,
               server: PhoneServer?) async {
        // Going from Cast to UPnP ends the Cast connection. From one Cast device to another, the
        // SDK has already moved over, and ending here would cut the new one.
        if let old = self.renderer, Cast.isCast(old), !Cast.isCast(renderer) { Cast.end() }
        await release()
        turn += 1
        self.server = server
        let session = Self.session(renderer, songs)
        (self.session, self.renderer, self.songs, self.tracks) = (session, renderer, songs, tracks)
        status = SpeakerSession.Status(index: index, isPlaying: true)
        save()
        watch(session) { await $0.play(at: index) }
    }

    /// Takes up a speaker again after the app was closed or in the background.
    func reconnect() async {
        guard !reconnecting else { return }
        reconnecting = true
        defer { reconnecting = false }
        if let session {
            // The system closes the server of an app it has put aside.
            _ = try? await server?.start()
            if await session.adopt(), session === self.session { status = await session.status }
            return
        }
        guard let data = UserDefaults.standard.data(forKey: Self.savedKey),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        let mine = turn
        let songs = saved.items.map(\.song)
        let session = Self.session(saved.renderer, songs)
        guard await session.adopt() else { return }
        let adopted = await session.status
        guard mine == turn else { return }
        (self.session, renderer, self.songs) = (session, saved.renderer, songs)
        tracks = saved.items.map { item in
            var metadata = TrackMetadata()
            (metadata.title, metadata.artist, metadata.album) = (item.song.title, item.song.artist, item.album)
            metadata.duration = item.song.duration
            return Track(url: item.url, metadata: metadata, artwork: item.artwork, ref: item.ref)
        }
        status = adopted
        watch(session) { _ in }
    }

    private func save() {
        guard let renderer else { return }
        let items = zip(songs, tracks).map {
            Saved.Item(song: $0, ref: $1.ref, url: $1.url, album: $1.metadata.album, artwork: $1.artwork)
        }
        let data = try? JSONEncoder().encode(Saved(renderer: renderer, items: items))
        UserDefaults.standard.set(data, forKey: Self.savedKey)
    }

    private static func session(_ renderer: MediaRenderer, _ songs: [RendererSong]) -> any SpeakerDriver {
        if Cast.isCast(renderer) { return CastSpeaker(songs: songs) }
        return SpeakerSession(renderer: renderer, songs: songs) { request in
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            return data
        }
    }

    /// Shows what the speaker is doing, about once a second.
    private func watch(_ session: any SpeakerDriver,
                       first: @escaping @Sendable (any SpeakerDriver) async -> Void) {
        polling = Task { [weak self] in
            await first(session)
            while !Task.isCancelled {
                await session.refreshVolume()
                let status = await session.status
                guard !Task.isCancelled else { return }
                self?.status = status
                try? await Task.sleep(for: .seconds(1))
                await session.refresh()
            }
        }
    }

    /// Runs a command on the speaker and shows the result.
    func command(_ action: @escaping @Sendable (any SpeakerDriver) async -> Void) {
        guard let session else { return }
        Task {
            await action(session)
            if session === self.session { status = await session.status }
        }
    }

    /// Lets the speaker go, and ends a Cast connection with it.
    func stop() async {
        let cast = renderer.map(Cast.isCast) == true
        await release()
        if cast { Cast.end() }
    }

    /// Forgets the speaker without ending a Cast connection.
    func release() async {
        turn += 1
        UserDefaults.standard.removeObject(forKey: Self.savedKey)
        let old = server
        server = nil
        defer { Task { await old?.stop() } }
        guard let session else { return }
        polling?.cancel()
        (self.session, renderer, songs, tracks) = (nil, nil, [], [])
        changed?()
        await session.stop()
    }
}

/// What the player screens show and control: the speaker while one has the music, else this device.
extension AppModel {
    var shownTrack: Track? { speaker.track.map(latest) ?? nowPlaying }
    var shownDuration: Double { speaker.track == nil ? playback.format?.duration ?? 0 : speaker.status.duration }
    var shownPosition: Double { speaker.track == nil ? controller.position : speaker.status.position }
    var shownIsPlaying: Bool { speaker.track == nil ? playback.wantsToPlay : speaker.status.isPlaying }

    func togglePlay() {
        if speaker.track == nil { command { await $0.toggle() } } else { speaker.command { await $0.toggle() } }
    }

    func playNext() {
        if speaker.track == nil { command { await $0.next() } } else { speaker.command { await $0.next() } }
    }

    func playPrevious() {
        if speaker.track == nil { command { await $0.previous() } } else { speaker.command { await $0.previous() } }
    }

    /// `done` runs once the new place can be read back.
    func seek(to seconds: Double, done: @escaping @MainActor @Sendable () -> Void) {
        if speaker.track == nil {
            command {
                await $0.seek(to: seconds)
                await done()
            }
        } else {
            speaker.command {
                await $0.seek(to: seconds)
                await done()
            }
        }
    }
}

struct SpeakerView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss

    private var speaker: SpeakerOutput { model.speaker }

    var body: some View {
        NavigationStack {
            List {
                if let renderer = speaker.renderer { playing(on: renderer) }
                Section {
                    HStack {
                        Text("AirPlay")
                        Spacer()
                        AirPlayButton().frame(width: 28, height: 28)
                    }
                } footer: {
                    Text("iPhone gửi âm thanh đến loa, nên phát được mọi bài, kể cả file trong máy; âm thanh đi qua xử lý của hệ thống. Khi đổi đầu ra, app tạm dừng: bấm Phát để nghe tiếp.")
                }
                Section {
                    HStack {
                        Text("Google Cast")
                        Spacer()
                        CastButton(model: model).frame(width: 28, height: 28)
                    }
                } footer: {
                    Text("Chạm nút Cast để chọn thiết bị. File trong máy và nhạc đám mây được iPhone chuyển cho thiết bị, nên hãy giữ app mở. Cast không hỗ trợ ALAC, AIFF. Thư viện Cast của Google tự gửi dữ liệu chẩn đoán và sử dụng cho Google.")
                }
                Section {
                    ForEach(speaker.found) { renderer in
                        Button { model.playOnSpeaker(renderer) } label: {
                            Label(renderer.labelled, systemImage: "hifispeaker")
                        }
                    }
                    if speaker.scanning {
                        HStack { ProgressView(); Text("Đang quét mạng…") }
                    } else {
                        if speaker.found.isEmpty { Text("Chưa thấy loa nào").foregroundStyle(Theme.secondary) }
                        Button("Quét lại", systemImage: "arrow.clockwise") { Task { await speaker.scan() } }
                    }
                } header: {
                    Text("Loa UPnP tìm thấy")
                } footer: {
                    Text("Chạm vào loa để phát bài đang mở ra loa đó, bằng âm lượng loa đang đặt. Loa tự tải file, nên chất âm do loa quyết định. File trong máy và nhạc đám mây được iPhone chuyển cho loa qua Wi-Fi: hãy giữ app mở, vì khi khoá máy hoặc rời app nhạc có thể ngắt.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Loa trong mạng")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Xong") { dismiss() } }
        }
        .task { await speaker.scan() }
        .alert("Thông báo", isPresented: Binding(get: { model.message != nil },
                                                set: { if !$0 { model.message = nil } })) {
        } message: {
            Text(model.message ?? "")
        }
    }

    private func playing(on renderer: MediaRenderer) -> some View {
        let status = speaker.status
        let song = speaker.songs.indices.contains(status.index) ? speaker.songs[status.index] : nil
        return Section(String(localized: "Đang phát ra \(renderer.labelled)")) {
            VStack(alignment: .leading, spacing: 4) {
                Text(song?.title ?? "").font(.system(.headline, design: .serif))
                if let problem = status.problem {
                    Text(text(of: problem)).font(.caption).foregroundStyle(.orange)
                } else {
                    Text("\(time(status.position)) / \(time(status.duration))")
                        .font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary)
                }
            }
            SpeakerVolume(speaker: speaker)
            HStack {
                Button("Bài trước", systemImage: "backward.fill") { speaker.command { await $0.previous() } }
                Spacer()
                Button(status.isPlaying ? String(localized: "Tạm dừng") : String(localized: "Phát"),
                       systemImage: status.isPlaying ? "pause.fill" : "play.fill") {
                    speaker.command { await $0.toggle() }
                }
                Spacer()
                Button("Bài sau", systemImage: "forward.fill") { speaker.command { await $0.next() } }
            }
            .labelStyle(.iconOnly).font(.title2).buttonStyle(.borderless)
            Button("Dừng phát ra loa", systemImage: "stop.circle") { Task { await speaker.stop() } }
        }
    }

    private func text(of problem: SpeakerSession.Problem) -> String {
        switch problem {
        case .unreachable: String(localized: "Mất liên lạc với loa.")
        case .refused: String(localized: "Loa không phát được bài này.")
        case .takenOver: String(localized: "Loa đang được thiết bị khác điều khiển.")
        }
    }

    private func time(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond))
    }
}

/// The speaker's own volume. Nothing is sent until the finger lifts.
struct SpeakerVolume: View {
    let speaker: SpeakerOutput
    @State private var dragged: Double?

    var body: some View {
        if let volume = speaker.status.volume {
            HStack(spacing: 12) {
                Button("Giảm âm lượng loa", systemImage: "speaker.minus.fill") { set(volume - 2) }
                Slider(value: Binding(get: { dragged ?? Double(volume) }, set: { dragged = $0 }), in: 0...100) { editing in
                    guard !editing, let target = dragged else { return }
                    set(Int(target.rounded()))
                }
                .accessibilityLabel("Âm lượng loa")
                Button("Tăng âm lượng loa", systemImage: "speaker.plus.fill") { set(volume + 2) }
                Text("\(Int((dragged ?? Double(volume)).rounded()))").font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.secondary).frame(minWidth: 26, alignment: .trailing)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
    }

    private func set(_ value: Int) {
        speaker.command { await $0.setVolume(value) }
        // Keep the thumb where it was left until the new value is read back.
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            dragged = nil
        }
    }
}

/// Apple's own list of outputs. The system does the sending; the app only plays as usual.
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.tintColor = UIColor(Theme.accent)
        picker.activeTintColor = UIColor(Theme.accent)
        return picker
    }

    func updateUIView(_ picker: AVRoutePickerView, context: Context) {}
}
