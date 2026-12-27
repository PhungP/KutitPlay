import SwiftUI
import UniformTypeIdentifiers

struct FoldersView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.folders) { folder in
                    HStack {
                        Toggle(isOn: Binding(get: { !model.hiddenSources.contains(folder.id) },
                                             set: { model.setShown($0, source: folder.id) })) {
                            SourceLabel(model: model, folder: folder)
                        }
                        if model.scans[folder.id] == nil {
                            Button("Quét", systemImage: "arrow.clockwise") { model.scan(folder.id) }
                                .labelStyle(.iconOnly).buttonStyle(.borderless)
                        } else {
                            ProgressView()
                        }
                    }
                    .deleteDisabled(folder.id == "documents")
                }
                .onDelete { offsets in
                    offsets.map { model.folders[$0].id }.forEach(model.removeFolder)
                }
                if !model.hiddenFolders.isEmpty {
                    Section("Thư mục đang ẩn") {
                        ForEach(model.hiddenFolders) { folder in
                            HStack {
                                Text(folder.name)
                                Spacer()
                                Button("Hiện lại") { model.unhide(folder) }.buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Nguồn nhạc")
            .safeAreaInset(edge: .bottom) {
                Text("Tắt công tắc để ẩn nguồn khỏi thư viện. Vuốt để gỡ. File nhạc không bị xoá.")
                    .font(.caption).foregroundStyle(Theme.secondary).padding()
            }
            .toolbar { Button("Xong") { dismiss() } }
        }
    }
}

/// The files copied into the app: add more, or delete them.
struct ImportedFilesView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @State private var deleting: AppModel.ImportedFile?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Nhập file", systemImage: "square.and.arrow.down") { importing = true }
                }
                Section {
                    ForEach(model.importedFiles) { file in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(file.name).lineLimit(2)
                                Text(Int64(file.size), format: .byteCount(style: .file))
                                    .font(.caption).foregroundStyle(Theme.secondary)
                            }
                            Spacer()
                            Button("Xoá", systemImage: "trash", role: .destructive) { deleting = file }
                                .labelStyle(.iconOnly).buttonStyle(.borderless)
                        }
                        .swipeActions { Button("Xoá", systemImage: "trash") { deleting = file }.tint(.red) }
                    }
                } footer: {
                    Text("Đây là bản sao app đang giữ. Xoá ở đây không đụng đến file gốc.")
                }
            }
            .navigationTitle("File")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Xong") { dismiss() } }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.audio],
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { model.importFiles(urls) }
            }
            .confirmationDialog("Xoá file này khỏi app?",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { file in
                Button("Xoá", role: .destructive) { model.delete(file) }
            } message: { file in
                Text("\(file.name) sẽ bị xoá hẳn, không khôi phục được.")
            }
        }
        .modifier(MessageAlert(model: model))
        .onAppear { model.refreshImportedFiles() }
    }
}

/// The folders, servers and cloud folders that were added: add a folder, or remove one.
struct ManageFoldersView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false
    @State private var removing: AppModel.Folder?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Thêm thư mục", systemImage: "folder.badge.plus") { adding = true }
                }
                Section {
                    ForEach(model.folders.filter { $0.id != AppModel.documentsID }) { folder in
                        HStack {
                            SourceLabel(model: model, folder: folder)
                            Spacer()
                            Button("Gỡ", systemImage: "trash", role: .destructive) { removing = folder }
                                .labelStyle(.iconOnly).buttonStyle(.borderless)
                        }
                        .swipeActions { Button("Gỡ", systemImage: "trash") { removing = folder }.tint(.red) }
                    }
                } footer: {
                    Text("Gỡ thư mục chỉ bỏ nó khỏi thư viện. File nhạc không bị xoá.")
                }
            }
            .navigationTitle("Thư mục")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Xong") { dismiss() } }
            .fileImporter(isPresented: $adding, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result { model.addFolder(url) }
            }
            .confirmationDialog("Gỡ thư mục này?",
                                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                                titleVisibility: .visible, presenting: removing) { folder in
                Button("Gỡ", role: .destructive) { model.removeFolder(folder.id) }
            } message: { folder in
                Text("\(folder.name) được gỡ khỏi thư viện. File nhạc không bị xoá.")
            }
        }
        .modifier(MessageAlert(model: model))
    }
}

/// Shows the app's messages above a sheet.
private struct MessageAlert: ViewModifier {
    @Bindable var model: AppModel

    func body(content: Content) -> some View {
        content.alert("Thông báo", isPresented: Binding(get: { model.message != nil },
                                                        set: { if !$0 { model.message = nil } })) {
        } message: {
            Text(model.message ?? "")
        }
    }
}

/// A row that opens to show what was hidden, each with a way to bring it back.
struct HiddenRows: View {
    let model: AppModel
    let folders: [HiddenFolder]
    @State private var open = false

    var body: some View {
        if !folders.isEmpty {
            Button(open ? String(localized: "Thu gọn mục đã ẩn") : String(localized: "Hiện mục đã ẩn (\(folders.count))"),
                   systemImage: open ? "chevron.up" : "eye") { open.toggle() }
                .font(.subheadline)
                .listRowBackground(Theme.surface)
            if open {
                ForEach(folders) { folder in
                    HStack {
                        Label(folder.name, systemImage: "eye.slash").foregroundStyle(Theme.secondary).lineLimit(1)
                        Spacer()
                        Button("Hiện lại") { model.unhide(folder) }.buttonStyle(.borderless)
                    }
                    .listRowBackground(Theme.surface)
                }
            }
        }
    }
}
