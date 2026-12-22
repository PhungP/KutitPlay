import KutitAudio
import KutitCore
import SwiftUI

struct NowPlayingView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// Set while the slider is dragged; the engine is only asked to seek on release.
    @State private var scrubbing: Double?

    private var track: Track? { model.playback.track }

    var body: some View {
        NavigationStack {
            // Scrolls so that large text sizes never push the controls off screen.
            ScrollView {
                VStack(spacing: 20) {
                    cover
                    titles
                    timeline
                    controls
                    technical
                }
                .padding(.horizontal, 24)
                .padding(.bottom)
            }
            .background(Theme.background)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng", systemImage: "chevron.down") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink { QueueView(model: model) } label: {
                        Label("Hàng đợi", systemImage: "list.bullet")
                    }
                }
            }
        }
    }

    private var cover: some View {
        GeometryReader { space in
            ArtworkView(url: track?.artwork.map(model.artwork.url), side: space.size.width)
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 420)
    }

    private var titles: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(track?.title ?? "").font(.system(.title2, design: .serif).weight(.semibold))
                    .foregroundStyle(Theme.text)
                let parts = [track?.metadata.artist, track?.metadata.album].compactMap { $0 }
                Text(parts.joined(separator: " · ")).foregroundStyle(Theme.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 12)
            // Favourites point at library files; a streamed track is not one.
            if let track, track.ref.rootID != CloudStreams.rootID {
                let liked = model.favoriteRefs.contains(track.ref)
                Button(liked ? "Bỏ yêu thích" : "Yêu thích", systemImage: liked ? "heart.fill" : "heart") {
                    model.toggleFavorite(track)
                }
                .labelStyle(.iconOnly)
                .font(.title2)
            }
        }
    }

    private var timeline: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let duration = model.playback.format?.duration ?? 0
            let position = min(scrubbing ?? model.controller.position, duration)
            VStack(spacing: 4) {
                Slider(value: Binding(get: { position }, set: { scrubbing = $0 }),
                       in: 0...max(duration, 0.001)) { editing in
                    guard !editing, let target = scrubbing else { return }
                    model.command {
                        await $0.seek(to: target)
                        await MainActor.run { scrubbing = nil }
                    }
                }
                .accessibilityLabel("Vị trí phát")
                .accessibilityValue("\(time(position)) trên \(time(duration))")
                HStack {
                    Text(time(position))
                    Spacer()
                    Text("−" + time(duration - position))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(Theme.secondary)
                .accessibilityHidden(true)
            }
        }
    }

    private var controls: some View {
        let repeatMode = model.playback.repeatMode
        let shuffled = model.playback.isShuffled
        return HStack {
            Button("Trộn bài", systemImage: "shuffle") {
                model.command { await $0.setShuffled(!shuffled) }
            }
            .foregroundStyle(shuffled ? Theme.accent : Theme.secondary)
            .font(.title3)
            .accessibilityValue(shuffled ? "Bật" : "Tắt")
            Spacer()
            Button("Bài trước", systemImage: "backward.fill") { model.command { await $0.previous() } }
            Spacer()
            Button(model.playback.state == .playing ? "Tạm dừng" : "Phát",
                   systemImage: model.playback.state == .playing ? "pause.circle.fill" : "play.circle.fill") {
                model.command { await $0.toggle() }
            }
            .font(.system(size: 64))
            Spacer()
            Button("Bài sau", systemImage: "forward.fill") { model.command { await $0.next() } }
            Spacer()
            Button("Lặp lại", systemImage: repeatMode == .one ? "repeat.1" : "repeat") {
                let next: RepeatMode = switch repeatMode {
                case .off: .all
                case .all: .one
                case .one: .off
                }
                model.command { await $0.setRepeatMode(next) }
            }
            .foregroundStyle(repeatMode == .off ? Theme.secondary : Theme.accent)
            .font(.title3)
            .accessibilityValue(repeatMode == .off ? "Tắt" : repeatMode == .all ? "Cả danh sách" : "Một bài")
        }
        .labelStyle(.iconOnly)
        .font(.title)
    }

    /// Source format, then what the system reports for the output, never what was requested.
    private var technical: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            VStack(spacing: 4) {
                if let format = model.playback.format, let track {
                    let depth = format.integerBits.map { "\($0)-bit " } ?? ""
                    Text("\(track.url.pathExtension.uppercased()) · \(depth)\(kHz(format.sampleRate))")
                }
                if let output = model.controller.outputInfo {
                    Text("Đầu ra: \(output.routeName) · \(kHz(output.sampleRate))")
                    if output.underruns > 0 { Text("Số lần hụt dữ liệu: \(output.underruns)") }
                }
                if let problem = model.playback.problem { Text(problem).foregroundStyle(.orange) }
            }
            .font(.footnote.monospacedDigit())
            .foregroundStyle(Theme.secondary)
            .accessibilityElement(children: .combine)
        }
    }

    private func time(_ seconds: Double) -> String {
        let total = Int(max(0, seconds).rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func kHz(_ rate: Double) -> String {
        "\((rate / 1000).formatted()) kHz"
    }
}

struct QueueView: View {
    let model: AppModel
    @State private var tracks: [Track] = []

    var body: some View {
        ScrollViewReader { scroll in
            List(Array(tracks.enumerated()), id: \.offset) { index, track in
                let isCurrent = index == model.playback.queuePosition
                Button { model.command { await $0.jump(to: index) } } label: {
                    TrackRow(model: model, track: track)
                }
                .listRowBackground(isCurrent ? Theme.surfaceRaised : Theme.surface)
                .accessibilityValue(isCurrent ? "Đang phát" : "")
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            // The order changes with shuffle and when a new list is started.
            .task(id: [model.playback.isShuffled ? 1 : 0, model.playback.queueCount]) {
                tracks = await model.controller.upcoming
                scroll.scrollTo(model.playback.queuePosition, anchor: .center)
            }
        }
        .navigationTitle("Hàng đợi")
    }
}
