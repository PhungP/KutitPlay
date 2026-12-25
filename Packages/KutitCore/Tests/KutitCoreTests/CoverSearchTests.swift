import Foundation
import GRDB
import Testing
@testable import KutitCore

@Test func coverSearchAsksWithLooseKeywords() throws {
    let request = try #require(CoverSearch.search("  A (B) OR+C ", in: .musicBrainz))
    #expect(request.value(forHTTPHeaderField: "User-Agent") == "KutitPlay/1.0")
    let url = try #require(request.url)
    let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "query" }?.value
    #expect(query == #"releasegroup:(a \(b\) or\+c) artist:(a \(b\) or\+c)"#)
    #expect(url.absoluteString.contains("%2B"))
    #expect(CoverSearch.search("  ", in: .deezer) == nil)
}

@Test func coverSearchSuggestsWordsFromWhatIsKnown() {
    #expect(CoverSearch.suggestions(album: "Abbey Road (Remastered)", artist: "The Beatles", title: "Something",
                                    path: "Rock/abbey_road/03 - Something.flac")
            == ["Abbey Road The Beatles", "Abbey Road", "Something The Beatles", "Something"])
    #expect(CoverSearch.suggestions(album: nil, artist: nil, title: "07. Diễm Xưa [HQ] feat. X", path: "a.wav")
            == ["Diễm Xưa", "a"])
    #expect(CoverSearch.suggestions(album: nil, artist: nil, title: "1999", path: nil) == ["1999"])
    #expect(CoverSearch.suggestions(album: nil, artist: "x", title: " ", path: nil).isEmpty)
}

@Test func coverSearchReadsThePictureSize() throws {
    // The header of a 3 × 2 PNG is enough.
    let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAMAAAACCAIAAAASFvFNAAAADklEQVR4nGNgQAH/gQAAC/YB/x4sF1sAAAAASUVORK5CYII="))
    let size = CoverSearch.pictureSize(png)
    #expect(size?.width == 3 && size?.height == 2)
    #expect(CoverSearch.pictureSize(Data("no".utf8)) == nil)
}

@Test func coverSearchReadsTheAnswer() throws {
    let json = """
    {"count":2,"release-groups":[
      {"id":"f5093c06-23e3-404f-aeaa-40f72885ee3a","title":"Album","first-release-date":"1973-03-01",
       "artist-credit":[{"name":"One"},{"name":"Two"}]},
      {"id":"../../x","title":"Not an id"}]}
    """
    let found = try CoverSearch.candidates(from: Data(json.utf8), of: .musicBrainz)
    #expect(found.map(\.title) == ["Album"])
    #expect(found.first?.artist == "One, Two" && found.first?.year == "1973")
    #expect(found.first?.thumbnail.absoluteString
            == "https://coverartarchive.org/release-group/f5093c06-23e3-404f-aeaa-40f72885ee3a/front-250")
}

@Test func coverSearchAsksEachSource() throws {
    let iTunes = try #require(CoverSearch.search("A B", in: .iTunes, country: "US")?.url)
    #expect(iTunes.host() == "itunes.apple.com" && iTunes.absoluteString.contains("term=A%20B")
            && iTunes.absoluteString.contains("country=US"))
    let deezer = try #require(CoverSearch.search("A", in: .deezer)?.url)
    #expect(deezer.absoluteString == "https://api.deezer.com/search/album?q=A&limit=8")
}

@Test func coverSearchReadsITunesAndDeezer() throws {
    let iTunes = """
    {"results":[
      {"collectionId":1,"collectionName":"A","artistName":"B","releaseDate":"1969-09-26T07:00:00Z",
       "artworkUrl100":"https://is1-ssl.mzstatic.com/x/100x100bb.jpg"},
      {"collectionId":2,"collectionName":"Elsewhere","artworkUrl100":"https://mzstatic.com.example.org/100x100bb.jpg"}]}
    """
    let apple = try CoverSearch.candidates(from: Data(iTunes.utf8), of: .iTunes)
    #expect(apple.map(\.title) == ["A"] && apple.first?.year == "1969")
    #expect(apple.first?.picture.absoluteString == "https://is1-ssl.mzstatic.com/x/1200x1200bb.jpg")

    let deezer = """
    {"data":[{"id":3,"title":"C","artist":{"name":"D"},
      "cover_medium":"https://cdn-images.dzcdn.net/250.jpg","cover_xl":"https://cdn-images.dzcdn.net/1000.jpg"},
      {"id":4,"title":"No picture","cover_medium":null,"cover_xl":null}]}
    """
    let found = try CoverSearch.candidates(from: Data(deezer.utf8), of: .deezer)
    #expect(found.map(\.title) == ["C"] && found.first?.artist == "D")
    #expect(throws: (any Error).self) {
        try CoverSearch.candidates(from: Data(#"{"error":{"code":4}}"#.utf8), of: .deezer)
    }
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
