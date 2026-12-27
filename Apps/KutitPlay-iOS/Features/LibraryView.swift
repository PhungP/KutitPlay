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
    @State private var showingFiles = false
    @State private var managingFolders = false
    @State private var showingCloud = false
    @State private var showingNetwork = false
    @State private var showingAbout = false
    @Environment(\.verticalSizeClass) private var verticalSize

    private var sideways: Bool { verticalSize == .compact }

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
            if model.shownTrack != nil { PlayerBar(model: model) }
        }
        .background(Theme.background)
    }

    private var browser: some View {
        NavigationStack {
            content
            .overlay {
                // The folder list shows the sources themselves, also while they hold nothing.
                if model.library.tracks.isEmpty && model.scanStatus == nil && section != .folders { empty }
            }
            // On its side the system's floating field covers too much of the list: a button opens a search page.
            .modifier(SearchField(query: $query, shown: !sideways))
            .navigationDestination(for: Destination.self) { DestinationView(model: model, destination: $0) }
            .navigationTitle("KutitPlay")
            .navigationBarTitleDisplayMode(sideways ? .inline : .automatic)
            .onChange(of: sideways) { _, on in if on { query = "" } }
            .toolbar { toolbar }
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
            .sheet(isPresented: $showingFiles) { ImportedFilesView(model: model) }
            .sheet(isPresented: $managingFolders) { ManageFoldersView(model: model) }
            .sheet(isPresented: $showingAbout) { AboutView() }
            // While the cloud sheet is up it shows the message itself.
            .alert("Thông báo", isPresented: Binding(get: { model.message != nil && !showingCloud && !showingNetwork
                                                        && !showingFiles && !managingFolders },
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
        // On its side the picker takes the title's place, saving a row.
        if sideways && query.isEmpty {
            ToolbarItem(placement: .principal) { sectionPicker.frame(maxWidth: 460) }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if sideways {
                NavigationLink(value: Destination.search) { Label("Tìm kiếm", systemImage: "magnifyingglass") }
            }
            NavigationLink(value: Destination.playlists) {
                Label("Playlist", systemImage: "music.note.list")
            }
            Menu("Thêm", systemImage: "plus") {
                Button("File", systemImage: "doc") { showingFiles = true }
                Button("Thư mục", systemImage: "folder") { managingFolders = true }
                Button("Clouds", systemImage: "cloud") { showingCloud = true }
                Button("Máy chủ NAS, UPnP", systemImage: "server.rack") { showingNetwork = true }
                Button("Nguồn nhạc", systemImage: "eye") { showingFolders = true }
                Button("Giới thiệu", systemImage: "info.circle") { showingAbout = true }
            }
        }
    }

    private var sectionPicker: some View {
        Picker("Xem theo", selection: $section) {
            ForEach(Section.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)) }
        }
        .pickerStyle(.segmented)
    }

    @ViewBuilder private var content: some View {
        if !query.isEmpty {
            let found = model.library.search(query)
            TrackList(model: model, tracks: found)
                .overlay { if found.isEmpty { ContentUnavailableView.search(text: query) } }
        } else {
            VStack(spacing: 0) {
                if !sideways { sectionPicker.padding(.horizontal).padding(.bottom, 8) }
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
        if !model.hiddenSources.isEmpty || !model.hiddenFolders.isEmpty {
            ContentUnavailableView {
                Label("Không có nhạc để hiện", systemImage: "eye.slash")
            } description: {
                Text("Một số nguồn hoặc thư mục đang ẩn.")
            } actions: {
                Button("Nguồn nhạc") { showingFolders = true }
            }
        } else if !model.offline.isEmpty {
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
        }
        }
    }

    private func pick(_ kind: Picking) {
        picking = kind
        importing = true
    }
}

private struct SearchField: ViewModifier {
    @Binding var query: String
    let shown: Bool

    func body(content: Content) -> some View {
        if shown { content.searchable(text: $query, prompt: "Tìm bài, nghệ sĩ, album") } else { content }
    }
}
