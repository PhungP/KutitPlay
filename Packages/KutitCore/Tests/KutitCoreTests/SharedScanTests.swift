import Foundation
import Testing
@testable import KutitCore

@Test func aFolderThatCannotBeOpenedDoesNotLoseTheRest() async throws {
    let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let store = try LibraryStore.open(at: base.appending(path: "library.sqlite")).store
    let folder = CloudFolder(provider: .googleDrive, folderID: CloudAPI.sharedWithMeID)
    try store.save(LibraryRoot(id: "r", name: "Shared", bookmark: nil, cloud: folder))
    let song = CloudItem(id: "s", name: "a.flac", isFolder: false)
    func scanner(_ list: @escaping @Sendable (CloudItem) throws -> [CloudItem]) -> CloudScanner {
        CloudScanner(store: store, artwork: ArtworkStore(folder: base.appending(path: "art")),
                     access: .init(list: { try list($0) }, reader: { _ in throw URLError(.badURL) },
                                   data: { _ in Data() }))
    }
    let locked = CloudItem(id: "locked", name: "Locked", isFolder: true)
    let result = try await scanner {
        if $0.id == "locked" { throw CloudError.server(403, "") }
        return [locked, song]
    }.scan(rootID: "r", folder: folder)
    #expect(result.added == 1)
    #expect(result.unreadFolders == 1)

    // A walk with a gap removes nothing.
    let partial = try await scanner {
        if $0.id == "locked" { throw CloudError.server(403, "") }
        return [locked]
    }.scan(rootID: "r", folder: folder)
    #expect(partial.removed == 0)

    await #expect(throws: CloudError.self) {
        try await scanner { _ in throw CloudError.server(401, "") }.scan(rootID: "r", folder: folder)
    }
}
