import KutitCore
import SwiftUI

extension Album {
    var displayTitle: String { title ?? String(localized: "Không rõ album") }
    var displayArtist: String { artist ?? (isCompilation ? String(localized: "Nhiều nghệ sĩ") : String(localized: "Không rõ nghệ sĩ")) }
}

struct AlbumGrid: View {
    let model: AppModel

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16, alignment: .top)], spacing: 20) {
                ForEach(model.library.albums) { album in
                    NavigationLink(value: Destination.album(album.id)) { cell(album) }
                        .buttonStyle(.plain)
                }
            }
            .padding()
        }
        .background(Theme.background)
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
        case .artist(let id):
            group(model.library.artists, id, unknown: String(localized: "Không rõ nghệ sĩ"))
        case .genre(let id):
            group(model.library.genres, id, unknown: String(localized: "Không rõ thể loại"))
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
        let used = Set(model.library.tracks.map(\.ref.rootID))
        List {
            ForEach(model.folders.filter { used.contains($0.id) }) { folder in
                NavigationLink(value: Destination.folder(rootID: folder.id, path: "")) {
                    Label(folder.name, systemImage: "folder").foregroundStyle(Theme.text)
                }
                .listRowBackground(Theme.surface)
            }
            // All of them here: a root with everything in it hidden is not listed above.
            HiddenRows(model: model, folders: model.hiddenFolders)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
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
        .navigationTitle(path.isEmpty ? model.folders.first { $0.id == rootID }?.name ?? ""
                                      : (path as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
    }
}
