import AVFoundation
import Foundation
import Testing
@testable import KutitCore

/// A one-second FLAC would need an encoder; a WAV header is enough for a readable file.
private func wav() -> Data {
    var data = Data("RIFF".utf8)
    func le(_ value: Int, _ bytes: Int) { for i in 0..<bytes { data.append(UInt8(value >> (8 * i) & 0xff)) } }
    le(36 + 400, 4); data += Data("WAVEfmt ".utf8); le(16, 4); le(1, 2); le(2, 2); le(44_100, 4)
    le(176_400, 4); le(4, 2); le(16, 2); data += Data("data".utf8); le(400, 4)
    return data + Data(count: 400)
}

@Test func cloudFolderIsIndexedAndKeepsAUsableAddress() async throws {
    let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let store = try LibraryStore.open(at: temp.appending(path: "l.sqlite")).store
    let folder = CloudFolder(provider: .googleDrive, folderID: "top")
    try store.save(LibraryRoot(id: "r", name: "Drive", bookmark: nil, cloud: folder))
    #expect(try store.roots().first?.cloud == folder)

    let song = CloudItem(id: "f1", name: "a b.wav", isFolder: false, size: 444, resourceKey: "k")
    let file = wav()
    let access = CloudScanner.Access(
        list: { $0.id == "top" ? [CloudItem(id: "d", name: "Album", isFolder: true)] : [song] },
        reader: { _ in
            MetadataReader.Bytes(size: Int64(file.count)) { offset, count in
                file.subdata(in: Int(offset)..<min(file.count, Int(offset) + count))
            }
        },
        data: { _ in Data() })
    let scanner = CloudScanner(store: store, artwork: ArtworkStore(folder: temp), access: access)
    #expect(try await scanner.scan(rootID: "r", folder: folder).added == 1)
    let base = ["r": CloudTrackURL.base(.googleDrive, rootID: "r")]
    // Scanning only lists: the folder stands in for the album until the tags are read.
    let listed = try #require(store.tracks(in: base).first)
    #expect(listed.metadata.sampleRate == nil && listed.metadata.album == "Album" && listed.title == "a b")
    #expect(await scanner.readTags(rootID: "r", path: "Album/a b.wav"))
    #expect(await scanner.readTags(rootID: "r", path: "Album/a b.wav") == false)
    #expect(try await scanner.scan(rootID: "r", folder: folder) == ScanResult())

    let track = try #require(store.tracks(in: ["r": CloudTrackURL.base(.googleDrive, rootID: "r")]).first)
    #expect(track.isReadable && track.metadata.sampleRate == 44_100 && track.ref.path == "Album/a b.wav")
    let parsed = try #require(CloudTrackURL.parse(track.url))
    #expect(parsed.provider == .googleDrive && parsed.item.id == "f1" && parsed.item.resourceKey == "k")
    #expect(track.url.pathExtension == "wav" && track.url.lastPathComponent == "a b.wav")
}

@Test func tagsOfAnM4AAreReadThroughByteRanges() async throws {
    let temp = FileManager.default.temporaryDirectory
    let source = temp.appending(path: "\(UUID().uuidString).wav")
    let target = temp.appending(path: "\(UUID().uuidString).m4a")
    try wav().write(to: source)
    let export = try #require(AVAssetExportSession(asset: AVURLAsset(url: source),
                                                   presetName: AVAssetExportPresetAppleM4A))
    let title = AVMutableMetadataItem()
    title.identifier = .commonIdentifierTitle
    title.value = "Đêm xanh" as NSString
    export.metadata = [title]
    export.outputURL = target
    export.outputFileType = .m4a
    await export.export()
    let file = try Data(contentsOf: target)

    let read = await MetadataReader.read(MetadataReader.Bytes(size: Int64(file.count)) { offset, count in
        file.subdata(in: Int(offset)..<min(file.count, Int(offset) + count))
    }, fileExtension: "m4a")
    #expect(read.isReadable)
    #expect(read.metadata.title == "Đêm xanh")
}
