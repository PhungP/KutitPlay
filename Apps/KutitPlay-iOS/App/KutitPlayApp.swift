import SwiftUI

@main
struct KutitPlayApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            LibraryView(model: model)
                .preferredColorScheme(.dark)
                .tint(Theme.champagne)
        }
        .onChange(of: phase) { _, phase in
            if phase != .active { Task { await model.saveQueue() } }
        }
    }
}
