import Foundation
import GRDB

public struct ScanResult: Sendable, Equatable {
    /// Folders of a cloud scan that could not be opened.
    public var unreadFolders = 0
    public var added = 0
    public var updated = 0
    public var removed = 0
    public var unreadable = 0
}

public enum ScanError: Error {
    /// The folder could not be listed completely; nothing was removed.
    case folderUnavailable
}

/// Incremental: a file is read again only when its size or modification date changed.
public struct LibraryScanner: Sendable {
    public static let audioExtensions: Set<String> = ["wav", "aif", "aiff", "m4a", "flac", "mp3", "aac"]
    private static let coverNames = ["cover.jpg", "cover.png", "folder.jpg", "folder.png", "front.jpg"]
    private static let batchSize = 200

    private let store: LibraryStore
    private let artwork: ArtworkStore

    private let read: @Sendable (URL) async -> MetadataReader.Result
    private let readTimeout: TimeInterval

    public init(store: LibraryStore, artwork: ArtworkStore, readTimeout: TimeInterval = 20,
                read: @escaping @Sendable (URL) async -> MetadataReader.Result = { await MetadataReader.read($0) }) {
        self.store = store
        self.artwork = artwork
        self.readTimeout = readTimeout
        self.read = read
    }

    /// Nil when the file does not answer in time: an app that provides it can leave a read hanging,
    /// and one such file must not stop the rest of the folder.
    private func readInTime(_ url: URL) async -> MetadataReader.Result? {
        await withCheckedContinuation { continuation in
            let once = Once<MetadataReader.Result?>(continuation)
            let read = read
            Task.detached { once.resume(await read(url)) }
            DispatchQueue.global().asyncAfter(deadline: .now() + readTimeout) { once.resume(nil) }
        }
    }

    private struct File {
        let path: String
        let url: URL
        let size: Int64
        let modified: Double
        let isDownloaded: Bool
    }

    public func scan(rootID: String, folder: URL,
                     progress: @Sendable (_ done: Int, _ total: Int) -> Void = { _, _ in }) async throws -> ScanResult {
        let files = try Self.list(folder)
        let known = try await store.database.read { db in
            try TrackRecord.filter(Column("rootID") == rootID).fetchAll(db)
        }
        var existing = Dictionary(uniqueKeysWithValues: known.map { ($0.path, $0) })

        var result = ScanResult()
        var batch: [TrackRecord] = []
        var covers: [URL: String?] = [:]
        var written = ContinuousClock.now
        var reported = ContinuousClock.now
        progress(0, files.count)
        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            // What has been read shows up while a slow folder is still going.
            if batch.count >= Self.batchSize || (!batch.isEmpty && written.duration(to: .now) > .seconds(3)) {
                try await write(batch)
                batch.removeAll()
                written = .now
                progress(index, files.count)
                reported = .now
            } else if reported.duration(to: .now) > .seconds(1) {
                progress(index, files.count)
                reported = .now
            }
            let old = existing.removeValue(forKey: file.path)
            if let old, old.size == file.size, old.modified == file.modified,
               // Listed before it was downloaded: read it now that it is here.
               !(old.readable && old.sampleRate == nil && file.isDownloaded) { continue }

            let answer = file.isDownloaded ? await readInTime(file.url) : nil
            // Reading would download it, or it did not answer. The folder stands in for the album
            // until it can be read.
            guard let read = answer else {
                if let old, old.sampleRate != nil { continue }
                let parent = (file.path as NSString).deletingLastPathComponent
                batch.append(TrackRecord(
                    rootID: rootID, path: file.path, id: old?.id ?? UUID().uuidString, size: file.size,
                    modified: file.modified, readable: true, artwork: nil, title: nil, artist: nil,
                    albumArtist: nil, album: parent.isEmpty ? nil : (parent as NSString).lastPathComponent,
                    genre: nil, year: nil, trackNumber: nil, discNumber: nil, duration: nil, sampleRate: nil,
                    bitDepth: nil))
                if old == nil { result.added += 1 } else { result.updated += 1 }
                continue
            }

            var cover = read.picture.flatMap(artwork.save)
            if cover == nil && read.isReadable {
                let parent = file.url.deletingLastPathComponent()
                if covers[parent] == nil { covers[parent] = .some(folderCover(parent)) }
                cover = covers[parent] ?? nil
            }
            let m = read.metadata
            batch.append(TrackRecord(
                rootID: rootID, path: file.path, id: old?.id ?? UUID().uuidString, size: file.size,
                modified: file.modified, readable: read.isReadable, artwork: cover, title: m.title,
                artist: m.artist, albumArtist: m.albumArtist, album: m.album, genre: m.genre, year: m.year,
                trackNumber: m.trackNumber, discNumber: m.discNumber, duration: m.duration,
                sampleRate: m.sampleRate, bitDepth: m.bitDepth))
            if old == nil { result.added += 1 } else { result.updated += 1 }
            if !read.isReadable { result.unreadable += 1 }
        }
        try await write(batch)

        // Only reached after a complete listing, so these files are really gone.
        let gone = Array(existing.keys)
        result.removed = gone.count
        try await store.database.write { db in
            for path in gone {
                try TrackRecord.filter(Column("rootID") == rootID && Column("path") == path).deleteAll(db)
            }
        }
        progress(files.count, files.count)
        return result
    }

    private func write(_ records: [TrackRecord]) async throws {
        try await store.database.write { db in
            for record in records { try record.upsert(db) }
        }
    }

    private func folderCover(_ folder: URL) -> String? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        guard let name = names.first(where: { Self.coverNames.contains($0.lowercased()) }),
              FileAccess.isDownloaded(folder.appending(path: name)),
              let data = try? Data(contentsOf: folder.appending(path: name)) else { return nil }
        return artwork.save(data)
    }

    private static func list(_ folder: URL) throws -> [File] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        var failed = false
        // The plain path enumerator yields paths relative to the folder, whatever symlinks lead to it.
        guard (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil,
              let walker = FileManager.default.enumerator(atPath: folder.path) else {
            throw ScanError.folderUnavailable
        }
        var files: [File] = []
        while let path = walker.nextObject() as? String {
            var path = path
            var name = (path as NSString).lastPathComponent
            // ".song.flac.icloud" stands for "song.flac".
            if name.hasPrefix(".") && name.hasSuffix(".icloud") {
                name = String(name.dropFirst().dropLast(".icloud".count))
                path = ((path as NSString).deletingLastPathComponent as NSString).appendingPathComponent(name)
            }
            if name.hasPrefix(".") {
                if walker.fileAttributes?[.type] as? FileAttributeType == .typeDirectory { walker.skipDescendants() }
                continue
            }
            let url = folder.appending(path: path)
            if walker.fileAttributes?[.type] as? FileAttributeType == .typeDirectory {
                // An unreadable subfolder must not look like deleted files.
                if (try? FileManager.default.contentsOfDirectory(atPath: url.path)) == nil { failed = true }
                continue
            }
            guard audioExtensions.contains(url.pathExtension.lowercased()) else { continue }
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isRegularFile == true {
                files.append(File(path: path, url: url, size: Int64(values?.fileSize ?? 0),
                                  modified: values?.contentModificationDate?.timeIntervalSince1970 ?? 0,
                                  isDownloaded: FileAccess.isDownloaded(url)))
            } else if FileManager.default.fileExists(atPath: FileAccess.placeholder(url).path) {
                files.append(File(path: path, url: url, size: 0, modified: 0, isDownloaded: false))
            }
        }
        if failed { throw ScanError.folderUnavailable }
        return files.sorted { $0.path < $1.path }
    }
}
