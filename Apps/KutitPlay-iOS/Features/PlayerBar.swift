import KutitAudio
import SwiftUI

/// The mini player. Tapping the cover or title opens Now Playing.
struct PlayerBar: View {
    let model: AppModel
    @State private var showingNowPlaying = false
    @Environment(\.verticalSizeClass) private var verticalSize

    private var sideways: Bool { verticalSize == .compact }

    var body: some View {
        VStack(spacing: 0) {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                let duration = model.shownDuration
                ProgressView(value: min(model.shownPosition, duration), total: max(duration, 0.001))
            }
            .accessibilityHidden(true)
            HStack(spacing: 16) {
                Button { showingNowPlaying = true } label: { summary }
                    .buttonStyle(.plain)
                    .accessibilityHint("Mở màn hình đang phát")
                Button(model.shownIsPlaying ? String(localized: "Tạm dừng") : String(localized: "Phát"),
                       systemImage: model.shownIsPlaying ? "pause.fill" : "play.fill") {
                    model.togglePlay()
                }
                Button("Bài sau", systemImage: "forward.fill") { model.playNext() }
            }
            .labelStyle(.iconOnly)
            .font(.title2)
            .padding(.horizontal)
            .padding(.vertical, sideways ? 2 : 8)
        }
        .background(Theme.surfaceRaised)
        .sheet(isPresented: $showingNowPlaying) { NowPlayingView(model: model) }
    }

    private var summary: some View {
        HStack(spacing: 12) {
            ArtworkView(url: model.shownTrack?.artwork.map(model.artwork.url), side: sideways ? 32 : 48)
            // One line on its side, to leave the height to the list.
            let lines = sideways ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
                : AnyLayout(VStackLayout(alignment: .leading))
            lines {
                Text(model.shownTrack?.title ?? "").font(.system(.headline, design: .serif))
                Text(model.speaker.renderer.map { String(localized: "Đang phát ra \($0.labelled)") }
                     ?? model.playback.problem ?? model.shownTrack?.metadata.artist ?? "")
                    .font(.subheadline)
                    .foregroundStyle(model.playback.problem == nil || model.speaker.track != nil ? Theme.secondary : .orange)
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
