import KutitCore
import SwiftUI

extension Album {
    var displayTitle: String { title ?? String(localized: "Không rõ album") }
    var displayArtist: String { artist ?? (isCompilation ? String(localized: "Nhiều nghệ sĩ") : String(localized: "Không rõ nghệ sĩ")) }
}

struct AlbumGrid: View {
    let model: AppModel
    @Environment(\.verticalSizeClass) private var verticalSize
    @State private var findingCover: Album?

    var body: some View {
        ScrollView {
            // Smaller covers on a phone's side, so that a whole row and its names fit.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: verticalSize == .compact ? 112 : 150),
                                         spacing: 16, alignment: .top)], spacing: 20) {
                ForEach(model.library.albums) { album in
                    NavigationLink(value: Destination.album(album.id)) { cell(album) }
                        .buttonStyle(.plain)
                        // Without an album name there is nothing to look for.
                        .contextMenu {
                            if album.title != nil {
                                Button(album.artwork == nil ? "Tìm ảnh bìa" : "Đổi ảnh bìa", systemImage: "photo") {
                                    findingCover = album
                                }
                            }
                        }
                }
            }
            .padding()
        }
        .background(Theme.background)
        .sheet(item: $findingCover) { CoverSearchView(model: model, album: $0) }
    }

    private func cell(_ album: Album) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { space in
                ArtworkView(url: album.artwork.map(model.artwork.url), side: space.size.width)
            }
            .aspectRatio(1, contentMode: .fit)
            Text(album.displayTitle).font(.subheadline).foregroundStyle(Theme.text)
            Text(album.displayArtist).font(.caption).foregroundStyle(Theme.secondary)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .onAppear { if let first = album.tracks.first { model.wantTags(for: first) } }
    }
}

enum Destination: Hashable {
    case album(String), artist(String), genre(String)
    case playlists, favorites, playlist(String)
    case search
    case folder(rootID: String, path: String)
}

struct GroupList: View {
    let groups: [TrackGroup]
    let unknown: String
    let destination: (String) -> Destination

    var body: some View {
        List(groups) { group in
            NavigationLink(value: destination(group.id)) {
                HStack {
                    Text(group.name ?? unknown).foregroundStyle(Theme.text)
                    Spacer()
                    Text("\(group.tracks.count)").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary)
                }
            }
            .listRowBackground(Theme.surface)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
    }
}

/// Looks the item up by id, so a rescan refreshes an open screen.
struct DestinationView: View {
    let model: AppModel
    let destination: Destination
    /// What an open album held; reading tags can rename it, and with that its id.
    @State private var albumTracks: Set<UUID> = []
    @State private var findingCover: Album?

    var body: some View {
        switch destination {
        case .album(let id):
            let album = model.library.albums.first { $0.id == id }
                ?? model.library.albums.first { $0.tracks.contains { albumTracks.contains($0.id) } }
            VStack(spacing: 0) {
                if let album {
                    Text([album.displayArtist, album.year.map(String.init)].compactMap { $0 }
                        .joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(Theme.secondary).padding(.vertical, 6)
                }
                TrackList(model: model, tracks: album?.tracks ?? [], numbered: album?.title != nil)
            }
            .background(Theme.background)
            .onAppear { albumTracks = Set(album?.tracks.map(\.id) ?? []) }
            .navigationTitle(album?.displayTitle ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Without an album name there is nothing to look for.
                if let album, album.title != nil, album.artwork == nil {
                    Button("Tìm ảnh bìa", systemImage: "photo") { findingCover = album }
                }
            }
            .sheet(item: $findingCover) { CoverSearchView(model: model, album: $0) }
        case .artist(let id):
            group(model.library.artists, id, unknown: String(localized: "Không rõ nghệ sĩ"))
        case .genre(let id):
            group(model.library.genres, id, unknown: String(localized: "Không rõ thể loại"))
        case .search:
            SearchPage(model: model)
        case .playlists:
            PlaylistsView(model: model)
        case .favorites:
            TrackList(model: model, tracks: model.favorites)
                .overlay {
                    if model.favorites.isEmpty {
                        ContentUnavailableView("Chưa có bài yêu thích", systemImage: "heart")
                    }
                }
                .navigationTitle("Yêu thích")
        case .playlist(let id):
            PlaylistView(model: model, id: id)
        case .folder(let rootID, let path):
            FolderBrowser(model: model, rootID: rootID, path: path)
        }
    }

    private func group(_ groups: [TrackGroup], _ id: String, unknown: String) -> some View {
        let found = groups.first { $0.id == id }
        return TrackList(model: model, tracks: found?.tracks ?? [])
            .navigationTitle(found.map { $0.name ?? unknown } ?? "")
    }
}

/// The library as its files are arranged: first the folders that were added, then what is in them.
struct FolderList: View {
    let model: AppModel

