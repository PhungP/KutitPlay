import KutitAudio
import SwiftUI

/// The mini player. Tapping the cover or title opens Now Playing.
struct PlayerBar: View {
    let model: AppModel
    @State private var showingNowPlaying = false

    var body: some View {
        VStack(spacing: 0) {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                let duration = model.playback.format?.duration ?? 0
                ProgressView(value: min(model.controller.position, duration), total: max(duration, 0.001))
            }
            .accessibilityHidden(true)
            HStack(spacing: 16) {
                Button { showingNowPlaying = true } label: { summary }
                    .buttonStyle(.plain)
                    .accessibilityHint("Mở màn hình đang phát")
                Button(model.playback.wantsToPlay ? String(localized: "Tạm dừng") : String(localized: "Phát"),
                       systemImage: model.playback.wantsToPlay ? "pause.fill" : "play.fill") {
                    model.command { await $0.toggle() }
                }
                Button("Bài sau", systemImage: "forward.fill") { model.command { await $0.next() } }
            }
            .labelStyle(.iconOnly)
            .font(.title2)
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .background(Theme.surfaceRaised)
        .sheet(isPresented: $showingNowPlaying) { NowPlayingView(model: model) }
    }

    private var summary: some View {
        HStack(spacing: 12) {
            ArtworkView(url: model.nowPlaying?.artwork.map(model.artwork.url), side: 48)
            VStack(alignment: .leading) {
                Text(model.nowPlaying?.title ?? "").font(.system(.headline, design: .serif))
                Text(model.speaker.renderer.map { String(localized: "Đang phát ra \($0.name)") }
                     ?? model.playback.problem ?? model.nowPlaying?.metadata.artist ?? "")
                    .font(.subheadline)
                    .foregroundStyle(model.playback.problem == nil ? Theme.secondary : .orange)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

extension PlaybackSnapshot {
    /// Why nothing is playing, when the user did not ask for that.
    var problem: String? {
        if case .failed(let message) = state { return message }
        if state == .loading { return String(localized: "Đang tải file về máy…") }
        return switch pauseReason {
        case .routeChanged: String(localized: "Đã dừng vì đầu ra thay đổi")
        case .interrupted: String(localized: "Đã dừng vì bị ngắt")
        case .servicesReset: String(localized: "Đã dừng vì hệ thống âm thanh khởi động lại")
        case nil: nil
        }
    }
}
