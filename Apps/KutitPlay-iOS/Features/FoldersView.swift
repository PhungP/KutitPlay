import SwiftUI

struct FoldersView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.folders) { folder in
                    VStack(alignment: .leading) {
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
            }
            .navigationTitle("Thư mục nhạc")
            .safeAreaInset(edge: .bottom) {
                Text("Vuốt để gỡ khỏi thư viện. File nhạc không bị xoá.")
                    .font(.caption).foregroundStyle(Theme.secondary).padding()
            }
            .toolbar { Button("Xong") { dismiss() } }
        }
    }
}
