import Foundation
import GRDB

/// A cloud folder that was added to the library.
public struct CloudFolder: Codable, Hashable, Sendable {
    public let provider: CloudProvider
    public let folderID: String
    public let resourceKey: String?

    public init(provider: CloudProvider, folderID: String, resourceKey: String? = nil) {
        self.provider = provider
        self.folderID = folderID
        self.resourceKey = resourceKey
    }

    var item: CloudItem { CloudItem(id: folderID, name: "", isFolder: true, resourceKey: resourceKey) }
}

/// Library tracks in the cloud have a `kpcloud` address that still works after a relaunch.
/// The path keeps the folder layout, which album grouping relies on.
public enum CloudTrackURL {
    public static let scheme = "kpcloud"

    public static func base(_ provider: CloudProvider, rootID: String) -> URL {
        URL(string: "\(scheme)://\(provider.rawValue)/\(rootID)")!
    }

    static func make(base: URL, path: String, fileID: String, resourceKey: String?) -> URL {
        var items = [URLQueryItem(name: "id", value: fileID)]
        if let resourceKey { items.append(URLQueryItem(name: "rk", value: resourceKey)) }
        return base.appending(path: path).appending(queryItems: items)
    }

    /// Nil for anything that is not a library track in the cloud.
    public static func parse(_ url: URL) -> (provider: CloudProvider, item: CloudItem)? {
        guard url.scheme == scheme, let provider = url.host().flatMap(CloudProvider.init(rawValue:)),
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let id = items.first(where: { $0.name == "id" })?.value else { return nil }
        return (provider, CloudItem(id: id, name: url.lastPathComponent, isFolder: false,
                                    resourceKey: items.first { $0.name == "rk" }?.value))
    }
}

/// Indexes a cloud folder lazily: scanning only lists it, and the tags and embedded cover of a
/// file are read when the app asks for that track.
public struct CloudScanner: Sendable {
    /// What the scanner needs from the network.
    public struct Access: Sendable {
        let list: @Sendable (CloudItem) async throws -> [CloudItem]
        /// Random access to one file, for reading its tags.
        let reader: @Sendable (CloudItem) async throws -> MetadataReader.Bytes
        /// A whole small file, for folder covers.
        let data: @Sendable (CloudItem) async throws -> Data

        public init(list: @escaping @Sendable (CloudItem) async throws -> [CloudItem],
                    reader: @escaping @Sendable (CloudItem) async throws -> MetadataReader.Bytes,
                    data: @escaping @Sendable (CloudItem) async throws -> Data) {
            self.list = list
            self.reader = reader
            self.data = data
        }
    }

    private static let coverNames = ["cover.jpg", "cover.png", "folder.jpg", "folder.png", "front.jpg"]

    private let store: LibraryStore
    private let artwork: ArtworkStore
    private let access: Access

    public init(store: LibraryStore, artwork: ArtworkStore, access: Access) {
        self.store = store
        self.artwork = artwork
        self.access = access
    }

    private struct File {
        let path: String
        let item: CloudItem
        let cover: CloudItem?
    }

    public func scan(rootID: String, folder: CloudFolder,
                     progress: @Sendable (_ done: Int, _ total: Int) -> Void = { _, _ in }) async throws -> ScanResult {
        // An error listing the folder itself throws here, before anything is removed.
        let (files, unread) = try await list(folder.item)
        let known = try await store.database.read { db in
            try TrackRecord.filter(Column("rootID") == rootID).fetchAll(db)
        }
        var existing = Dictionary(uniqueKeysWithValues: known.map { ($0.path, $0) })

        var result = ScanResult()
        var covers: [String: String?] = [:]
        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let item = file.item
            let old = existing.removeValue(forKey: file.path)
            let size = item.size ?? 0, modified = item.modified?.timeIntervalSince1970 ?? 0
            if let old, old.remoteID == item.id, old.size == size, old.modified == modified { continue }

            var cover: String?
            if let image = file.cover {
                if covers[image.id] == nil {
                    covers[image.id] = .some((try? await access.data(image)).flatMap(artwork.save))
                }
                cover = covers[image.id] ?? nil
            }
            // No sample rate marks a record whose tags have not been read. The folder stands in
            // for the album until then.
            let parent = (file.path as NSString).deletingLastPathComponent
            let record = TrackRecord(
                rootID: rootID, path: file.path, id: old?.id ?? UUID().uuidString, size: size,
                modified: modified, readable: true, artwork: cover, title: nil, artist: nil, albumArtist: nil,
                album: parent.isEmpty ? nil : (parent as NSString).lastPathComponent, genre: nil, year: nil,
                trackNumber: nil, discNumber: nil, duration: nil, sampleRate: nil, bitDepth: nil,
                remoteID: item.id, remoteKey: item.resourceKey)
            try await store.database.write { try record.upsert($0) }
            if old == nil { result.added += 1 } else { result.updated += 1 }
            progress(index + 1, files.count)
        }

