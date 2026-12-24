import KutitCore
import SwiftUI

/// Looks for an album's cover online. Nothing leaves the device until "Tìm" is pressed.
struct CoverSearchView: View {
    let model: AppModel
    let tracks: [Track]
    @Environment(\.dismiss) private var dismiss
    @State private var album: String
    @State private var artist: String
    @State private var found: [CoverSearch.Candidate]?
    @State private var busy = false
    @State private var problem: String?

    init(model: AppModel, album: Album) {
        self.model = model
        tracks = album.tracks
        _album = State(initialValue: album.title ?? "")
        _artist = State(initialValue: album.artist ?? "")
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    // Names as they are: the keyboard must not "correct" them.
                    TextField("Album", text: $album).autocorrectionDisabled()
                    TextField("Nghệ sĩ", text: $artist).autocorrectionDisabled()
                    Button("Tìm", systemImage: "magnifyingglass") { Task { await search() } }
                        .disabled(busy || album.trimmingCharacters(in: .whitespaces).isEmpty)
                } footer: {
                    Text("Khi bấm Tìm, tên album và nghệ sĩ được gửi đến MusicBrainz. Ảnh lấy từ Cover Art Archive, bản quyền thuộc chủ sở hữu.")
                }
                if busy { ProgressView() }
                if let problem { Text(problem).foregroundStyle(.orange) }
                if let found {
                    Section("Chọn ảnh bìa") {
                        if found.isEmpty { Text("Không tìm thấy. Thử sửa lại tên.") }
                        ForEach(found) { candidate in
                            Button { Task { await use(candidate) } } label: { row(candidate) }
                                .disabled(busy)
                        }
                    }
                }
                Section {
                    Button("Bỏ ảnh đã tải, dùng lại ảnh trong file", role: .destructive) {
                        model.setCover(nil, for: tracks)
                        dismiss()
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Tìm ảnh bìa")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Xong") { dismiss() } }
        }
    }

    private func row(_ candidate: CoverSearch.Candidate) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: candidate.cover(250)) { phase in
                switch phase {
                case .success(let image): image.resizable().scaledToFill()
                case .failure: Text("Không có ảnh").font(.caption2).foregroundStyle(Theme.secondary)
                default: ProgressView()
                }
            }
            .frame(width: 72, height: 72)
            .background(Theme.surfaceRaised)
            .clipShape(.rect(cornerRadius: 6))
            VStack(alignment: .leading) {
                Text(candidate.title).foregroundStyle(Theme.text)
                Text([candidate.artist, candidate.year].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Theme.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func search() async {
        guard let request = CoverSearch.search(album: album, artist: artist) else { return }
        busy = true
        problem = nil
        found = nil
        defer { busy = false }
        do {
            var (data, response) = try await URLSession.shared.data(for: request)
            // It allows about one request a second, and answers 503 or 504 when busy.
            for _ in 0..<2 where ((response as? HTTPURLResponse)?.statusCode ?? 0) >= 500 {
                try await Task.sleep(for: .seconds(2))
                (data, response) = try await URLSession.shared.data(for: request)
            }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                problem = String(localized: "Máy chủ đang bận. Thử lại sau ít giây.")
                return
            }
            found = try CoverSearch.candidates(from: data)
        } catch {
            problem = String(localized: "Không tìm được: \(error.localizedDescription)")
        }
    }

    private func use(_ candidate: CoverSearch.Candidate) async {
        busy = true
        problem = nil
        defer { busy = false }
        do {
            let (data, response) = try await URLSession.shared.data(for: CoverSearch.request(candidate.cover(1200)))
            guard (response as? HTTPURLResponse)?.statusCode == 200, let name = model.artwork.save(data) else {
                problem = String(localized: "Bản phát hành này không có ảnh bìa tải được.")
                return
            }
            model.setCover(name, for: tracks)
            dismiss()
        } catch {
            problem = String(localized: "Không tải được ảnh: \(error.localizedDescription)")
        }
    }
}
