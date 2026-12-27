import AVFoundation
import Foundation
import Testing
@testable import KutitCore

private func temporaryFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A short silent 16-bit mono WAV.
private func wav(frames: Int = 441) -> Data {
    var data = Data()
    func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
    data.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + frames * 2))
    data.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
    put(UInt32(44_100)); put(UInt32(88_200)); put(UInt16(2)); put(UInt16(16))
    data.append(contentsOf: Array("data".utf8)); put(UInt32(frames * 2))
    data.append(Data(count: frames * 2))
    return data
}

private let png = Data(base64Encoded:
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhWpMIQAAAABJRU5ErkJggg==")!

private struct Library {
    let music: URL
    let store: LibraryStore
    let scanner: LibraryScanner
    let artwork: ArtworkStore

    init() throws {
        let base = try temporaryFolder()
        music = base.appending(path: "music")
        try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)
        store = try LibraryStore.open(at: base.appending(path: "db/library.sqlite")).store
        artwork = ArtworkStore(folder: base.appending(path: "artwork"))
        scanner = LibraryScanner(store: store, artwork: artwork)
        try store.save(LibraryRoot(id: "r", name: "Music", bookmark: nil))
    }

    func add(_ name: String, _ data: Data) throws {
        let url = music.appending(path: name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    func scan() async throws -> ScanResult { try await scanner.scan(rootID: "r", folder: music) }
    func tracks() throws -> [Track] { try store.tracks(in: ["r": music]) }
}

@Test func scanIsIncrementalAndKeepsTrackIdentity() async throws {
    let library = try Library()
    try library.add("a.wav", wav())
    try library.add("Album/b.wav", wav())
    try library.add("Album/cover.png", png)
    try library.add(".hidden/c.wav", wav())
    try library.add("notes.txt", Data("x".utf8))
    #expect(try await library.scan() == ScanResult(added: 2))
    #expect(try await library.scan() == ScanResult())

    let before = try library.tracks()
    let covered = try #require(before.first { $0.title == "b" })
    let cover = try #require(covered.artwork)
    #expect(FileManager.default.fileExists(atPath: library.artwork.url(for: cover).path))
    #expect(covered.metadata.sampleRate == 44_100 && covered.metadata.bitDepth == 16)

    try library.add("a.wav", wav(frames: 882))
    try FileManager.default.removeItem(at: library.music.appending(path: "Album/b.wav"))
    #expect(try await library.scan() == ScanResult(updated: 1, removed: 1))
    #expect(try library.tracks().map(\.id) == before.filter { $0.title == "a" }.map(\.id))
}

@Test func brokenFileIsListedAsUnreadableAndOthersSurvive() async throws {
    let library = try Library()
    try library.add("bad.flac", Data("fLaC\u{4}\u{FF}\u{FF}\u{FF}".utf8))
    try library.add("empty.mp3", Data())
    try library.add("good.wav", wav())
    let result = try await library.scan()
    #expect(result.added == 3 && result.unreadable == 2)
    #expect(try library.tracks().filter(\.isReadable).map(\.title) == ["good"])
}

@Test func unavailableFolderRemovesNothing() async throws {
    let library = try Library()
    try library.add("a.wav", wav())
    _ = try await library.scan()
    let moved = library.music.deletingLastPathComponent().appending(path: "moved")
    try FileManager.default.moveItem(at: library.music, to: moved)
    await #expect(throws: ScanError.self) { try await library.scan() }
    #expect(try library.tracks().count == 1)
}

@Test func removingAFolderDropsItsTracksButNotItsFiles() async throws {
    let library = try Library()
    try library.add("a.wav", wav())
    _ = try await library.scan()
    try library.store.save(LibraryRoot(id: "r", name: "Renamed", bookmark: nil))
    #expect(try library.tracks().count == 1)
    try library.store.remove(rootID: "r")
    #expect(try library.tracks().isEmpty)
    #expect(FileManager.default.fileExists(atPath: library.music.appending(path: "a.wav").path))
}

@Test func corruptDatabaseIsSetAside() throws {
    let folder = try temporaryFolder()
    let url = folder.appending(path: "library.sqlite")
    try Data(repeating: 7, count: 4096).write(to: url)
    #expect(try LibraryStore.open(at: url).recovered)
    let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    #expect(names.contains { $0.contains("corrupt-") })
}

private func flacBlock(_ type: UInt8, _ body: Data, last: Bool = false) -> Data {
    let n = body.count
    return Data([type | (last ? 0x80 : 0), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)]) + body
}

private func le(_ n: Int) -> Data { Data((0..<4).map { UInt8(n >> (8 * $0) & 0xFF) }) }
private func be(_ n: Int) -> Data { Data(le(n).reversed()) }

@Test func readsFlacCommentsAndFrontCover() throws {
    let comments = ["TITLE=Bài hát", "artist=A", "ARTIST=B", "TRACKNUMBER=3/12", "DATE=1999-05-01"]
    var vorbis = le(0) + le(comments.count)
    for c in comments { vorbis += le(c.utf8.count) + Data(c.utf8) }
    let picture = be(3) + be(0) + be(0) + Data(count: 16) + be(png.count) + png
    let id3 = Data("ID3".utf8) + Data([4, 0, 0, 0, 0, 0, 5]) + Data(count: 5)
    let url = try temporaryFolder().appending(path: "t.flac")
    try (id3 + Data("fLaC".utf8) + flacBlock(0, Data(count: 34)) + flacBlock(4, vorbis)
         + flacBlock(6, picture, last: true)).write(to: url)

    let tags = try FLACTags.read(url)
    #expect(tags.comments["TITLE"] == "Bài hát")
    #expect(tags.comments["ARTIST"] == "A; B")
    #expect(MetadataReader.leadingNumber(tags.comments["TRACKNUMBER"]) == 3)
    #expect(MetadataReader.year(tags.comments["DATE"]) == 1999)
    #expect(tags.picture == png)
}

@Test func truncatedFlacNeverCrashes() throws {
    let url = try temporaryFolder().appending(path: "t.flac")
    let whole = Data("fLaC".utf8) + flacBlock(4, le(0) + le(1_000_000) + le(500), last: true)
    for length in 0...whole.count {
        try whole.prefix(length).write(to: url)
        _ = try FLACTags.read(url)
    }
}

@Test func readsMPEG4Tags() async throws {
    let folder = try temporaryFolder()
    let source = folder.appending(path: "s.wav")
    try wav(frames: 44_100).write(to: source)
    let target = folder.appending(path: "t.m4a")
    let session = try #require(AVAssetExportSession(asset: AVURLAsset(url: source),
                                                    presetName: AVAssetExportPresetAppleM4A))
    func item(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = identifier
        item.value = value as NSString
        return item
    }
    session.metadata = [item(.commonIdentifierTitle, "Nhan đề"), item(.commonIdentifierArtist, "Ca sĩ"),
                        item(.commonIdentifierAlbumName, "Đĩa")]
    session.outputURL = target
    session.outputFileType = .m4a
    await session.export()
    #expect(session.status == .completed)

    let result = await MetadataReader.read(target)
    #expect(result.isReadable)
    #expect(result.metadata.title == "Nhan đề")
    #expect(result.metadata.artist == "Ca sĩ")
    #expect(result.metadata.album == "Đĩa")
}

