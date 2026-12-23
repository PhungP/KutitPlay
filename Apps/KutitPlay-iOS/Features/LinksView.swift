import KutitCore
import SwiftUI

/// A link the user kept.
struct SavedLink: Codable, Identifiable, Equatable {
    /// The address as pasted.
    var url: String
    var name: String
    /// Set for Google Drive links, which can also go into the library.
    var driveID: String?
    var resourceKey: String?
    var isFolder = false
    /// A single file the user added to the library; folders are library roots of their own.
    var inLibrary = false

    var id: String { url }

    private static let key = "savedLinks"

    static func load() -> [SavedLink] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([SavedLink].self, from: $0) } ?? []
    }

    static func store(_ links: [SavedLink]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(links), forKey: key)
    }
}

/// A folder or file the user keeps out of the library.
struct HiddenFolder: Codable, Identifiable, Equatable {
    /// See `HiddenPaths.key`.
    let key: String
    let name: String

    var id: String { key }

    private static let defaultsKey = "hiddenFolders"

    static func load() -> [HiddenFolder] {
        UserDefaults.standard.data(forKey: defaultsKey)
            .flatMap { try? JSONDecoder().decode([HiddenFolder].self, from: $0) } ?? []
    }

    static func store(_ folders: [HiddenFolder]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(folders), forKey: defaultsKey)
    }
}

/// Paste a link to play it or keep it; kept links can be opened again.
struct LinksView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var removing: SavedLink?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("https://…", text: $text)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Mở", systemImage: "play") { open(text) }
                    Button("Lưu link", systemImage: "bookmark") {
                        let link = text
                        Task { if await model.saveLink(link) != nil { text = "" } }
                    }
                } footer: {
                    Text("Link Google Drive công khai (bài hoặc thư mục), hoặc link trỏ thẳng tới file nhạc. Nhạc được phát trực tuyến, không lưu vào máy. Thư mục cần API key hoặc đăng nhập.")
                }
                if !model.links.isEmpty {
                    Section("Link đã lưu") {
                        ForEach(model.links) { link in row(link) }
                    }
                }
                if let status = model.cloudStatus {
                    HStack { ProgressView(); Text(status) }
                }
            }
            .scrollContentBackground(.hidden)
            .confirmationDialog("Xoá link này?", isPresented: Binding(get: { removing != nil },
                                                                     set: { if !$0 { removing = nil } }),
                                titleVisibility: .visible, presenting: removing) { link in
                Button("Xoá", role: .destructive) { model.removeLink(link) }
            } message: { _ in
                Text("Nhạc đã thêm từ link này cũng được gỡ khỏi thư viện. File trên Google Drive không bị xoá.")
            }
            .background(Theme.background)
            .navigationTitle("Phát từ link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Xong") { dismiss() } }
        }
        .safeAreaInset(edge: .bottom) {
            if model.playback.track != nil { PlayerBar(model: model) }
        }
        .sheet(item: $model.linkedFolder) { LinkedFolderView(model: model, folder: $0) }
        .alert("Thông báo", isPresented: Binding(get: { model.message != nil && model.linkedFolder == nil },
                                                set: { if !$0 { model.message = nil } })) {
        } message: {
            Text(model.message ?? "")
        }
    }

    private func row(_ link: SavedLink) -> some View {
        HStack {
            Button { open(link.url) } label: {
                Label(link.name, systemImage: link.isFolder ? "folder" : "music.note")
                    .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            }
            if link.driveID != nil {
                let added = model.isInLibrary(link)
                Button(added ? String(localized: "Đã có trong thư viện") : String(localized: "Thêm vào thư viện"),
                       systemImage: added ? "checkmark.circle.fill" : "plus.circle") {
                    model.addToLibrary(link)
                }
                .labelStyle(.iconOnly).font(.title2).disabled(added)
            }
            Button("Xoá", systemImage: "trash", role: .destructive) { removing = link }
                .labelStyle(.iconOnly).font(.title3)
        }
        .buttonStyle(.borderless)
        .swipeActions { Button("Xoá", systemImage: "trash") { removing = link }.tint(.red) }
    }

    private func open(_ link: String) {
        guard !link.isEmpty else { return }
        model.openLink(link)
    }
}
