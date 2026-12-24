import Foundation

/// Covers looked up by album and artist name: MusicBrainz finds the release, the Cover Art
/// Archive holds its picture. Both are free and need no key. Nothing is sent until asked.
public enum CoverSearch {
    public struct Candidate: Identifiable, Sendable, Equatable {
        /// MusicBrainz release group.
        public let id: String
        public let title: String
        public let artist: String
        public let year: String?

        /// Answers 404 when the release group has no picture.
        public func cover(_ size: Int) -> URL {
            URL(string: "https://coverartarchive.org/release-group/\(id)/front-\(size)")!
        }
    }

    /// MusicBrainz asks every client to name itself.
    public static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("KutitPlay/1.0", forHTTPHeaderField: "User-Agent")
        return request
    }

    /// Nil when there is no album name to look for.
    public static func search(album: String, artist: String) -> URLRequest? {
        let album = album.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !album.isEmpty else { return nil }
        // Inside quotes only these two mean something to the search.
        func quoted(_ text: String) -> String {
            "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        var query = "releasegroup:" + quoted(album)
        if !artist.isEmpty { query += " AND artist:" + quoted(artist) }
        var url = URLComponents(string: "https://musicbrainz.org/ws/2/release-group/")!
        url.queryItems = [URLQueryItem(name: "query", value: query), URLQueryItem(name: "fmt", value: "json"),
                          URLQueryItem(name: "limit", value: "8")]
        // A plus sign would be read as a space on the other side.
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return request(url.url!)
    }

    public static func candidates(from data: Data) throws -> [Candidate] {
        struct Answer: Decodable {
            struct Group: Decodable {
                struct Credit: Decodable { let name: String }
                let id: String
                let title: String
                let date: String?
                let credits: [Credit]?

                enum CodingKeys: String, CodingKey {
                    case id, title, date = "first-release-date", credits = "artist-credit"
                }
            }
            let groups: [Group]

            enum CodingKeys: String, CodingKey { case groups = "release-groups" }
        }
        return try JSONDecoder().decode(Answer.self, from: data).groups.compactMap { group in
            // The id goes into an address: take nothing but what it is meant to be.
            guard UUID(uuidString: group.id) != nil else { return nil }
            let year = group.date.map { String($0.prefix(4)) }.flatMap { $0.isEmpty ? nil : $0 }
            return Candidate(id: group.id, title: group.title,
                             artist: (group.credits ?? []).map(\.name).joined(separator: ", "), year: year)
        }
    }
}
