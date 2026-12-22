import Foundation
import Testing
@testable import KutitCore

private func location() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder.appending(path: "userdata.sqlite")
}

private func track(_ name: String, root: String = "r1") -> Track {
    Track(url: URL(fileURLWithPath: "/m/\(name)"), ref: TrackRef(rootID: root, path: name))
}

private let resolver = TrackResolver(tracks: ["a", "b", "c", "d"].map { track($0) }, folderNames: ["r1": "Nhạc"])
private func stored(_ name: String) -> StoredTrack { resolver.stored(track(name)) }

@Test func playlistsSurviveReopeningAndKeepOrderAndDuplicates() throws {
    let url = try location()
    var store = try UserDataStore(at: url)
    let id = try store.createPlaylist(name: "Đêm")
    try store.append([stored("a"), stored("b"), stored("a")], to: id)
    let entries = try store.playlists()[0].entries
    try store.setEntries([entries[2].id, entries[1].id], of: id)
    try store.renamePlaylist(id, to: "Khuya")

    store = try UserDataStore(at: url)
    let playlist = try store.playlists()[0]
    #expect(playlist.name == "Khuya")
    #expect(playlist.entries.map(\.track.ref.path) == ["a", "b"])
    #expect(playlist.entries.map(\.id) == [entries[2].id, entries[1].id])
    try store.deletePlaylist(id)
    #expect(try store.playlists().isEmpty)
}

@Test func favouritesFollowAFolderThatWasAddedAgain() throws {
    let store = try UserDataStore(at: location())
    try store.setFavorite(stored("a"), true)
    try store.setFavorite(stored("a"), true)
    #expect(try store.favorites().count == 1)

    let readded = TrackResolver(tracks: [track("a", root: "r2")], folderNames: ["r2": "Nhạc"])
    let found = try #require(readded.track(try store.favorites()[0]))
    #expect(found.ref.rootID == "r2")
    try store.setFavorite(readded.stored(found), false)
    #expect(try store.favorites().isEmpty)
}

@Test func ambiguousFallbackResolvesToNothing() {
    let two = TrackResolver(tracks: [track("a", root: "x"), track("a", root: "y")],
                            folderNames: ["x": "Nhạc", "y": "Nhạc"])
    #expect(two.track(stored("a")) == nil)
}

@Test func unreadableDatabaseIsLeftUntouched() throws {
    let url = try location()
    let garbage = Data(repeating: 9, count: 4096)
    try garbage.write(to: url)
    #expect(throws: (any Error).self) { try UserDataStore(at: url) }
    #expect(try Data(contentsOf: url) == garbage)
}

private func queue(start: Int) -> PlaybackQueue {
    var q = PlaybackQueue()
    q.replace(with: ["a", "b", "c", "d"].map { track($0) }, startingAt: start)
    return q
}

@Test func shuffledQueueRoundTrips() throws {
    var original = queue(start: 2)
    original.setShuffled(true)
    original.repeatMode = .all
    let store = try UserDataStore(at: location())
    try store.save(SavedQueue(original, seconds: 42, resolver: resolver))
    try store.savePosition(50)
    let restored = try #require(try store.savedQueue()?.restore(resolver))
    #expect(restored.complete && restored.seconds == 50)
    #expect(restored.queue.playOrder == original.playOrder)
    #expect(restored.queue.current?.ref == original.current?.ref)
    #expect(restored.queue.isShuffled && restored.queue.repeatMode == .all)
}

@Test func missingTracksAreDroppedFromARestoredQueue() throws {
    let saved = SavedQueue(queue(start: 1), seconds: 30, resolver: resolver)
    let without = TrackResolver(tracks: ["a", "c", "d"].map { track($0) }, folderNames: ["r1": "Nhạc"])
    let restored = try #require(saved.restore(without))
    #expect(!restored.complete)
    #expect(restored.queue.current?.ref.path == "c")
    #expect(restored.seconds == 0)
    #expect(saved.restore(TrackResolver()) == nil)
}
