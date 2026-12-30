import Foundation

public struct Album: Identifiable, Sendable, Equatable {
    public let id: String
    /// Nil for tracks without an album tag.
    public let title: String?
    /// Nil when the artists differ or are unknown.
    public let artist: String?
    public let isCompilation: Bool
    public let year: Int?
    public let artwork: String?
    public let tracks: [Track]
}

/// Tracks sharing an artist or a genre.
public struct TrackGroup: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String?
    public let tracks: [Track]
}

/// Browsing and search over the loaded library. Built once per library change.
public struct LibraryIndex: Sendable {
    public let tracks: [Track]
    public let albums: [Album]
    public let artists: [TrackGroup]
    public let genres: [TrackGroup]
    private let searchText: [String]

    public init(tracks: [Track] = []) {
        self.tracks = tracks
        albums = Self.albums(tracks)
        artists = Self.groups(tracks) { [$0.metadata.artist ?? $0.metadata.albumArtist] }
        genres = Self.groups(tracks) { track in
            track.metadata.genre?.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) } ?? [nil]
        }
        searchText = tracks.map { track in
            let m = track.metadata
            return Self.searchable([track.title, m.artist, m.albumArtist, m.album, m.genre,
                                    track.url.lastPathComponent].compactMap { $0 }.joined(separator: " "))
        }
    }

    /// Every word of the query must appear somewhere. Case and diacritics are ignored.
    public func search(_ query: String) -> [Track] {
        let words = Self.searchable(query).split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return [] }
        return zip(tracks, searchText).compactMap { track, text in
            words.allSatisfy { text.contains($0) } ? track : nil
        }
    }

    /// What lies directly in one folder of a library root, as the files are arranged.
    public func folder(rootID: String, path: String) -> (folders: [String], tracks: [Track]) {
        let prefix = path.isEmpty ? "" : path + "/"
        var folders: Set<String> = []
        var files: [Track] = []
        for track in tracks where track.ref.rootID == rootID && track.ref.path.hasPrefix(prefix) {
            let rest = track.ref.path.dropFirst(prefix.count)
            if let slash = rest.firstIndex(of: "/") { folders.insert(String(rest[..<slash])) }
            else { files.append(track) }
        }
        let before: (String, String) -> Bool = { $0.localizedStandardCompare($1) == .orderedAscending }
        return (folders.sorted(by: before), files.sorted { before($0.ref.path, $1.ref.path) })
    }

    static func searchable(_ text: String) -> String {
        // "đ" is a letter of its own, not a "d" with a mark, so folding leaves it alone.
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "đ", with: "d")
    }

    /// Identity of a name. Diacritics stay: "Thủy" and "Thúy" are different people.
    private static func key(_ name: String?) -> String {
        (name ?? "").precomposedStringWithCanonicalMapping.lowercased()
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private struct Placed {
        let track: Track
        /// The album's folder, looking past "CD1" / "Disc 2" subfolders.
        let folder: String
        let disc: Int
        let path: String

        init(_ track: Track, pattern: Regex<(Substring, Substring, Substring)>) {
            self.track = track
            path = track.url.path
            var parent = (path as NSString).deletingLastPathComponent
            let match = (parent as NSString).lastPathComponent.wholeMatch(of: pattern)
            if match != nil { parent = (parent as NSString).deletingLastPathComponent }
            folder = parent
            disc = track.metadata.discNumber ?? match.flatMap { Int($0.2) } ?? 1
        }
    }

    /// Tracks are first gathered per album title and folder, so a compilation without an album
    /// artist tag stays whole and two unrelated "Greatest Hits" stay apart. Folders are then
    /// merged when they name the same album artist (or the same single artist).
    private static func albums(_ tracks: [Track]) -> [Album] {
        let pattern = /(?i)(cd|disc|disk)[ _-]*(\d+)/
        var perFolder: [[String]: [Placed]] = [:]
        for track in tracks {
            let album = key(track.metadata.album)
            let placed = Placed(track, pattern: pattern)
            perFolder[[album, album.isEmpty ? "" : placed.folder], default: []].append(placed)
        }

        var merged: [[String]: (artist: String?, compilation: Bool, tracks: [Placed])] = [:]
        for (folderKey, members) in perFolder {
            let album = folderKey[0]
            let tagged = members.lazy.compactMap(\.track.metadata.albumArtist).first
            let performers = Set(members.map { key($0.track.metadata.artist) })
            let single = performers.count == 1 ? members[0].track.metadata.artist : nil
            let artist = album.isEmpty ? nil : tagged ?? single
            let id = album.isEmpty ? ["", ""] : [album, artist.map(key) ?? "folder:" + folderKey[1]]
            // Appended in place: taking the entry out would copy its whole list every time.
            merged[id, default: (artist, !album.isEmpty && tagged == nil && performers.count > 1, [])]
                .tracks += members
        }

        return merged.map { id, entry in
            let sorted = entry.tracks.sorted(by: albumOrder).map(\.track)
            return Album(id: id.joined(separator: "\u{1F}"),
                         title: id[0].isEmpty ? nil : sorted[0].metadata.album,
                         artist: entry.artist, isCompilation: entry.compilation,
                         year: sorted.lazy.compactMap(\.metadata.year).first,
                         artwork: id[0].isEmpty ? nil : sorted.lazy.compactMap(\.artwork).first,
                         tracks: sorted)
        }
        .sorted { compare([$0.title, $0.artist, $0.id], [$1.title, $1.artist, $1.id]) }
    }

    private static func albumOrder(_ a: Placed, _ b: Placed) -> Bool {
        let left = (a.disc, a.track.metadata.trackNumber ?? .max)
        let right = (b.disc, b.track.metadata.trackNumber ?? .max)
        if left != right { return left < right }
        return a.path.localizedStandardCompare(b.path) == .orderedAscending
    }

    private static func groups(_ tracks: [Track], names: (Track) -> [String?]) -> [TrackGroup] {
        var groups: [String: (name: String?, tracks: [Track])] = [:]
        for track in tracks {
            var seen: Set<String> = []
            for name in names(track) where seen.insert(key(name)).inserted {
                let id = key(name)
                // Appended in place: thousands of untagged tracks share one group.
                groups[id, default: (id.isEmpty ? nil : name, [])].tracks.append(track)
            }
        }
        return groups.map { TrackGroup(id: $0.key, name: $0.value.name, tracks: $0.value.tracks) }
            .sorted { compare([$0.name], [$1.name]) }
    }

    /// Names in natural order; missing ones last.
    private static func compare(_ a: [String?], _ b: [String?]) -> Bool {
        for (x, y) in zip(a, b) where x != y {
            guard let x else { return false }
            guard let y else { return true }
            let order = x.localizedStandardCompare(y)
            if order != .orderedSame { return order == .orderedAscending }
        }
        return false
    }
}
