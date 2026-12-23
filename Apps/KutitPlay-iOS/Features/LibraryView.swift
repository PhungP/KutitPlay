import KutitCore
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    private enum Picking { case files, folder }
    private enum Section: String, CaseIterable {
        case albums = "Album", artists = "Nghệ sĩ", tracks = "Bài hát", genres = "Thể loại", folders = "Thư mục"
    }

    @Bindable var model: AppModel
    @State private var picking = Picking.files
    @State private var importing = false
    @State private var showingFolders = false
    @State private var section = Section.albums
    @State private var query = ""
    @State private var askingLink = false
    @State private var link = ""
    @State private var showingCloud = false
    @State private var showingNetwork = false

    var body: some View {
        VStack(spacing: 0) {
            browser
            // Outside the navigation stack, so the player stays on every screen.
            if let status = model.scanStatus {
                Text(status).font(.caption).foregroundStyle(Theme.secondary).padding(8)
                    .frame(maxWidth: .infinity).background(Theme.surface)
            }
            if let status = model.cloudStatus {
                Text(status).font(.caption).foregroundStyle(Theme.secondary).padding(8)
                    .frame(maxWidth: .infinity).background(Theme.surface)
            }
            if model.playback.track != nil { PlayerBar(model: model) }
        }
        .background(Theme.background)
    }

    private var browser: some View {
        NavigationStack {
            content
            .overlay {
                if model.library.tracks.isEmpty && model.scanStatus == nil { empty }
            }
            .searchable(text: $query, prompt: "Tìm bài, nghệ sĩ, album")
            .navigationDestination(for: Destination.self) { DestinationView(model: model, destination: $0) }
            .navigationTitle("KutitPlay")
            .toolbar { toolbar }
            .alert("Phát từ link", isPresented: $askingLink) {
                TextField("https://…", text: $link)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Mở") { model.openLink(link) }
                Button("Huỷ", role: .cancel) {}
            } message: {
                Text("Link Google Drive công khai (bài hoặc thư mục), hoặc link trỏ thẳng tới file nhạc. Nhạc được phát trực tuyến, không lưu vào máy. Thư mục cần API key hoặc đăng nhập.")
            }
            .refreshable { await model.rescan(includingCloud: true) }
            // One importer: SwiftUI does not reliably present two on the same view.
            .fileImporter(isPresented: $importing,
                          allowedContentTypes: picking == .folder ? [.folder] : [.audio],
                          allowsMultipleSelection: picking == .files) { result in
                guard case .success(let urls) = result else { return }
                if picking == .files { model.importFiles(urls) }
                else if let folder = urls.first { model.addFolder(folder) }
            }
            .sheet(isPresented: $showingFolders) { FoldersView(model: model) }
            .sheet(isPresented: $showingCloud) { CloudView(model: model) }
            .sheet(isPresented: $showingNetwork) { NetworkView(model: model) }
            .sheet(item: $model.linkedFolder) { LinkedFolderView(model: model, folder: $0) }
            // While the cloud sheet is up it shows the message itself.
            .alert("Thông báo", isPresented: Binding(get: { model.message != nil && !showingCloud && !showingNetwork },
                                                    set: { if !$0 { model.message = nil } })) {
            } message: {
                Text(model.message ?? "")
            }
        }
    }

    private var logo: some View {
        Image("Logo").resizable().frame(width: 36, height: 36).accessibilityHidden(true)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        // The bare mark: iOS 26 would otherwise put a round glass plate behind it.
        if #available(iOS 26, *) {
            ToolbarItem(placement: .topBarLeading) { logo }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarLeading) { logo }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            NavigationLink(value: Destination.playlists) {
                Label("Playlist", systemImage: "music.note.list")
            }
            Menu("Thêm", systemImage: "plus") {
                Button("Thêm thư mục", systemImage: "folder.badge.plus") { pick(.folder) }
                Button("Nhập file", systemImage: "square.and.arrow.down") { pick(.files) }
                Button("Phát từ link", systemImage: "link") { link = ""; askingLink = true }
                Button("Google Drive, OneDrive", systemImage: "cloud") { showingCloud = true }
                Button("Máy chủ NAS, UPnP", systemImage: "server.rack") { showingNetwork = true }
                Button("Quản lý thư mục", systemImage: "folder") { showingFolders = true }
                Button("Quét lại", systemImage: "arrow.clockwise") { Task { await model.rescan(includingCloud: true) } }
                Button("Tạo file thử", systemImage: "waveform") { model.makeTestTones() }
            }
        }
    }

    @ViewBuilder private var content: some View {
        if !query.isEmpty {
            let found = model.library.search(query)
            TrackList(model: model, tracks: found)
                .overlay { if found.isEmpty { ContentUnavailableView.search(text: query) } }
        } else {
            VStack(spacing: 0) {
                Picker("Xem theo", selection: $section) {
                    ForEach(Section.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.bottom, 8)
                switch section {
                case .albums: AlbumGrid(model: model)
                case .artists:
                    GroupList(groups: model.library.artists, unknown: String(localized: "Không rõ nghệ sĩ")) { .artist($0) }
                case .tracks: TrackList(model: model, tracks: model.library.tracks)
                case .genres:
                    GroupList(groups: model.library.genres, unknown: String(localized: "Không rõ thể loại")) { .genre($0) }
                case .folders: FolderList(model: model)
                }
            }
            .background(Theme.background)
        }
    }

    @ViewBuilder private var empty: some View {
        if !model.offline.isEmpty {
            ContentUnavailableView("Không kết nối được", systemImage: "wifi.slash",
                                   description: Text("Nhạc trên NAS và ổ mạng tạm ẩn, sẽ hiện lại khi kết nối được."))
        } else {
        ContentUnavailableView {
            Label("Chưa có nhạc", systemImage: "music.note")
        } description: {
            Text("Thêm thư mục nhạc, hoặc nhập file WAV, AIFF, ALAC, FLAC, MP3, AAC.")
        } actions: {
            Button("Thêm thư mục") { pick(.folder) }
            Button("Nhập file") { pick(.files) }
            Button("Tạo file thử (nhỏ tiếng)") { model.makeTestTones() }
        }
        }
    }

    private func pick(_ kind: Picking) {
        picking = kind
        importing = true
    }
}
