import SwiftUI

struct FoldersView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.folders) { folder in
                    Toggle(isOn: Binding(get: { !model.hiddenSources.contains(folder.id) },
                                         set: { model.setShown($0, source: folder.id) })) {
                        Text(folder.name)
                        if !folder.isAvailable {
                            Text("Không truy cập được. Gỡ rồi thêm lại.").font(.caption).foregroundStyle(.orange)
                        } else if model.offline.contains(folder.id) {
                            Text("Không kết nối được. Nhạc tạm ẩn.").font(.caption).foregroundStyle(.orange)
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
