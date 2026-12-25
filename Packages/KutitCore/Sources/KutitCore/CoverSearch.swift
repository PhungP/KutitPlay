import Foundation
import ImageIO

/// Covers looked up by album and artist name. None of the sources needs a key, and nothing is
/// sent until asked.
///
/// The iTunes Search API and Deezer terms restrict keeping their artwork (see
/// docs/PHASE_3_PLAN.md): read them again before releasing the app.
public enum CoverSearch {
    public enum Source: String, CaseIterable, Sendable {
        /// MusicBrainz finds the release, the Cover Art Archive holds its picture.
        case musicBrainz = "MusicBrainz"
        case iTunes
        case deezer = "Deezer"
    }

    public struct Candidate: Identifiable, Sendable, Equatable {
        public let id: String
        public let source: Source
        public let title: String
        public let artist: String
        public let year: String?
        /// May answer 404: not every release has a picture.
        public let thumbnail: URL
        /// The picture to keep.
        public let picture: URL
    }

    /// MusicBrainz asks every client to name itself.
    public static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("KutitPlay/1.0", forHTTPHeaderField: "User-Agent")
        return request
    }

    /// Nil when there are no words to look for. `country` picks the iTunes store.
    public static func search(_ keywords: String, in source: Source, country: String = "VN") -> URLRequest? {
        let words = keywords.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return nil }
        let joined = words.joined(separator: " ")
        switch source {
        case .musicBrainz:
            // Any of the words may be in the name or the artist: the best matches come first.
            // Lowercase so that AND, OR and NOT stay words; the rest of the signs are escaped.
            let special = Set("+-&|!(){}[]^\"~*?:\\/")
            let escaped = joined.lowercased().map { special.contains($0) ? "\\\($0)" : String($0) }.joined()
            return get("https://musicbrainz.org/ws/2/release-group/",
                       ["query": "releasegroup:(\(escaped)) artist:(\(escaped))", "fmt": "json", "limit": "8"])
        case .iTunes:
            return get("https://itunes.apple.com/search",
                       ["term": joined, "media": "music", "entity": "album", "limit": "8", "country": country])
        case .deezer:
            return get("https://api.deezer.com/search/album", ["q": joined, "limit": "8"])
        }
    }

    /// Keywords worth trying, best first, from what is known about a song or an album.
    public static func suggestions(album: String?, artist: String?, title: String?, path: String?) -> [String] {
        let parts = (path ?? "").split(separator: "/").map(String.init)
        let file = parts.last.map { ($0 as NSString).deletingPathExtension }
        let folder = parts.count > 1 ? parts[parts.count - 2] : nil
        let artist = tidy(artist)
        func with(_ name: String) -> String {
            artist.isEmpty || name.localizedCaseInsensitiveContains(artist) ? name : "\(name) \(artist)"
        }
        var found: [String] = []
        for name in [album, title, file, folder].map(tidy) where !name.isEmpty {
            for words in [with(name), name]
            where !found.contains(where: { $0.caseInsensitiveCompare(words) == .orderedSame }) {
                found.append(words)
            }
        }
        return Array(found.prefix(6))
    }

    /// A tag or file name without what only gets in the way of a search.
    private static func tidy(_ text: String?) -> String {
        var text = (text ?? "").precomposedStringWithCanonicalMapping
        for pattern in [#"\([^)]*\)|\[[^\]]*\]|\{[^}]*\}"#,   // notes in brackets
                        #"(?i)\b(feat|ft)\.\s.*$"#,           // guests
                        #"^\s*(\d{1,2}-)?\d{1,3}\s*[.\-_)]\s*"#, // a track number
                        #"^\s*0\d\s+"#,
                        #"[_\-–—|]+"#] {
            text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Width and height from the first part of a picture file, without the rest of it.
    public static func pictureSize(_ data: Data) -> (width: Int, height: Int)? {
        let source = CGImageSourceCreateIncremental(nil)
        CGImageSourceUpdateData(source, data as CFData, false)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        return (width, height)
    }

    private static func get(_ address: String, _ items: KeyValuePairs<String, String>) -> URLRequest {
        var url = URLComponents(string: address)!
        url.queryItems = items.map { URLQueryItem(name: $0.key, value: $0.value) }
        // A plus sign would be read as a space on the other side.
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return request(url.url!)
    }

    public static func candidates(from data: Data, of source: Source) throws -> [Candidate] {
        switch source {
        case .musicBrainz: try musicBrainz(data)
        case .iTunes: try iTunes(data)
        case .deezer: try deezer(data)
        }
    }

    private static func musicBrainz(_ data: Data) throws -> [Candidate] {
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
            func cover(_ size: Int) -> URL {
                URL(string: "https://coverartarchive.org/release-group/\(group.id)/front-\(size)")!
            }
            return Candidate(id: "mb-\(group.id)", source: .musicBrainz, title: group.title,
                             artist: (group.credits ?? []).map(\.name).joined(separator: ", "),
                             year: year(group.date), thumbnail: cover(250), picture: cover(1200))
        }
    }

    private static func iTunes(_ data: Data) throws -> [Candidate] {
        struct Answer: Decodable {
            struct Album: Decodable {
                let collectionId: Int
                let collectionName: String
                let artistName: String?
                let releaseDate: String?
                let artworkUrl100: String?
            }
            let results: [Album]
        }
        return try JSONDecoder().decode(Answer.self, from: data).results.compactMap { album in
            // The address names the size it gives; a larger one is asked for the same way.
            guard let small = album.artworkUrl100,
                  let thumbnail = picture(small.replacingOccurrences(of: "100x100bb", with: "250x250bb"), on: "mzstatic.com"),
                  let large = picture(small.replacingOccurrences(of: "100x100bb", with: "1200x1200bb"), on: "mzstatic.com")
            else { return nil }
            return Candidate(id: "it-\(album.collectionId)", source: .iTunes, title: album.collectionName,
                             artist: album.artistName ?? "", year: year(album.releaseDate),
                             thumbnail: thumbnail, picture: large)
        }
    }

    private static func deezer(_ data: Data) throws -> [Candidate] {
        struct Answer: Decodable {
            struct Album: Decodable {
                struct Artist: Decodable { let name: String }
                let id: Int
                let title: String
                let artist: Artist?
                let medium: String?
                let large: String?

                enum CodingKeys: String, CodingKey {
                    case id, title, artist, medium = "cover_medium", large = "cover_xl"
                }
            }
            /// Absent when it reports an error, such as too many requests.
            let data: [Album]
        }
        return try JSONDecoder().decode(Answer.self, from: data).data.compactMap { album in
            guard let thumbnail = picture(album.medium, on: "dzcdn.net"),
                  let large = picture(album.large, on: "dzcdn.net") else { return nil }
            return Candidate(id: "dz-\(album.id)", source: .deezer, title: album.title, artist: album.artist?.name ?? "",
                             year: nil, thumbnail: thumbnail, picture: large)
        }
    }

    /// Only an HTTPS picture on the service's own servers is fetched.
    private static func picture(_ address: String?, on domain: String) -> URL? {
        guard let url = address.flatMap({ URL(string: $0) }), url.scheme == "https",
              let host = url.host(), host == domain || host.hasSuffix("." + domain) else { return nil }
        return url
    }

    private static func year(_ date: String?) -> String? {
        date.map { String($0.prefix(4)) }.flatMap { $0.isEmpty ? nil : $0 }
    }
}
