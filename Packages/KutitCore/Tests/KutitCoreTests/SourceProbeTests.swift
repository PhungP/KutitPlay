import Foundation
import Testing
@testable import KutitCore

private let folder = MediaFolder(control: URL(string: "http://192.168.1.2/cd")!, folderID: "7")

@Test func aServerIsThereOnlyWhenItListsTheFolder() async {
    let listing = Data("<Envelope><Body><Result>&lt;DIDL-Lite/&gt;</Result></Body></Envelope>".utf8)
    #expect(await SourceProbe.server(folder) { _ in listing })
    // Something else at the same address, on another network.
    #expect(await SourceProbe.server(folder) { _ in Data("<html/>".utf8) } == false)
    #expect(await SourceProbe.server(folder) { _ in throw URLError(.timedOut) } == false)
}

@Test func aFolderThatCannotBeListedIsGone() async {
    #expect(await SourceProbe.folder(FileManager.default.temporaryDirectory))
    #expect(await SourceProbe.folder(URL(filePath: "/nowhere/\(UUID().uuidString)")) == false)
}

@Test func browsesTheLibraryByFolder() {
    let tracks = [("r", "B/2.flac"), ("r", "A/x/10.flac"), ("r", "A/x/9.flac"), ("r", "top.flac"), ("s", "A/other.flac")]
        .map { Track(url: URL(filePath: "/\($0.0)/\($0.1)"), ref: TrackRef(rootID: $0.0, path: $0.1)) }
    let index = LibraryIndex(tracks: tracks)
    let top = index.folder(rootID: "r", path: "")
    #expect(top.folders == ["A", "B"])
    #expect(top.tracks.map(\.ref.path) == ["top.flac"])
    #expect(index.folder(rootID: "r", path: "A").folders == ["x"])
    #expect(index.folder(rootID: "r", path: "A/x").tracks.map(\.ref.path) == ["A/x/9.flac", "A/x/10.flac"])
}
