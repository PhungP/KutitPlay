import KutitCore
import SwiftUI

struct CloudView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var showingLinks = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Phát từ link", systemImage: "link") { showingLinks = true }
                }
                ForEach(CloudProvider.allCases) { provider in
                    Section(provider.name) {
                        if model.cloud.signedIn.contains(provider) {
                            if provider == .googleDrive {
                                folderLink(provider, "root", String(localized: "Drive của tôi"))
                                folderLink(provider, CloudAPI.sharedWithMeID, String(localized: "Được chia sẻ với tôi"))
                            } else {
                                NavigationLink("Duyệt \(provider.name)") {
                                    CloudFolderView(model: model, provider: provider, folder: nil)
                                }
                            }
                            Button("Đăng xuất", role: .destructive) { model.cloud.signOut(provider) }
                        } else {
                            Button("Đăng nhập") { model.signIn(provider) }
                        }
                        NavigationLink("Thiết lập API") { CloudSetupView(model: model, provider: provider) }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Clouds")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Xong") { dismiss() } }
        }
        .safeAreaInset(edge: .bottom) {
            if model.shownTrack != nil { PlayerBar(model: model) }
        }
        .sheet(isPresented: $showingLinks) { LinksView(model: model) }
        // While the link sheet is up it shows the message itself.
        .alert("Thông báo", isPresented: Binding(get: { model.message != nil && !showingLinks },
                                                set: { if !$0 { model.message = nil } })) {
        } message: {
            Text(model.message ?? "")
        }
    }

    private func folderLink(_ provider: CloudProvider, _ id: String, _ name: String) -> some View {
        NavigationLink(name) {
            CloudFolderView(model: model, provider: provider,
                            folder: CloudItem(id: id, name: name, isFolder: true))
        }
    }
}

private struct CloudSetupView: View {
    let model: AppModel
    let provider: CloudProvider
    @Environment(\.dismiss) private var dismiss
    @State private var draft = CloudCredentials()

    var body: some View {
        Form {
            Section {
                TextField("Client ID", text: $draft.clientID)
                SecureField("Khoá bí mật (nếu có)", text: $draft.clientSecret)
                if provider == .googleDrive { SecureField("API key (cho link công khai)", text: $draft.apiKey) }
            } footer: {
                Text(help)
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        }
        .navigationTitle("API \(provider.name)")
        .toolbar {
            Button("Lưu") {
                if model.saveCloud(draft, for: provider) { dismiss() }
            }
        }
        .onAppear { draft = model.cloud.credentials[provider] ?? CloudCredentials() }
    }

    private var help: String {
        provider == .googleDrive
            ? String(localized: "Google Cloud Console: bật Google Drive API. Đăng nhập: tạo OAuth client loại iOS với bundle ID com.kutitplay.app (loại này không có khoá bí mật). Link thư mục công khai: chỉ cần API key. Thông tin được lưu trong Keychain trên máy này.")
            : String(localized: "Microsoft Entra: đăng ký app, thêm nền tảng Mobile and desktop với redirect URI kutitplay://auth, quyền Files.Read. App di động không dùng khoá bí mật. Thông tin được lưu trong Keychain trên máy này.")
    }
}

struct CloudFolderView: View {
    let model: AppModel
    let provider: CloudProvider
    /// Nil is the top of the drive.
    let folder: CloudItem?
    @State private var items: [CloudItem]?
    @State private var failure: String?

    var body: some View {
        List {
            if let folder, items?.isEmpty == false {
                Button("Thêm vào thư viện", systemImage: "plus.rectangle.on.folder") {
                    model.addToLibrary(folder, from: provider)
                }
            }
            ForEach(shown) { item in
            Group {
            if item.isFolder {
                NavigationLink {
                    CloudFolderView(model: model, provider: provider, folder: item)
                } label: {
                    Label(item.name, systemImage: "folder")
                }
            } else if model.isAudio(item.name) {
                Button { model.playCloud(item, among: audio, from: provider) } label: {
                    Label(item.name, systemImage: "play.circle")
                }
            }
            }
            .swipeActions {
                if isSharedWithMe {
                    Button("Ẩn", systemImage: "eye.slash") {
                        model.hide(HiddenFolder(key: hidingKey(item), name: item.name))
                    }
                }
            }
            }
            if isSharedWithMe { HiddenRows(model: model, folders: hiddenHere) }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .overlay {
            if let failure { ContentUnavailableView("Không đọc được", systemImage: "exclamationmark.triangle",
                                                    description: Text(failure)) }
            else if items == nil { ProgressView() }
            else if items?.contains(where: { $0.isFolder || model.isAudio($0.name) }) == false {
                ContentUnavailableView("Không có thư mục hay file nhạc", systemImage: "music.note")
            }
        }
        .navigationTitle(folder?.name ?? provider.name)
        .toolbar {
            if let folder, items?.isEmpty == false {
                Menu("Tuỳ chọn", systemImage: "ellipsis.circle") {
                    if let first = audio.first {
                        Button("Phát tất cả", systemImage: "play") {
                            model.playCloud(first, among: audio, from: provider)
                        }
                    }
                    Button("Thêm vào thư viện", systemImage: "plus.rectangle.on.folder") {
                        model.addToLibrary(folder, from: provider)
                    }
                }
            }
        }
        .task {
            do { items = try await model.cloud.list(provider, folder) }
            catch { failure = error.localizedDescription }
        }
    }

    private var isSharedWithMe: Bool { folder?.id == CloudAPI.sharedWithMeID }

    private func hidingKey(_ item: CloudItem) -> String {
        HiddenPaths.key(source: CloudAPI.sharedWithMeID, path: item.fileName)
    }

    private var hiddenHere: [HiddenFolder] {
        let keys = Set((items ?? []).map(hidingKey))
        return model.hiddenFolders.filter { keys.contains($0.key) }
    }

    private var shown: [CloudItem] {
        let all = items ?? []
        guard isSharedWithMe else { return all }
        let hidden = Set(model.hiddenFolders.map(\.key))
        return all.filter { !hidden.contains(hidingKey($0)) }
    }

    /// The playable files of this folder, in listed order.
    private var audio: [CloudItem] {
        shown.filter { !$0.isFolder && model.isAudio($0.name) }
    }
}

/// The folder behind a pasted link, with its own navigation and player.
struct LinkedFolderView: View {
    let model: AppModel
    let folder: CloudItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            CloudFolderView(model: model, provider: .googleDrive, folder: folder)
                .alert("Thông báo", isPresented: Binding(get: { model.message != nil },
                                                        set: { if !$0 { model.message = nil } })) {
                } message: {
                    Text(model.message ?? "")
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } }
                }
        }
        .safeAreaInset(edge: .bottom) {
            if model.shownTrack != nil { PlayerBar(model: model) }
        }
    }
}
