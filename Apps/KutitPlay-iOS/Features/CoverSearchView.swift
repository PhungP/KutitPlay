import KutitCore
import SwiftUI

/// Looks for an album's cover online. Opening it searches with what is known about the music.
struct CoverSearchView: View {
    let model: AppModel
    let tracks: [Track]
    @Environment(\.dismiss) private var dismiss
    private let suggestions: [String]
    @State private var keywords: String
    @State private var found: [CoverSearch.Candidate]?
    @State private var searching: Task<Void, Never>?
    @State private var saving = false
    @State private var problem: String?

    private init(model: AppModel, tracks: [Track], suggestions: [String]) {
        self.model = model
        self.tracks = tracks
        self.suggestions = suggestions
        _keywords = State(initialValue: suggestions.first ?? "")
    }

    init(model: AppModel, album: Album) {
        let first = album.tracks.first
        self.init(model: model, tracks: album.tracks,
                  suggestions: CoverSearch.suggestions(album: album.title, artist: album.artist,
                                                       title: first?.title, path: first?.ref.path))
    }

    /// From one song: the cover goes to its whole album when it has one, else to the song.
    init(model: AppModel, track: Track) {
        let album = model.library.albums.first { $0.title != nil && $0.tracks.contains { $0.ref == track.ref } }
        self.init(model: model, tracks: album?.tracks ?? [track],
                  suggestions: CoverSearch.suggestions(album: album?.title ?? track.metadata.album,
                                                       artist: album?.artist ?? track.metadata.artist,
                                                       title: track.title, path: track.ref.path))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    // Names as they are: the keyboard must not "correct" them.
                    TextField("Từ khoá", text: $keywords)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit { search([keywords]) }
                    Button("Tìm", systemImage: "magnifyingglass") { search([keywords]) }
                        .disabled(keywords.trimmingCharacters(in: .whitespaces).isEmpty)
                    if suggestions.count > 1 {
                        ScrollView(.horizontal) {
                            HStack {
                                ForEach(suggestions, id: \.self) { words in
                                    Button(words) {
                                        keywords = words
                                        search([words])
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                        }
                        .scrollIndicators(.hidden)
                    }
                } footer: {
                    Text("Từ khoá lấy từ thông tin bài hát được gửi đến MusicBrainz, iTunes và Deezer. Ảnh bìa thuộc bản quyền của chủ sở hữu.")
                }
                if searching != nil || saving { ProgressView().frame(maxWidth: .infinity) }
                if let problem { Text(problem).foregroundStyle(.orange) }
                if let found {
                    Section("Chọn ảnh bìa") {
                        if found.isEmpty && searching == nil { Text("Không tìm thấy. Thử sửa lại từ khoá.") }
                        ForEach(found) { candidate in
                            Button { Task { await use(candidate) } } label: { CoverRow(candidate: candidate) }
                                .disabled(saving)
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
        // The first suggestions are tried in turn until one finds something.
        .task { if found == nil { search(Array(suggestions.prefix(3))) } }
        .onDisappear { searching?.cancel() }
    }

    /// Asks every source at once and lists each answer as it comes.
    private func search(_ attempts: [String]) {
        searching?.cancel()
        found = attempts.isEmpty ? nil : []
        problem = nil
        searching = attempts.isEmpty ? nil : Task {
            var failed = 0
            for words in attempts {
                failed = 0
                await withTaskGroup(of: [CoverSearch.Candidate]?.self) { group in
                    for source in CoverSearch.Source.allCases {
                        group.addTask { await Self.ask(words, source) }
                    }
                    for await answer in group {
                        guard !Task.isCancelled else { return }
                        if let answer { found?.append(contentsOf: answer) } else { failed += 1 }
                    }
                }
                guard !Task.isCancelled else { return }
                if found?.isEmpty == false { break }
            }
            if found?.isEmpty == true, failed == CoverSearch.Source.allCases.count {
                problem = String(localized: "Không tìm được. Kiểm tra mạng rồi thử lại.")
                found = nil
            }
            searching = nil
        }
    }

    /// Nil when the source could not answer.
    private nonisolated static func ask(_ words: String, _ source: CoverSearch.Source) async -> [CoverSearch.Candidate]? {
        guard let request = CoverSearch.search(words, in: source,
                                               country: Locale.current.region?.identifier ?? "VN") else { return nil }
        do {
            var (data, response) = try await URLSession.shared.data(for: request)
            // MusicBrainz allows about one request a second, and is often busy several times in a row.
            for attempt in 1...6 where ((response as? HTTPURLResponse)?.statusCode ?? 0) >= 500 {
                try await Task.sleep(for: .seconds(min(attempt + 1, 4)))
                (data, response) = try await URLSession.shared.data(for: request)
            }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return try CoverSearch.candidates(from: data, of: source)
        } catch {
            return nil
        }
    }

    private func use(_ candidate: CoverSearch.Candidate) async {
        saving = true
        problem = nil
        defer { saving = false }
        do {
            let (data, response) = try await URLSession.shared.data(for: CoverSearch.request(candidate.picture))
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

/// One picture on offer, with its size read from the start of the file.
private struct CoverRow: View {
    let candidate: CoverSearch.Candidate
    @State private var size: String?

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: candidate.thumbnail) { phase in
                switch phase {
                case .success(let image): image.resizable().scaledToFill()
                case .failure: Text("Không có ảnh").font(.caption2).foregroundStyle(Theme.secondary)
                default: ProgressView()
                }
            }
            .frame(width: 72, height: 72)
            .background(Theme.surfaceRaised)
            .clipShape(.rect(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(candidate.title).foregroundStyle(Theme.text)
                Text([candidate.artist, candidate.year].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Theme.secondary)
                Text(verbatim: [size ?? "…", candidate.source.rawValue].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .task { if size == nil { size = await measure() } }
    }

    /// "1200 × 1200 · 245 KB" of the picture that would be kept.
    private func measure() async -> String? {
        var request = CoverSearch.request(candidate.picture)
        request.setValue("bytes=0-131071", forHTTPHeaderField: "Range")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let response = response as? HTTPURLResponse, [200, 206].contains(response.statusCode),
              let pixels = CoverSearch.pictureSize(data) else {
            return Task.isCancelled ? nil : ""   // nothing to tell
        }
        var text = "\(pixels.width) × \(pixels.height)"
        // "bytes 0-131071/250000" names the whole length; a full answer is the whole file.
        let total = response.statusCode == 200
            ? data.count
            : response.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap { Int($0) }
        if let total { text += " · " + total.formatted(.byteCount(style: .file)) }
        return text
    }
}
