import KutitCore
import SwiftUI

struct TrackList: View {
    let model: AppModel
    let tracks: [Track]
    /// Inside an album the number replaces the cover.
    var numbered = false
    /// Listed above the tracks when browsing by folder.
    var subfolders: [(name: String, destination: Destination)] = []
    var hideFolder: ((String) -> Void)?
    var hidden: [HiddenFolder] = []
    @State private var namingFor: Track?
    @State private var newName = ""
    @State private var findingCover: Track?

    var body: some View {
        List {
            ForEach(subfolders, id: \.name) { folder in
                NavigationLink(value: folder.destination) {
                    Label(folder.name, systemImage: "folder").foregroundStyle(Theme.text)
                }
                .swipeActions {
                    if let hideFolder { Button("Ẩn", systemImage: "eye.slash") { hideFolder(folder.name) } }
                }
                .contextMenu {
                    if let hideFolder { Button("Ẩn khỏi thư viện", systemImage: "eye.slash") { hideFolder(folder.name) } }
                }
                .listRowBackground(Theme.surface)
            }
            HiddenRows(model: model, folders: hidden)
            ForEach(tracks) { track in
            Button { model.play(track, in: tracks) } label: {
                TrackRow(model: model, track: track, numbered: numbered)
            }
            .listRowBackground(Theme.surface)
            .swipeActions(edge: .leading) { favoriteButton(track).tint(Theme.accent) }
            .contextMenu {
                favoriteButton(track)
                // A cover is kept for library files; a streamed track is not one.
                if track.ref.rootID != CloudStreams.rootID {
                    Button(track.artwork == nil ? "Tìm ảnh bìa" : "Đổi ảnh bìa", systemImage: "photo") { findingCover = track }
                }
                Menu("Thêm vào playlist", systemImage: "text.badge.plus") {
                    Button("Playlist mới…", systemImage: "plus") {
                        newName = ""
                        namingFor = track
                    }
                    ForEach(model.playlists) { playlist in
                        Button(playlist.name) { model.add(track, to: playlist.id) }
                    }
                }
            }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .sheet(item: $findingCover) { CoverSearchView(model: model, track: $0) }
        .alert("Playlist mới", isPresented: Binding(get: { namingFor != nil },
                                                   set: { if !$0 { namingFor = nil } })) {
            TextField("Tên", text: $newName)
            Button("Tạo") { if let namingFor { model.createPlaylist(newName, with: [namingFor]) } }
            Button("Huỷ", role: .cancel) {}
        }
    }

    private func favoriteButton(_ track: Track) -> some View {
        let liked = model.favoriteRefs.contains(track.ref)
        return Button(liked ? String(localized: "Bỏ yêu thích") : String(localized: "action.favorite", defaultValue: "Yêu thích"), systemImage: liked ? "heart.slash" : "heart") {
            model.toggleFavorite(track)
        }
    }
}

struct TrackRow: View {
    let model: AppModel
    let track: Track
    var numbered = false

    var body: some View {
        let track = model.latest(self.track)
        return HStack(spacing: 12) {
            if numbered {
                Text(track.metadata.trackNumber.map(String.init) ?? "–")
                    .font(.callout.monospacedDigit()).foregroundStyle(Theme.secondary)
                    .frame(width: 28, alignment: .trailing)
            } else {
                ArtworkView(url: track.artwork.map(model.artwork.url), side: 44)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .foregroundStyle(track.url == model.playback.track?.url ? Theme.accent : Theme.text)
                Text(subtitle(track)).font(.caption).foregroundStyle(Theme.secondary)
            }
            .lineLimit(1)
            if model.favoriteRefs.contains(track.ref) {
                Spacer(minLength: 0)
                Image(systemName: "heart.fill").font(.caption).foregroundStyle(Theme.accent)
                    .accessibilityLabel("Yêu thích")
            }
        }
        .opacity(track.isReadable ? 1 : 0.4)
        .onAppear { model.wantTags(for: self.track) }
    }

    private func subtitle(_ track: Track) -> String {
        guard track.isReadable else { return String(localized: "Không đọc được file") }
        let parts = numbered ? [track.metadata.artist] : [track.metadata.artist, track.metadata.album]
        let text = parts.compactMap { $0 }.joined(separator: " · ")
        return text.isEmpty ? track.url.pathExtension.uppercased() : text
    }
}
