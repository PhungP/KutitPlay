import Foundation
import GRDB
import Testing
@testable import KutitCore

@Test func coverSearchAsksForTheAlbumAndArtist() throws {
    let request = try #require(CoverSearch.search(album: " A \"B\" + C ", artist: "D&E"))
    #expect(request.value(forHTTPHeaderField: "User-Agent") == "KutitPlay/1.0")
    let url = try #require(request.url)
    let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "query" }?.value
    #expect(query == #"releasegroup:"A \"B\" + C" AND artist:"D&E""#)
    #expect(url.absoluteString.contains("%2B"))
    #expect(CoverSearch.search(album: "  ", artist: "x") == nil)
}

@Test func coverSearchReadsTheAnswer() throws {
    let json = """
    {"count":2,"release-groups":[
      {"id":"f5093c06-23e3-404f-aeaa-40f72885ee3a","title":"Album","first-release-date":"1973-03-01",
       "artist-credit":[{"name":"One"},{"name":"Two"}]},
      {"id":"../../x","title":"Not an id"}]}
    """
    let found = try CoverSearch.candidates(from: Data(json.utf8))
    #expect(found.map(\.title) == ["Album"])
    #expect(found.first?.artist == "One, Two" && found.first?.year == "1973")
    #expect(found.first?.cover(250).absoluteString
            == "https://coverartarchive.org/release-group/f5093c06-23e3-404f-aeaa-40f72885ee3a/front-250")
}

@Test func aPickedCoverStaysUntilItIsTakenAway() throws {
    let store = try LibraryStore(database: DatabaseQueue())
    try store.save(LibraryRoot(id: "r", name: "R", bookmark: nil))
    let folder = URL(filePath: "/music")
    try store.database.write { db in
        try db.execute(sql: "INSERT INTO track (rootID, path, id, size, modified, readable, artwork) VALUES ('r', 'a.wav', ?, 1, 0, 1, 'own.jpg')",
                       arguments: [UUID().uuidString])
    }
    let ref = TrackRef(rootID: "r", path: "a.wav")
    try store.setCover("picked.jpg", for: [ref])
    #expect(try store.tracks(in: ["r": folder]).map(\.artwork) == ["picked.jpg"])
    try store.setCover(nil, for: [ref])
    #expect(try store.tracks(in: ["r": folder]).map(\.artwork) == ["own.jpg"])
}
