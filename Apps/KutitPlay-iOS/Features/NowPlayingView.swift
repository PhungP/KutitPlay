import AVFAudio
import KutitAudio
import KutitCore
import SwiftUI

struct NowPlayingView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// Set while the slider is dragged; the engine is only asked to seek on release.
    @State private var scrubbing: Double?
    @State private var showingAudioInfo = false
    @State private var showingSpeakers = false
    @State private var findingCover: Track?
    @Environment(\.verticalSizeClass) private var verticalSize

    /// A phone on its side: too low to stack the cover above the controls.
    private var sideways: Bool { verticalSize == .compact }
    private var track: Track? { model.shownTrack }
    private var onSpeaker: Bool { model.speaker.track != nil }

    var body: some View {
        NavigationStack {
            Group {
                if sideways {
                    // Two equal halves, each centred: the cover on one, the controls on the other.
                    GeometryReader { space in
                        HStack(spacing: 32) {
                            cover.frame(maxWidth: .infinity, maxHeight: .infinity)
                            scrolled(spacing: 8, minHeight: space.size.height - 24)
                                .frame(maxWidth: .infinity)
                        }
                        .padding(.vertical, 12)
                    }
                    .padding(.horizontal, 24)
                    // Centred on the screen, not under the bar: its two buttons sit clear of both halves.
                    .ignoresSafeArea(.container, edges: .top)
                } else {
                    scrolled(spacing: 20, withCover: true)
                }
            }
            .background(Theme.background)
            .navigationBarTitleDisplayMode(.inline)
            // Connecting a speaker can fail, or find nothing it can play.
            .alert("Thông báo", isPresented: Binding(get: { model.message != nil && !showingSpeakers },
                                                    set: { if !$0 { model.message = nil } })) {
            } message: {
                Text(model.message ?? "")
            }
            .sheet(item: $findingCover) { CoverSearchView(model: model, track: $0) }
            .sheet(isPresented: $showingAudioInfo) { AudioInfoView(model: model) }
            .sheet(isPresented: $showingSpeakers) { SpeakerView(model: model) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng", systemImage: "chevron.down") { dismiss() }
                }
                // AirPlay moves what this device plays, so not while a speaker fetches for itself.
                if !onSpeaker {
                    ToolbarItem(placement: .primaryAction) {
                        AirPlayButton().frame(width: 28, height: 28)
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    CastButton(model: model).frame(width: 28, height: 28)
                }
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink { QueueView(model: model) } label: {
                        Label("Hàng đợi", systemImage: "list.bullet")
                    }
                }
            }
        }
    }

    /// Scrolls so that large text sizes never push the controls off screen.
    private func scrolled(spacing: CGFloat, withCover: Bool = false, minHeight: CGFloat = 0) -> some View {
        ScrollView {
            VStack(spacing: spacing) {
                if withCover { cover }
                titles
                timeline
                controls
                if onSpeaker { SpeakerVolume(speaker: model.speaker) }
                technical
                // Side by side where height is what is short.
                let buttons = sideways ? AnyLayout(HStackLayout(spacing: 24)) : AnyLayout(VStackLayout(spacing: spacing))
                buttons {
                    // It describes what this device is playing, not the speaker.
                    if !onSpeaker {
                        Button("Thông tin âm thanh", systemImage: "waveform") { showingAudioInfo = true }
                    }
                    Button(model.speaker.renderer.map { String(localized: "Đang phát ra \($0.labelled)") }
                           ?? String(localized: "Loa trong mạng"), systemImage: "hifispeaker") { showingSpeakers = true }
                }
                .font(.footnote)
            }
            .padding(.horizontal, withCover ? 24 : 0)
            .padding(.bottom, withCover ? 16 : 0)
            // Centred when it fits, scrolled when it does not.
            .frame(minHeight: max(minHeight, 0))
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var cover: some View {
        GeometryReader { space in
            ArtworkView(url: track?.artwork.map(model.artwork.url), side: space.size.width)
        }
        .aspectRatio(1, contentMode: .fit)
        // A cover that is there is changed by holding it; a missing one gets a button.
        .contextMenu {
            if let track, track.artwork != nil, track.ref.rootID != CloudStreams.rootID {
                Button("Đổi ảnh bìa", systemImage: "photo") { findingCover = track }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let track, track.artwork == nil, track.ref.rootID != CloudStreams.rootID {
                Button("Tìm ảnh bìa", systemImage: "photo.badge.plus") { findingCover = track }
                    .labelStyle(.iconOnly)
                    .padding(10)
                    .background(.ultraThinMaterial, in: .circle)
                    .padding(8)
            }
        }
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
                Button(liked ? String(localized: "Bỏ yêu thích") : String(localized: "action.favorite", defaultValue: "Yêu thích"), systemImage: liked ? "heart.fill" : "heart") {
                    model.toggleFavorite(track)
                }
                .labelStyle(.iconOnly)
                .font(.title2)
            }
        }
    }

    private var timeline: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let duration = model.shownDuration
            let position = min(scrubbing ?? model.shownPosition, duration)
            VStack(spacing: 4) {
                Slider(value: Binding(get: { position }, set: { scrubbing = $0 }),
                       in: 0...max(duration, 0.001)) { editing in
                    guard !editing, let target = scrubbing else { return }
                    model.seek(to: target) { scrubbing = nil }
                }
                .accessibilityLabel("Vị trí phát")
                .accessibilityValue(String(localized: "\(time(position)) trên \(time(duration))"))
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
            .disabled(onSpeaker)
            .accessibilityValue(shuffled ? String(localized: "Bật") : String(localized: "Tắt"))
            Spacer()
            Button("Bài trước", systemImage: "backward.fill") { model.playPrevious() }
            Spacer()
            Button(model.shownIsPlaying ? String(localized: "Tạm dừng") : String(localized: "Phát"),
                   systemImage: model.shownIsPlaying ? "pause.circle.fill" : "play.circle.fill") {
                model.togglePlay()
            }
            .font(.system(size: sideways ? 48 : 64))
            Spacer()
            Button("Bài sau", systemImage: "forward.fill") { model.playNext() }
            Spacer()
            Button(String(localized: "Lặp lại"), systemImage: repeatMode == .one ? "repeat.1" : "repeat") {
                let next: RepeatMode = switch repeatMode {
                case .off: .all
                case .all: .one
                case .one: .off
                }
                model.command { await $0.setRepeatMode(next) }
            }
            .foregroundStyle(repeatMode == .off ? Theme.secondary : Theme.accent)
            .font(.title3)
            .disabled(onSpeaker)
            .accessibilityValue(repeatMode == .off ? String(localized: "Tắt") : repeatMode == .all ? String(localized: "Cả danh sách") : String(localized: "Một bài"))
        }
        .labelStyle(.iconOnly)
        .font(.title)
    }

    /// Source format, then what the system reports for the output, never what was requested.
    private var technical: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            VStack(spacing: 4) {
                if onSpeaker {
                    Text("Loa tự tải file, chất âm do loa quyết định.")
                    if model.speaker.status.problem != nil {
                        Text("Loa đang gặp lỗi. Xem trong \"Loa trong mạng\".").foregroundStyle(.orange)
                    }
                } else if let format = model.playback.format, let track {
                    let depth = format.integerBits.map { "\($0)-bit " } ?? ""
                    Text("\(track.url.pathExtension.uppercased()) · \(depth)\(kHz(format.sampleRate))")
                }
                if !onSpeaker, let output = model.controller.outputInfo {
                    Text("Đầu ra: \(route(output)) · \(kHz(output.sampleRate))")
                    if output.underruns > 0 { Text("Số lần hụt dữ liệu: \(output.underruns)") }
                }
                if !onSpeaker, let problem = model.playback.problem { Text(problem).foregroundStyle(.orange) }
            }
            .font(.footnote.monospacedDigit())
            .foregroundStyle(Theme.secondary)
            .accessibilityElement(children: .combine)
        }
    }

    /// The system's output, with how it is connected when its name alone does not say.
    private func route(_ output: OutputInfo) -> String {
        let port = AVAudioSession.Port(rawValue: output.portType)
        let way: String? = switch port {
        case .airPlay: "AirPlay"
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP: "Bluetooth"
        case .usbAudio: "USB"
        case .HDMI: "HDMI"
        case .carAudio: "CarPlay"
        default: nil
        }
        return way.map { "\(output.routeName) · \($0)" } ?? output.routeName
    }

    private func time(_ seconds: Double) -> String {
        let total = Int(max(0, seconds).rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func kHz(_ rate: Double) -> String {
        "\((rate / 1000).formatted()) kHz"
    }
}

/// What the file holds and what the system says it is doing with it.
struct AudioInfoView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            // The output can change while this is open.
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let format = model.playback.format
                let output = model.controller.outputInfo
                List {
                    Section("Nguồn") {
                        if let format, let track = model.nowPlaying {
                            row(String(localized: "Định dạng"), track.url.pathExtension.uppercased())
                            row(String(localized: "Nén"), format.isLossless ? String(localized: "Không mất dữ liệu") : String(localized: "Có mất dữ liệu"))
                            row(String(localized: "Tần số lấy mẫu"), kHz(format.sampleRate))
                            row(String(localized: "Độ sâu bit"), format.integerBits.map { "\($0)-bit" } ?? String(localized: "Không áp dụng"))
                            row(String(localized: "Số kênh"), "\(format.channels)")
                        } else {
                            Text("Chưa mở bài nào")
                        }
                    }
                    SpectrumSection(model: model)
                    Section {
                        if let output {
                            row(String(localized: "Thiết bị"), output.routeName)
                            row(String(localized: "Cổng"), output.portType)
                            row(String(localized: "Tần số hệ thống báo"), kHz(output.sampleRate))
                            row(String(localized: "Số lần hụt dữ liệu"), "\(output.underruns)")
                        } else {
                            Text("Chỉ có khi đang phát")
                        }
                    } header: {
                        Text("Đầu ra")
                    } footer: {
                        if let format, let output { Text(comparison(format.sampleRate, output.sampleRate)) }
                    }
                }
                .scrollContentBackground(.hidden)
                .background(Theme.background)
            }
            .navigationTitle("Thông tin âm thanh")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Xong") { dismiss() } }
        }
    }

    private func row(_ name: String, _ value: String) -> some View {
        LabeledContent(name, value: value).accessibilityElement(children: .combine)
    }

    private func kHz(_ rate: Double) -> String {
        "\((rate / 1000).formatted()) kHz"
    }

    /// A matching rate is all that can be told from here, and it is not proof of an untouched signal.
    private func comparison(_ source: Double, _ output: Double) -> String {
        abs(source - output) < 1
            ? String(localized: "Đầu ra cùng tần số với file. Điều này chưa chứng minh tín hiệu đến thiết bị còn nguyên vẹn.")
            : String(localized: "Hệ thống đang đổi tần số từ \(kHz(source)) sang \(kHz(output)).")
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
                .accessibilityValue(isCurrent ? String(localized: "Đang phát") : "")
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