        // Only a whole walk shows that something is gone.
        result.unreadFolders = unread
        guard unread == 0 else { return result }
        let gone = Array(existing.keys)
        result.removed = gone.count
        try await store.database.write { db in
            for path in gone {
                try TrackRecord.filter(Column("rootID") == rootID && Column("path") == path).deleteAll(db)
            }
        }
        return result
    }

    /// Reads the tags of a track that has none yet. False when there was nothing to do or the
    /// file could not be read; it can then be asked for again.
    public func readTags(rootID: String, path: String) async -> Bool {
        let found = try? await store.database.read { db in
            try TrackRecord.filter(Column("rootID") == rootID && Column("path") == path).fetchOne(db)
        }
        guard var record = found, record.sampleRate == nil, let id = record.remoteID else { return false }
        let item = CloudItem(id: id, name: (path as NSString).lastPathComponent, isFolder: false,
                             size: record.size, resourceKey: record.remoteKey)
        guard let bytes = try? await access.reader(item) else { return false }
        let read = await MetadataReader.read(bytes, fileExtension: (path as NSString).pathExtension)
        guard read.isReadable else { return false }
        let m = read.metadata
        (record.title, record.artist, record.albumArtist) = (m.title, m.artist, m.albumArtist)
        record.album = m.album ?? record.album
        (record.genre, record.year, record.trackNumber, record.discNumber) =
            (m.genre, m.year, m.trackNumber, m.discNumber)
        (record.duration, record.sampleRate, record.bitDepth) = (m.duration, m.sampleRate, m.bitDepth)
        record.artwork = read.picture.flatMap(artwork.save) ?? record.artwork
        let updated = record
        return (try? await store.database.write { try updated.update($0) }) != nil
    }

    private func list(_ top: CloudItem) async throws -> (files: [File], unread: Int) {
        var waiting: [(folder: CloudItem, path: String)] = [(top, "")]
        var visited: Set<String> = []
        var files: [String: File] = [:]
        var unread = 0
        while !waiting.isEmpty {
            try Task.checkCancellation()
            let (folder, path) = waiting.removeFirst()
            guard visited.insert(folder.id).inserted else { continue }
            let children: [CloudItem]
            do {
                children = try await access.list(folder)
            } catch {
                // One folder that cannot be opened, common among shared ones, must not lose the rest.
                if folder.id == top.id || error is CancellationError { throw error }
                unread += 1
                continue
            }
            let cover = children.first { !$0.isFolder && Self.coverNames.contains($0.name.lowercased()) }
            for child in children {
                let name = child.fileName
                guard !name.isEmpty else { continue }
                var childPath = path.isEmpty ? name : "\(path)/\(name)"
                if child.isFolder {
                    waiting.append((child, childPath))
                } else if LibraryScanner.audioExtensions.contains((name as NSString).pathExtension.lowercased()) {
                    // Drive allows two files of one name in a folder.
                    if files[childPath] != nil {
                        childPath = (path.isEmpty ? "" : "\(path)/") + "\(child.id.suffix(6)) \(name)"
                    }
                    files[childPath] = File(path: childPath, item: child, cover: cover)
                }
            }
        }
        return (files.values.sorted { $0.path < $1.path }, unread)
    }
}
