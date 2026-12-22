import Foundation

/// Tags and technical facts read from a file. Missing values stay nil.
public struct TrackMetadata: Hashable, Sendable {
    public var title: String?
    public var artist: String?
    public var albumArtist: String?
    public var album: String?
    public var genre: String?
    public var year: Int?
    public var trackNumber: Int?
    public var discNumber: Int?
    public var duration: Double?
    public var sampleRate: Double?
    public var bitDepth: Int?

    public init() {}
}

/// Where a file is, independent of the app container path. Survives a rescan.
public struct TrackRef: Hashable, Sendable, Codable {
    public let rootID: String
    public let path: String

    public init(rootID: String, path: String) {
        self.rootID = rootID
        self.path = path
    }
}

public struct Track: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let url: URL
    public let ref: TrackRef
    public var metadata: TrackMetadata
    /// File name of the cached cover, if any.
    public var artwork: String?
    public var isReadable: Bool

    public init(id: UUID = UUID(), url: URL, metadata: TrackMetadata = TrackMetadata(),
                artwork: String? = nil, isReadable: Bool = true, ref: TrackRef? = nil) {
        self.ref = ref ?? TrackRef(rootID: "", path: url.path)
        self.id = id
        self.url = url
        self.metadata = metadata
        self.artwork = artwork
        self.isReadable = isReadable
    }

    public var title: String { metadata.title ?? url.deletingPathExtension().lastPathComponent }
}
