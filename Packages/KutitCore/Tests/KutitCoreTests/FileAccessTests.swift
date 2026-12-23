import Foundation
import Testing
@testable import KutitCore

private func folder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Test func filesWithoutContentAreNotDownloaded() throws {
    let folder = try folder()
    let whole = folder.appending(path: "a.wav")
    try Data(count: 10_000).write(to: whole)
    #expect(FileAccess.isDownloaded(whole))

    // Sparse: a size and no blocks, which is how a dataless file looks.
    let empty = folder.appending(path: "b.wav")
    FileManager.default.createFile(atPath: empty.path, contents: nil)
    try FileHandle(forWritingTo: empty).truncate(atOffset: 10_000_000)
    #expect(!FileAccess.isDownloaded(empty))

    try Data().write(to: folder.appending(path: ".c.wav.icloud"))
    #expect(!FileAccess.isDownloaded(folder.appending(path: "c.wav")))
}

@Test func scanningListsFilesThatAreNotDownloadedWithoutReadingThem() async throws {
    let music = try folder()
    try FileManager.default.createDirectory(at: music.appending(path: "Album"), withIntermediateDirectories: true)
    try Data().write(to: music.appending(path: "Album/.song.flac.icloud"))
    let temp = try folder()
    let store = try LibraryStore.open(at: temp.appending(path: "l.sqlite")).store
    try store.save(LibraryRoot(id: "r", name: "iCloud", bookmark: nil))
    let scanner = LibraryScanner(store: store, artwork: ArtworkStore(folder: temp))

    #expect(try await scanner.scan(rootID: "r", folder: music).added == 1)
    let track = try #require(store.tracks(in: ["r": music]).first)
    #expect(track.ref.path == "Album/song.flac" && track.isReadable)
    #expect(track.metadata.album == "Album" && track.metadata.sampleRate == nil)
    #expect(try await scanner.scan(rootID: "r", folder: music) == ScanResult())

    // Once it has arrived, the next scan reads it (and finds it is not really audio).
    try FileManager.default.removeItem(at: music.appending(path: "Album/.song.flac.icloud"))
    try Data("nothing".utf8).write(to: music.appending(path: "Album/song.flac"))
    let second = try await scanner.scan(rootID: "r", folder: music)
    #expect(second.updated == 1 && second.unreadable == 1)
}
