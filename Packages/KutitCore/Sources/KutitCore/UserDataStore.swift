import Foundation
import GRDB

public struct Playlist: Identifiable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var entries: [PlaylistEntry]
}

public struct PlaylistEntry: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let track: StoredTrack
}

public enum UserDataError: Error {
    /// Written by a newer version of the app.
    case newerSchema
}

/// Playlists, favourites and the saved queue. Unlike the library index this cannot be rebuilt,
/// so a database that cannot be read is left exactly as it is and the caller gets an error.
public struct UserDataStore: Sendable {
    private let database: DatabaseQueue

    public init(at url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        database = try DatabaseQueue(path: url.path)
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: "favorite") { t in
                t.column("rootID", .text).notNull()
                t.column("path", .text).notNull()
                t.column("folderName", .text).notNull()
                t.primaryKey(["rootID", "path"])
            }
            try db.create(table: "playlist") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("created", .double).notNull()
            }
            try db.create(table: "entry") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("playlistID", .text).notNull().indexed().references("playlist", onDelete: .cascade)
                t.column("position", .integer).notNull()
                t.column("rootID", .text).notNull()
                t.column("path", .text).notNull()
                t.column("folderName", .text).notNull()
            }
            try db.create(table: "state") { t in
                t.primaryKey("key", .text)
                t.column("value", .blob).notNull()
            }
        }
        if try database.read(migrator.hasBeenSuperseded) { throw UserDataError.newerSchema }
        try migrator.migrate(database)
    }

    private static func stored(_ row: Row) -> StoredTrack {
        StoredTrack(ref: TrackRef(rootID: row["rootID"], path: row["path"]), folderName: row["folderName"])
    }

    // MARK: Favourites

    public func favorites() throws -> [StoredTrack] {
        try database.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM favorite ORDER BY rowid").map(Self.stored)
        }
    }

    public func setFavorite(_ track: StoredTrack, _ on: Bool) throws {
        try database.write { db in
            // Match the folder name too, so a re-added folder can still be un-favourited.
            try db.execute(sql: "DELETE FROM favorite WHERE path = ? AND (rootID = ? OR folderName = ?)",
                           arguments: [track.ref.path, track.ref.rootID, track.folderName])
            if on {
                try db.execute(sql: "INSERT INTO favorite VALUES (?, ?, ?)",
                               arguments: [track.ref.rootID, track.ref.path, track.folderName])
            }
        }
    }

    // MARK: Playlists

    public func playlists() throws -> [Playlist] {
        try database.read { db in
            let entries = try Row.fetchAll(db, sql: "SELECT * FROM entry ORDER BY position, id")
            let grouped = Dictionary(grouping: entries) { $0["playlistID"] as String }
            return try Row.fetchAll(db, sql: "SELECT * FROM playlist ORDER BY created").map { row in
                let id: String = row["id"]
                return Playlist(id: id, name: row["name"], entries: (grouped[id] ?? []).map {
                    PlaylistEntry(id: $0["id"], track: Self.stored($0))
                })
            }
        }
    }

    @discardableResult
    public func createPlaylist(name: String) throws -> String {
        let id = UUID().uuidString
        try database.write { db in
            try db.execute(sql: "INSERT INTO playlist VALUES (?, ?, ?)",
                           arguments: [id, name, Date().timeIntervalSince1970])
        }
        return id
    }

    public func renamePlaylist(_ id: String, to name: String) throws {
        try database.write { try $0.execute(sql: "UPDATE playlist SET name = ? WHERE id = ?", arguments: [name, id]) }
    }

    public func deletePlaylist(_ id: String) throws {
        try database.write { try $0.execute(sql: "DELETE FROM playlist WHERE id = ?", arguments: [id]) }
    }

    public func append(_ tracks: [StoredTrack], to id: String) throws {
        try database.write { db in
            var position = try Int.fetchOne(db, sql: "SELECT MAX(position) FROM entry WHERE playlistID = ?",
                                            arguments: [id]) ?? -1
            for track in tracks {
                position += 1
                try db.execute(sql: """
                    INSERT INTO entry (playlistID, position, rootID, path, folderName) VALUES (?, ?, ?, ?, ?)
                    """, arguments: [id, position, track.ref.rootID, track.ref.path, track.folderName])
            }
        }
    }

    /// Makes the playlist consist of these existing entries, in this order. Others are removed.
    public func setEntries(_ entryIDs: [Int64], of id: String) throws {
        try database.write { db in
            let existing = try Int64.fetchAll(db, sql: "SELECT id FROM entry WHERE playlistID = ?", arguments: [id])
            for gone in Set(existing).subtracting(entryIDs) {
                try db.execute(sql: "DELETE FROM entry WHERE id = ?", arguments: [gone])
            }
            for (position, entry) in entryIDs.enumerated() {
                try db.execute(sql: "UPDATE entry SET position = ? WHERE id = ? AND playlistID = ?",
                               arguments: [position, entry, id])
            }
        }
    }

    // MARK: Queue

    public func save(_ queue: SavedQueue) throws {
        let data = try JSONEncoder().encode(queue)
        try database.write { db in
            try Self.put("queue", data, db)
            try Self.put("seconds", Data(String(queue.seconds).utf8), db)
        }
    }

    /// Cheap update while playing; the queue itself may hold thousands of tracks.
    public func savePosition(_ seconds: Double) throws {
        try database.write { try Self.put("seconds", Data(String(seconds).utf8), $0) }
    }

    /// An unreadable saved queue is copied aside before anything can replace it.
    public func savedQueue() throws -> SavedQueue? {
        guard let data = try database.read({
            try Data.fetchOne($0, sql: "SELECT value FROM state WHERE key = 'queue'")
        }) else { return nil }
        do {
            var queue = try JSONDecoder().decode(SavedQueue.self, from: data)
            let position = try database.read {
                try Data.fetchOne($0, sql: "SELECT value FROM state WHERE key = 'seconds'")
            }
            queue.seconds = position.flatMap { Double(String(decoding: $0, as: UTF8.self)) } ?? queue.seconds
            return queue
        } catch {
            try database.write { try Self.put("queue.unreadable", data, $0) }
            throw error
        }
    }

    private static func put(_ key: String, _ value: Data, _ db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO state VALUES (?, ?)", arguments: [key, value])
    }
}
