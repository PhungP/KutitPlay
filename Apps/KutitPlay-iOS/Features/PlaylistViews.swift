import KutitCore
import SwiftUI

struct PlaylistsView: View {
    let model: AppModel
    @State private var creating = false
    @State private var renaming: Playlist?
    @State private var deleting: Playlist?
    @State private var name = ""

    var body: some View {
        List {
            NavigationLink(value: Destination.favorites) {
                row(String(localized: "Yêu thích"), "heart.fill", model.favorites.count)
            }
            .listRowBackground(Theme.surface)
            ForEach(model.playlists) { playlist in
                NavigationLink(value: Destination.playlist(playlist.id)) {
                    row(playlist.name, "music.note.list", playlist.entries.count)
                }
                .listRowBackground(Theme.surface)
                .swipeActions {
                    Button("Xoá", systemImage: "trash") { deleting = playlist }.tint(.red)
                    Button("Đổi tên", systemImage: "pencil") {
                        name = playlist.name
                        renaming = playlist
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Playlist")
        .toolbar {
            Button("Playlist mới", systemImage: "plus") {
                name = ""
                creating = true
            }
        }
        .alert("Playlist mới", isPresented: $creating) {
            TextField("Tên", text: $name)
            Button("Tạo") { model.createPlaylist(name) }
            Button("Huỷ", role: .cancel) {}
        }
        .alert("Đổi tên", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Tên", text: $name)
            Button("Lưu") { if let renaming { model.rename(playlist: renaming.id, to: name) } }
            Button("Huỷ", role: .cancel) {}
        }
        .alert(String(localized: "Xoá playlist “\(deleting?.name ?? "")”?"),
               isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Xoá", role: .destructive) { if let deleting { model.delete(playlist: deleting.id) } }
            Button("Huỷ", role: .cancel) {}
        } message: {
            Text("File nhạc không bị xoá.")
        }
    }

    private func row(_ title: String, _ image: String, _ count: Int) -> some View {
        HStack {
            Label(title, systemImage: image).foregroundStyle(Theme.text)
            Spacer()
            Text("\(count)").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary)
        }
    }
}

struct PlaylistView: View {
    let model: AppModel
    let id: String

    private var playlist: Playlist? { model.playlists.first { $0.id == id } }

    var body: some View {
        let entries = playlist?.entries ?? []
        let resolved = entries.map { model.resolver.track($0.track) }
        // Missing files stay in the playlist but are left out of the queue.
        let playable = resolved.compactMap { $0 }
        List {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                if let track = resolved[index] {
                    Button {
                        model.play(at: resolved[..<index].compactMap { $0 }.count, in: playable)
                    } label: {
                        TrackRow(model: model, track: track)
                    }
                    .listRowBackground(Theme.surface)
                } else {
                    VStack(alignment: .leading) {
                        Text("Không tìm thấy file").foregroundStyle(Theme.secondary)
                        Text("\(entry.track.folderName)/\(entry.track.ref.path)")
                            .font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                    .listRowBackground(Theme.surface)
                }
            }
            .onDelete { offsets in
                var changed = entries
                changed.remove(atOffsets: offsets)
                model.setEntries(changed, of: id)
            }
            .onMove { source, destination in
                var changed = entries
                changed.move(fromOffsets: source, toOffset: destination)
                model.setEntries(changed, of: id)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .overlay {
            if entries.isEmpty {
                ContentUnavailableView("Playlist trống", systemImage: "music.note.list",
                                       description: Text("Nhấn giữ một bài hát rồi chọn “Thêm vào playlist”."))
            }
        }
        .navigationTitle(playlist?.name ?? "")
        .toolbar { EditButton() }
    }
}