    var body: some View {
        List {
            ForEach(model.folders.filter { !model.hiddenSources.contains($0.id) && !model.offline.contains($0.id) }) { folder in
                NavigationLink(value: Destination.folder(rootID: folder.id, path: "")) {
                    HStack {
                        Image(systemName: "folder").foregroundStyle(Theme.accent)
                        SourceLabel(model: model, folder: folder)
                    }
                }
                .swipeActions(edge: .leading) {
                    Button("Quét", systemImage: "arrow.clockwise") { model.scan(folder.id) }.tint(Theme.accent)
                }
                .contextMenu { Button("Quét", systemImage: "arrow.clockwise") { model.scan(folder.id) } }
                .listRowBackground(Theme.surface)
            }
            // All of them here: they belong to the folders above.
            HiddenRows(model: model, folders: model.hiddenFolders)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
    }
}

/// A source's name with what it holds and what is happening to it.
struct SourceLabel: View {
    let model: AppModel
    let folder: AppModel.Folder

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(folder.name).foregroundStyle(Theme.text)
            if let status = model.scans[folder.id] {
                Text(status).font(.caption).foregroundStyle(Theme.accent)
            } else if !folder.isAvailable {
                Text("Không truy cập được. Gỡ rồi thêm lại.").font(.caption).foregroundStyle(.orange)
            } else if model.offline.contains(folder.id) {
                Text("Không kết nối được. Nhạc tạm ẩn.").font(.caption).foregroundStyle(.orange)
            } else if model.failedScans.contains(folder.id) {
                Text("Lần quét gần nhất không thành công.").font(.caption).foregroundStyle(.orange)
            } else {
                Text([folder.place, String(localized: "\(model.trackCounts[folder.id] ?? 0) bài")]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Theme.secondary)
            }
        }
    }
}

private struct FolderBrowser: View {
    let model: AppModel
    let rootID: String
    let path: String

    var body: some View {
        let inside = model.library.folder(rootID: rootID, path: path)
        TrackList(model: model, tracks: inside.tracks, subfolders: inside.folders.map { name in
            (name, .folder(rootID: rootID, path: path.isEmpty ? name : "\(path)/\(name)"))
        }, hideFolder: { name in
            model.hide(name, at: path.isEmpty ? name : "\(path)/\(name)", rootID: rootID)
        }, hidden: model.hidden(in: path, rootID: rootID))
        .overlay {
            if inside.tracks.isEmpty && inside.folders.isEmpty && model.hidden(in: path, rootID: rootID).isEmpty {
                ContentUnavailableView("Chưa có bài nào", systemImage: "music.note",
                                       description: Text(model.scans[rootID] ?? String(localized: "Đọc được WAV, AIFF, ALAC, FLAC, MP3, AAC. Bấm nút quét để tìm lại.")))
            }
        }
        .toolbar {
            if model.scans[rootID] == nil {
                Button("Quét", systemImage: "arrow.clockwise") { model.scan(rootID) }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(path.isEmpty ? model.folders.first { $0.id == rootID }?.name ?? ""
                                      : (path as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Search for a phone on its side: the field sits above the results instead of floating over them.
private struct SearchPage: View {
    let model: AppModel
    @State private var query = ""
    @FocusState private var typing: Bool

    var body: some View {
        let found = model.library.search(query)
        VStack(spacing: 0) {
            TextField("Tìm bài, nghệ sĩ, album", text: $query)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .focused($typing)
                .padding(.horizontal)
                .padding(.vertical, 6)
            TrackList(model: model, tracks: found)
                .overlay { if found.isEmpty && !query.isEmpty { ContentUnavailableView.search(text: query) } }
        }
        .background(Theme.background)
        .navigationTitle("Tìm kiếm")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { typing = true }
    }
}
