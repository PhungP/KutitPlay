import KutitCore
import SwiftUI

/// NAS and UPnP/DLNA media servers on the local network.
struct NetworkView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var servers: [MediaServer] = []
    @State private var scanning = false
    @State private var address = ""
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            List {
                Section("Máy chủ tìm thấy") {
                    ForEach(servers) { server in
                        NavigationLink {
                            MediaFolderView(model: model, server: server, folder: "0", title: server.name)
                        } label: {
                            Label(server.name, systemImage: "server.rack")
                        }
                    }
                    if scanning {
                        HStack { ProgressView(); Text("Đang quét mạng…") }
                    } else {
                        if servers.isEmpty { Text("Chưa thấy máy chủ nào").foregroundStyle(Theme.secondary) }
                        Button("Quét lại", systemImage: "arrow.clockwise") { Task { await scan() } }
                    }
                }
                Section {
                    TextField("192.168.1.10", text: $address)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Kết nối") { Task { await connect() } }.disabled(address.isEmpty || scanning)
                    if let failure { Text(failure).font(.caption).foregroundStyle(.orange) }
                } header: {
                    Text("Nhập địa chỉ")
                } footer: {
                    Text("Máy chủ cần bật DLNA (UPnP) và cùng mạng Wi-Fi. Lần đầu, cho phép KutitPlay truy cập mạng cục bộ rồi bấm Quét lại. Nếu quét không thấy, nhập địa chỉ IP hoặc đường dẫn mô tả thiết bị. Thư mục chia sẻ SMB thì thêm qua + → Thêm thư mục.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Máy chủ trong mạng")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Xong") { dismiss() } }
        }
        .safeAreaInset(edge: .bottom) {
            if model.playback.track != nil { PlayerBar(model: model) }
        }
        .task { await scan() }
        .alert("Thông báo", isPresented: Binding(get: { model.message != nil },
                                                set: { if !$0 { model.message = nil } })) {
        } message: {
            Text(model.message ?? "")
        }
    }

    private func scan() async {
        guard !scanning else { return }
        scanning = true
        defer { scanning = false }
        let found = await Task.detached { SSDP.locations(hosts: SSDP.localHosts()) }.value
        for location in found { await add(location) }
    }

    /// An IP address is asked directly; a full address is taken as the device description.
    private func connect() async {
        failure = nil
        scanning = true
        defer { scanning = false }
        let text = address.trimmingCharacters(in: .whitespaces)
        var locations: [URL] = []
        if !text.contains("/") && !text.contains(":") {
            // The whole network is asked too: another device may answer for this one.
            locations = await Task.detached {
                SSDP.locations(hosts: [text] + SSDP.localHosts().filter { $0 != text })
                    .filter { $0.host() == text }
            }.value
        } else if let url = URL(string: text.contains("://") ? text : "http://\(text)") {
            locations = [url]
        }
        var added = false
        for location in locations where await add(location) { added = true }
        if !added { failure = String(localized: "Không thấy máy chủ nhạc ở địa chỉ này.") }
    }

    @discardableResult private func add(_ location: URL) async -> Bool {
        guard let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: location, timeoutInterval: 8)),
              let server = UPnP.server(description: data, at: location) else { return false }
        if !servers.contains(server) { servers.append(server) }
        return true
    }
}

private struct MediaFolderView: View {
    let model: AppModel
    let server: MediaServer
    let folder: String
    let title: String
    @State private var items: [MediaItem] = []
    @State private var loading = true
    @State private var failure: String?

    var body: some View {
        List(items) { item in
            if item.isFolder {
                NavigationLink {
                    MediaFolderView(model: model, server: server, folder: item.id, title: item.title)
                } label: {
                    Label(item.title, systemImage: "folder")
                }
            } else {
                Button { model.playMedia(item, among: songs) } label: { row(item) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .overlay {
            if let failure {
                ContentUnavailableView("Không đọc được", systemImage: "exclamationmark.triangle",
                                       description: Text(failure))
            } else if items.isEmpty {
                if loading { ProgressView() }
                else { ContentUnavailableView("Không có thư mục hay file nhạc", systemImage: "music.note") }
            }
        }
        .navigationTitle(title)
        .toolbar {
            Menu("Tuỳ chọn", systemImage: "ellipsis.circle") {
                if let first = songs.first {
                    Button("Phát tất cả", systemImage: "play") { model.playMedia(first, among: songs) }
                }
                Button("Thêm vào thư viện", systemImage: "plus.rectangle.on.folder") {
                    model.addToLibrary(folder: folder, named: title, of: server)
                }
            }
            .disabled(items.isEmpty)
        }
        .task { await load() }
    }

    private var songs: [MediaItem] { items.filter { !$0.isFolder } }

    private func row(_ item: MediaItem) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: item.artwork) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: "music.note").foregroundStyle(Theme.secondary)
            }
            .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 6))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).foregroundStyle(Theme.text)
                Text([item.artist, item.fileExtension.uppercased()].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Theme.secondary)
            }
            .lineLimit(1)
        }
    }

    private func load() async {
        items = []
        failure = nil
        loading = true
        defer { loading = false }
        do {
            items = try await CloudStreams.mediaItems(server, folder: folder)
        } catch {
            if !Task.isCancelled { failure = error.localizedDescription }
        }
    }
}