@Test func scansTenThousandFiles() async throws {
    let library = try Library()
    let data = wav()
    for i in 0..<10_000 { try library.add("Album \(i / 100)/\(i).wav", data) }
    let clock = ContinuousClock()
    var start = clock.now
    #expect(try await library.scan().added == 10_000)
    print("10k first scan: \(clock.now - start)")
    start = clock.now
    #expect(try await library.scan() == ScanResult())
    print("10k rescan: \(clock.now - start)")
    start = clock.now
    #expect(try library.tracks().count == 10_000)
    print("10k load: \(clock.now - start)")
}

@Test func aFileThatNeverAnswersDoesNotStopTheFolder() async throws {
    let library = try Library()
    try library.add("a.wav", wav())
    try library.add("stuck.wav", wav())
    let scanner = LibraryScanner(store: library.store, artwork: library.artwork, readTimeout: 0.2) { url in
        if url.lastPathComponent == "stuck.wav" { try? await Task.sleep(for: .seconds(60)) }
        return await MetadataReader.read(url)
    }
    #expect(try await scanner.scan(rootID: "r", folder: library.music) == ScanResult(added: 2))
    let tracks = try library.tracks()
    #expect(tracks.first { $0.title == "a" }?.metadata.sampleRate == 44_100)
    #expect(tracks.first { $0.title == "stuck" }?.metadata.sampleRate == nil)
    // Read again once it answers.
    #expect(try await library.scan() == ScanResult(updated: 1))
}
