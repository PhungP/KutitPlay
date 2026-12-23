import Foundation
import GRDB

/// A media server's folder that was added to the library.
public struct MediaFolder: Codable, Hashable, Sendable {
    public let control: URL
    public let folderID: String

    public init(control: URL, folderID: String) {
        self.control = control
        self.folderID = folderID
    }
}

/// Library tracks of media servers carry the server's own address for the file.
public enum MediaTrackURL {
    private static let host = "upnp"

    public static func base(rootID: String) -> URL {
        URL(string: "\(CloudTrackURL.scheme)://\(host)/\(rootID)")!
    }

    /// Nil for anything that is not a library track of a media server.
    public static func resource(_ url: URL) -> URL? {
        guard url.scheme == CloudTrackURL.scheme, url.host() == host,
              let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "id" })?.value,
              let resource = URL(string: text), UPnP.isWeb(resource) else { return nil }
        return resource
    }
}

/// Indexes a server folder from what the server says about its songs; no audio is read.
public struct MediaScanner: Sendable {
    /// What the scanner needs from the network.
    public struct Access: Sendable {
        /// Everything directly inside a folder.
        let list: @Sendable (String) async throws -> [MediaItem]
        /// A cover image.
        let data: @Sendable (URL) async throws -> Data

        public init(list: @escaping @Sendable (String) async throws -> [MediaItem],
                    data: @escaping @Sendable (URL) async throws -> Data) {
            self.list = list
            self.data = data
        }
    }

    /// Servers show the same songs under many virtual folders, so a walk needs an end.
    private static let folderLimit = 3000
    static let songLimit = 10_000

    private let store: LibraryStore
    private let artwork: ArtworkStore
    private let access: Access

    public init(store: LibraryStore, artwork: ArtworkStore, access: Access) {
        self.store = store
        self.artwork = artwork
        self.access = access
    }

    public func scan(rootID: String, folder: MediaFolder,
                     progress: @Sendable (_ done: Int, _ total: Int) -> Void = { _, _ in }) async throws -> ScanResult {
        // A listing error throws here, before anything is removed.
        let (songs, complete) = try await list(folder.folderID)
        let known = try await store.database.read { db in
            try TrackRecord.filter(Column("rootID") == rootID).fetchAll(db)
        }
        var existing = Dictionary(uniqueKeysWithValues: known.map { ($0.path, $0) })

        var result = ScanResult()
        var covers: [URL: String?] = [:]
        for (index, song) in songs.enumerated() {
            try Task.checkCancellation()
            let (path, item) = song
            guard let url = item.url else { continue }
            let old = existing.removeValue(forKey: path)
            var cover: String?
            if let image = item.artwork {
                if covers[image] == nil {
                    covers[image] = .some((try? await access.data(image)).flatMap(artwork.save))
                }
                cover = covers[image] ?? nil
            }
            let record = TrackRecord(
                rootID: rootID, path: path, id: old?.id ?? UUID().uuidString, size: 0, modified: 0,
                readable: true, artwork: cover, title: item.title, artist: item.artist, albumArtist: nil,
                album: item.album, genre: nil, year: nil, trackNumber: item.trackNumber, discNumber: nil,
                duration: item.duration, sampleRate: nil, bitDepth: nil, remoteID: url.absoluteString)
            if let old, old.remoteID == record.remoteID, old.title == record.title, old.artist == record.artist,
               old.album == record.album, old.artwork == record.artwork { continue }
            try await store.database.write { try record.upsert($0) }
            if old == nil { result.added += 1 } else { result.updated += 1 }
            progress(index + 1, songs.count)
        }

        // Only a whole walk shows that something is gone.
        guard complete else { return result }
        let gone = Array(existing.keys)
        result.removed = gone.count
        try await store.database.write { db in
            for path in gone {
                try TrackRecord.filter(Column("rootID") == rootID && Column("path") == path).deleteAll(db)
            }
        }
        return result
    }

    private func list(_ top: String) async throws -> (songs: [(String, MediaItem)], complete: Bool) {
        var waiting = [(id: top, path: "")]
        var visited: Set<String> = []
        var resources: Set<URL> = []
        var paths: Set<String> = []
        var songs: [(String, MediaItem)] = []
        var next = 0
        while next < waiting.count {
            try Task.checkCancellation()
            guard visited.count < Self.folderLimit, songs.count < Self.songLimit else { return (songs, false) }
            let (id, path) = waiting[next]
            next += 1
            guard visited.insert(id).inserted else { continue }
            for item in try await access.list(id) {
                let name = item.title.replacingOccurrences(of: "/", with: "-")
                let inside = path.isEmpty ? name : "\(path)/\(name)"
                if item.isFolder {
                    waiting.append((item.id, inside))
                } else if let url = item.url, resources.insert(url).inserted {
                    var file = "\(inside).\(item.fileExtension)"
                    if !paths.insert(file).inserted {
                        file = "\(inside) \(resources.count).\(item.fileExtension)"
                        paths.insert(file)
                    }
                    songs.append((file, item))
                }
            }
        }
        return (songs, true)
    }
}
