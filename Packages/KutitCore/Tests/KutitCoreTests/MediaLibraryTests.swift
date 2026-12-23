import Foundation
import Testing
@testable import KutitCore

@Test func serverFolderIsIndexedOnceHoweverManyWaysItIsListed() async throws {
    let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let store = try LibraryStore.open(at: temp.appending(path: "l.sqlite")).store
    let folder = MediaFolder(control: URL(string: "http://192.168.1.5/cd")!, folderID: "top")
    try store.save(LibraryRoot(id: "r", name: "NAS", bookmark: nil, media: folder))
    #expect(try store.roots().first?.media == folder)

    var song = MediaItem(id: "1", title: "Đêm/xanh", isFolder: false, url: URL(string: "http://192.168.1.5/m/1.flac?x=1&y=2"))
    song.fileExtension = "flac"
    song.album = "A"
    let listed = song
    let access = MediaScanner.Access(
        list: { id in
            // Two virtual folders showing the same song, and one that loops back.
            id == "top" ? ["a", "b", "top"].map { MediaItem(id: $0, title: $0, isFolder: true) } : [listed]
        },
        data: { _ in Data() })
    let scanner = MediaScanner(store: store, artwork: ArtworkStore(folder: temp), access: access)
    #expect(try await scanner.scan(rootID: "r", folder: folder).added == 1)
    #expect(try await scanner.scan(rootID: "r", folder: folder) == ScanResult())

    let track = try #require(store.tracks(in: ["r": MediaTrackURL.base(rootID: "r")]).first)
    #expect(track.title == "Đêm/xanh" && track.ref.path == "a/Đêm-xanh.flac" && track.url.pathExtension == "flac")
    #expect(MediaTrackURL.resource(track.url) == listed.url)
    #expect(CloudTrackURL.parse(track.url) == nil)
}
