import KutitAudio
import KutitCore
import SwiftUI

/// The spectrogram of the file that is open, drawn the way Spek draws it: time across,
/// frequency up, loudness as colour.
struct SpectrumSection: View {
    let model: AppModel

    private enum Phase { case waiting, working, failed, done(Spectrogram, CGImage) }
    @State private var state = Phase.waiting
    /// Set when the user asked for a streamed file to be measured.
    @State private var wanted: UUID?
    /// The track the shown result belongs to; the row can leave the screen and come back.
    @State private var measured: UUID?

    var body: some View {
        let track = model.nowPlaying
        Section {
            // One container for every state: the task must not restart when the state changes.
            VStack(alignment: .leading) {
                switch state {
                case .waiting:
                    if let track, !track.url.isFileURL {
                        Button("Tính phổ tần", systemImage: "waveform.path.ecg") { wanted = track.id }
                    } else {
                        Text("Chưa mở bài nào")
                    }
                case .working:
                    HStack { ProgressView(); Text("Đang phân tích file…") }
                case .failed:
                    Text("Không phân tích được file này.")
                case .done(let spectrogram, let image):
                    SpectrogramPlot(spectrogram: spectrogram, image: image)
                }
            }
            .task(id: [track?.id, wanted]) { await measure(track) }
        } header: {
            Text("Phổ tần")
        } footer: {
            Text("Đo trên toàn bộ file, chưa qua thiết bị phát. File trên mạng phải tải về hết để đo.")
        }
        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
    }

    private func measure(_ track: Track?) async {
        if let track, measured == track.id, case .done = state { return }
        state = .waiting
        guard let track, track.url.isFileURL || wanted == track.id else { return }
        state = .working
        do {
            if let spectrogram = try await model.spectrogram(of: track),
               let image = SpectrogramPlot.image(spectrogram) {
                state = .done(spectrogram, image)
            } else {
                state = .failed
            }
            measured = track.id
        } catch {
            if !Task.isCancelled { state = .failed }
        }
    }
}

private struct SpectrogramPlot: View {
    let spectrogram: Spectrogram
    let image: CGImage

    @Environment(\.verticalSizeClass) private var verticalSize
    private var height: CGFloat { verticalSize == .compact ? 170 : 240 }
    /// Silence to full scale.
    private static let palette: [(at: Double, red: Double, green: Double, blue: Double)] = [
        (0, 0, 0, 0), (0.17, 0, 0, 0.35), (0.35, 0.35, 0, 0.55), (0.55, 0.8, 0, 0.25),
        (0.72, 1, 0.4, 0), (0.88, 1, 0.9, 0), (1, 1, 1, 1),
    ]

    static func image(_ spectrogram: Spectrogram) -> CGImage? {
        let colours: [[UInt8]] = (0...255).map { step in
            let value = Double(step) / 255
            let upper = palette.firstIndex { $0.at >= value } ?? palette.count - 1
            let high = palette[upper], low = palette[max(upper - 1, 0)]
            let t: Double = high.at > low.at ? (value - low.at) / (high.at - low.at) : 0
            func mix(_ from: Double, _ to: Double) -> UInt8 { UInt8((from + (to - from) * t) * 255) }
            return [mix(low.red, high.red), mix(low.green, high.green), mix(low.blue, high.blue), 255]
        }
        let width = spectrogram.columns, height = spectrogram.rows
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for column in 0..<width {
            for row in 0..<height {
                let level = spectrogram.level(column: column, row: row)
                let step = Int((min(level, 0) - Spectrogram.floor) / -Spectrogram.floor * 255)
                // Low frequencies are at the bottom.
                let offset = ((height - 1 - row) * width + column) * 4
                pixels.replaceSubrange(offset..<offset + 4, with: colours[max(0, min(step, 255))])
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack(alignment: .top, spacing: 4) {
                axis(frequencyTicks, width: 40)
                Image(decorative: image, scale: 1).resizable().frame(height: height)
                LinearGradient(stops: Self.palette.map {
                    .init(color: Color(red: $0.red, green: $0.green, blue: $0.blue), location: $0.at)
                }, startPoint: .bottom, endPoint: .top)
                    .frame(width: 8, height: height)
                axis(stride(from: 0, through: -120, by: -20).map { (Double($0 + 120) / 120, "\($0)") }, width: 30)
            }
            // Under the picture only, between the two scales.
            GeometryReader { space in
                ForEach(timeTicks, id: \.at) { tick in
                    Text(tick.label).fixedSize().position(x: space.size.width * tick.at, y: 7)
                }
            }
            .frame(height: 14)
            .padding(.leading, 44)
            .padding(.trailing, 46)
            HStack {
                Text("kHz")
                Spacer()
                Text("dB")
            }
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(Theme.secondary)
        .padding(.top, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Phổ tần")
    }

    /// Labels placed by their share of the height, from the bottom.
    private func axis(_ ticks: [(at: Double, label: String)], width: CGFloat) -> some View {
        ZStack {
            ForEach(ticks, id: \.at) { tick in
                Text(tick.label).fixedSize().position(x: width / 2, y: height * (1 - tick.at))
            }
        }
        .frame(width: width, height: height)
    }

    private var frequencyTicks: [(at: Double, label: String)] {
        let top = spectrogram.topFrequency / 1000
        let step: Double = top <= 25 ? 5 : top <= 50 ? 10 : top <= 100 ? 20 : 50
        return stride(from: 0, through: top, by: step).map { ($0 / top, $0.formatted()) }
    }

    private var timeTicks: [(at: Double, label: String)] {
        let duration = spectrogram.duration
        let step = [1.0, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1800].first { duration / $0 <= 5 } ?? 3600
        return stride(from: 0, through: duration, by: step).map {
            ($0 / duration, Duration.seconds($0).formatted(.time(pattern: .minuteSecond)))
        }
    }
}
