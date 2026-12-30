import Foundation
import Testing
@testable import KutitCore

private func track(_ path: String, album: String? = nil, artist: String? = nil, albumArtist: String? = nil,
                   number: Int? = nil, disc: Int? = nil, genre: String? = nil, title: String? = nil) -> Track {
    var m = TrackMetadata()
    (m.title, m.album, m.artist, m.albumArtist, m.genre) = (title, album, artist, albumArtist, genre)
    (m.trackNumber, m.discNumber) = (number, disc)
    return Track(url: URL(fileURLWithPath: "/m/\(path)"), metadata: m)
}

@Test func sameTitleByDifferentArtistsStaysApart() {
    let index = LibraryIndex(tracks: [
        track("a/1.flac", album: "Greatest Hits", artist: "A"),
        track("b/1.flac", album: "Greatest Hits", artist: "B"),
    ])
    #expect(index.albums.map(\.artist) == ["A", "B"])
}

@Test func compilationWithoutAlbumArtistStaysWhole() {
    let index = LibraryIndex(tracks: [
        track("v/1.flac", album: "Tuyển Tập", artist: "A", number: 1),
        track("v/2.flac", album: "Tuyển Tập", artist: "B", number: 2),
    ])
    #expect(index.albums.count == 1)
    #expect(index.albums[0].isCompilation && index.albums[0].artist == nil)
}

@Test func discsInSubfoldersMergeInOrder() {
    let index = LibraryIndex(tracks: [
        track("x/CD2/1.flac", album: "Live", artist: "A", number: 1),
        track("x/CD1/2.flac", album: "Live", artist: "Guest", number: 2),
        track("x/CD1/1.flac", album: "Live", artist: "A", number: 1),
    ])
    #expect(index.albums.count == 1)
    #expect(index.albums[0].tracks.map { $0.url.path } == ["/m/x/CD1/1.flac", "/m/x/CD1/2.flac", "/m/x/CD2/1.flac"])
}

@Test func albumArtistJoinsFoldersIgnoringCaseAndSpacing() {
    let index = LibraryIndex(tracks: [
        track("p/1.flac", album: "Duets", artist: "A", albumArtist: "Main"),
        track("q/2.flac", album: "duets ", artist: "B", albumArtist: "MAIN"),
    ])
    #expect(index.albums.count == 1)
    #expect(!index.albums[0].isCompilation)
}

@Test func untaggedTracksShareOneUnknownEntryListedLast() {
    let index = LibraryIndex(tracks: [track("a/1.wav"), track("b/2.wav"), track("c/3.flac", album: "Z", artist: "Z")])
    #expect(index.albums.map(\.title) == ["Z", nil])
    #expect(index.albums[1].tracks.count == 2)
    #expect(index.artists.map(\.name) == ["Z", nil])
}

@Test func vietnameseNamesKeepTheirMarksButSearchIgnoresThem() {
    let index = LibraryIndex(tracks: [
        track("1.flac", artist: "Thủy", title: "Đêm Xanh"),
        track("2.flac", artist: "Thúy", title: "Mưa"),
        track("3.flac", artist: "thủy".decomposedStringWithCanonicalMapping, title: "Nắng"),
    ])
    #expect(index.artists.count == 2)
    #expect(index.search("dem xanh").map(\.title) == ["Đêm Xanh"])
    #expect(index.search("XANH đêm").map(\.title) == ["Đêm Xanh"])
    #expect(index.search("thuy").count == 3)
    #expect(index.search("thuy mua").map(\.title) == ["Mưa"])
    #expect(index.search("   ").isEmpty)
}

@Test func multipleGenresListTheTrackUnderEach() {
    let index = LibraryIndex(tracks: [track("1.flac", genre: "Jazz; Pop"), track("2.flac", genre: "pop")])
    #expect(index.genres.map(\.name) == ["Jazz", "Pop"])
    #expect(index.genres[1].tracks.count == 2)
}

@Test func indexesTenThousandTracks() {
    let tracks = (0..<10_000).map {
        track("Album \($0 / 12)/\($0).flac", album: "Album \($0 / 12)", artist: "Nghệ sĩ \($0 / 60)",
              number: $0 % 12, genre: "Nhạc \($0 % 7)", title: "Bài hát số \($0)")
    }
    let clock = ContinuousClock()
    var start = clock.now
    let index = LibraryIndex(tracks: tracks)
    print("10k index: \(clock.now - start)")
    start = clock.now
    #expect(index.search("bai hat so 9999").count == 1)
    print("10k search: \(clock.now - start)")
    #expect(index.albums.count == 834)
}

/// A large library without tags lands in one group; building it must not grow with the square of its size.
@Test(.timeLimit(.minutes(1))) func aLargeUntaggedLibraryIsIndexedQuickly() {
    let tracks = (0..<30_000).map { Track(url: URL(filePath: "/music/\($0 / 10)/\($0).flac")) }
    let index = LibraryIndex(tracks: tracks)
    #expect(index.artists.map(\.tracks.count) == [30_000])
    #expect(index.genres.map(\.tracks.count) == [30_000])
    #expect(index.albums.map(\.tracks.count) == [30_000])
}
