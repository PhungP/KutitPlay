import KutitAudio
import KutitCore
import Observation
import SwiftUI

/// Sends songs to a UPnP/DLNA speaker instead of playing them here.
@MainActor
@Observable
final class SpeakerOutput {
    private(set) var found: [MediaRenderer] = []
    private(set) var scanning = false
    private(set) var renderer: MediaRenderer?
    private(set) var songs: [RendererSong] = []
    private(set) var status = SpeakerSession.Status()
    private var session: SpeakerSession?
    private var polling: Task<Void, Never>?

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

    func start(on renderer: MediaRenderer, songs: [RendererSong], at index: Int) async {
        await stop()
        let session = SpeakerSession(renderer: renderer, songs: songs) { request in
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            return data
        }
        (self.session, self.renderer, self.songs) = (session, renderer, songs)
        status = SpeakerSession.Status(index: index, isPlaying: true)
        polling = Task { [weak self] in
            await session.play(at: index)
            while !Task.isCancelled {
                let status = await session.status
                guard !Task.isCancelled else { return }
                self?.status = status
                try? await Task.sleep(for: .seconds(1))
                await session.refresh()
            }
        }
    }

    /// Runs a command on the speaker and shows the result.
    func command(_ action: @escaping @Sendable (SpeakerSession) async -> Void) {
        guard let session else { return }
        Task {
            await action(session)
            if session === self.session { status = await session.status }
        }
    }

    func stop() async {
        guard let session else { return }
        polling?.cancel()
        (self.session, renderer, songs) = (nil, nil, [])
        await session.stop()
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
                    ForEach(speaker.found) { renderer in
                        Button { model.playOnSpeaker(renderer) } label: {
                            Label(renderer.name, systemImage: "hifispeaker")
                        }
                    }
                    if speaker.scanning {
                        HStack { ProgressView(); Text("Đang quét mạng…") }
                    } else {
                        if speaker.found.isEmpty { Text("Chưa thấy loa nào").foregroundStyle(Theme.secondary) }
                        Button("Quét lại", systemImage: "arrow.clockwise") { Task { await speaker.scan() } }
                    }
                } header: {
                    Text("Loa tìm thấy")
                } footer: {
                    Text("Chạm vào loa để phát bài đang mở ra loa đó, bằng âm lượng loa đang đặt. Chỉ gửi được nhạc từ máy chủ NAS/UPnP. Loa tự tải file, nên chất âm do loa quyết định. Giữ app mở để tự chuyển bài.")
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
        return Section(String(localized: "Đang phát ra \(renderer.name)")) {
            VStack(alignment: .leading, spacing: 4) {
                Text(song?.title ?? "").font(.system(.headline, design: .serif))
                if let problem = status.problem {
                    Text(text(of: problem)).font(.caption).foregroundStyle(.orange)
                } else {
                    Text("\(time(status.position)) / \(time(status.duration))")
                        .font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary)
                }
            }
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
