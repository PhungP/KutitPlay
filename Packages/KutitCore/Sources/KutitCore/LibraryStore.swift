import Foundation
import GRDB

/// A folder that contains music. `bookmark` is nil for the app's own Documents folder.
public struct LibraryRoot: Identifiable, Hashable, Sendable, Codable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "root"
    public var id: String
    public var name: String
    public var bookmark: Data?
    /// Set for a folder in the cloud.
    public var cloud: CloudFolder?
    /// Set for a folder of a media server.
    public var media: MediaFolder?

    public init(id: String = UUID().uuidString, name: String, bookmark: Data?, cloud: CloudFolder? = nil,
                media: MediaFolder? = nil) {
        self.media = media
        self.cloud = cloud
        self.id = id
        self.name = name
        self.bookmark = bookmark
    }
}

struct TrackRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "track"
    var rootID: String
    var path: String
    var id: String
    var size: Int64
    var modified: Double
    var readable: Bool
    var artwork: String?
    var title: String?
    var artist: String?
    var albumArtist: String?
    var album: String?
    var genre: String?
    var year: Int?
    var trackNumber: Int?
    var discNumber: Int?
    var duration: Double?
    var sampleRate: Double?
    var bitDepth: Int?
    var remoteID: String? = nil
    var remoteKey: String? = nil

    var metadata: TrackMetadata {
        var m = TrackMetadata()
        (m.title, m.artist, m.albumArtist, m.album, m.genre) = (title, artist, albumArtist, album, genre)
        (m.year, m.trackNumber, m.discNumber) = (year, trackNumber, discNumber)
        (m.duration, m.sampleRate, m.bitDepth) = (duration, sampleRate, bitDepth)
        return m
    }
}

/// The library index and the list of music folders.
public struct LibraryStore: Sendable {
    let database: DatabaseQueue

    /// A database that cannot be opened is set aside, never deleted.
    /// `recovered` tells the caller to inform the user.
    public static func open(at url: URL) throws -> (store: LibraryStore, recovered: Bool) {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            return (try LibraryStore(database: DatabaseQueue(path: url.path)), false)
        } catch let error as DatabaseError where [.SQLITE_CORRUPT, .SQLITE_NOTADB].contains(error.resultCode) {
            let aside = url.appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970))")
            try FileManager.default.moveItem(at: url, to: aside)
            return (try LibraryStore(database: DatabaseQueue(path: url.path)), true)
        }
    }

    init(database: DatabaseQueue) throws {
        self.database = database
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: "root") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("bookmark", .blob)
            }
            try db.create(table: "track") { t in
                t.column("rootID", .text).notNull().references("root", onDelete: .cascade)
                t.column("path", .text).notNull()
                t.column("id", .text).notNull()
                t.column("size", .integer).notNull()
                t.column("modified", .double).notNull()
                t.column("readable", .boolean).notNull()
                for name in ["artwork", "title", "artist", "albumArtist", "album", "genre"] {
                    t.column(name, .text)
                }
                for name in ["year", "trackNumber", "discNumber", "bitDepth"] { t.column(name, .integer) }
                t.column("duration", .double)
                t.column("sampleRate", .double)
                t.primaryKey(["rootID", "path"])
            }
        }
        migrator.registerMigration("v2-cloud") { db in
            try db.alter(table: "root") { $0.add(column: "cloud", .text) }
            try db.alter(table: "track") { t in
                t.add(column: "remoteID", .text)
                t.add(column: "remoteKey", .text)
            }
        }
        migrator.registerMigration("v3-media") { db in
            try db.alter(table: "root") { $0.add(column: "media", .text) }
            // Covers are kept larger now: have them read again.
            try db.execute(sql: "UPDATE track SET modified = -1 WHERE remoteID IS NULL AND artwork IS NOT NULL")
            try db.execute(sql: "UPDATE track SET sampleRate = NULL WHERE remoteID IS NOT NULL AND artwork IS NOT NULL")
        }
        // Covers the user picked. Kept apart, so that a rescan does not undo them.
        migrator.registerMigration("v4-cover") { db in
            try db.create(table: "cover") { t in
                t.column("rootID", .text).notNull().references("root", onDelete: .cascade)
                t.column("path", .text).notNull()
                t.column("artwork", .text).notNull()
                t.primaryKey(["rootID", "path"])
            }
        }
        try migrator.migrate(database)
    }

    public func roots() throws -> [LibraryRoot] {
        try database.read { try LibraryRoot.order(Column("name")).fetchAll($0) }
    }

    public func save(_ root: LibraryRoot) throws {
        // An upsert: replacing the row would cascade and drop its tracks.
        try database.write { try root.upsert($0) }
    }

    /// Removes the folder from the index. Files on disk are not touched.
    public func remove(rootID: String) throws {
        _ = try database.write { try LibraryRoot.deleteOne($0, key: rootID) }
    }

    /// Shows these tracks with `artwork`, or with their own picture again when nil.
    public func setCover(_ artwork: String?, for refs: [TrackRef]) throws {
        try database.write { db in
            for ref in refs {
                if let artwork {
                    try db.execute(sql: "INSERT OR REPLACE INTO cover (rootID, path, artwork) VALUES (?, ?, ?)",
                                   arguments: [ref.rootID, ref.path, artwork])
                } else {
                    try db.execute(sql: "DELETE FROM cover WHERE rootID = ? AND path = ?",
                                   arguments: [ref.rootID, ref.path])
                }
            }
        }
    }

    /// Tracks of the given folders, ordered by artist, album, disc and track number.
    public func tracks(in folders: [String: URL]) throws -> [Track] {
        let (records, covers) = try database.read { db in
            var covers: [TrackRef: String] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT rootID, path, artwork FROM cover") {
                covers[TrackRef(rootID: row["rootID"], path: row["path"])] = row["artwork"]
            }
            return (try TrackRecord.fetchAll(db), covers)
        }
        let tracks = records.compactMap { record -> Track? in
            guard let folder = folders[record.rootID], let id = UUID(uuidString: record.id) else { return nil }
            let url = record.remoteID.map {
                CloudTrackURL.make(base: folder, path: record.path, fileID: $0, resourceKey: record.remoteKey)
            } ?? folder.appending(path: record.path)
            return Track(id: id, url: url, metadata: record.metadata,
                         artwork: covers[TrackRef(rootID: record.rootID, path: record.path)] ?? record.artwork,
                         isReadable: record.readable,
                         ref: TrackRef(rootID: record.rootID, path: record.path))
        }
        return tracks.sorted(by: Self.ordering)
    }

    private static func ordering(_ a: Track, _ b: Track) -> Bool {
        for (x, y) in [(a.metadata.albumArtist ?? a.metadata.artist, b.metadata.albumArtist ?? b.metadata.artist),
                       (a.metadata.album, b.metadata.album)] {
            let order = (x ?? "").localizedStandardCompare(y ?? "")
            if order != .orderedSame { return order == .orderedAscending }
        }
        let left = (a.metadata.discNumber ?? 1, a.metadata.trackNumber ?? .max)
        let right = (b.metadata.discNumber ?? 1, b.metadata.trackNumber ?? .max)
        if left != right { return left < right }
        return a.url.path.localizedStandardCompare(b.url.path) == .orderedAscending
    }
}
