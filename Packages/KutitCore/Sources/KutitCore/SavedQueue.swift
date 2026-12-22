/// A track as remembered in user data. The folder name lets a folder that was removed and
/// added again (which gets a new id) be recognised.
public struct StoredTrack: Hashable, Sendable, Codable {
    public let ref: TrackRef
    public let folderName: String

    public init(ref: TrackRef, folderName: String) {
        self.ref = ref
        self.folderName = folderName
    }
}

/// Finds remembered tracks in the current library.
public struct TrackResolver: Sendable {
    private var byRef: [TrackRef: Track] = [:]
    private var byName: [StoredTrack: [Track]] = [:]
    private let folderNames: [String: String]

    public init(tracks: [Track] = [], folderNames: [String: String] = [:]) {
        self.folderNames = folderNames
        for track in tracks {
            byRef[track.ref] = track
            byName[StoredTrack(ref: TrackRef(rootID: "", path: track.ref.path),
                               folderName: folderNames[track.ref.rootID] ?? ""), default: []].append(track)
        }
    }

    public func stored(_ track: Track) -> StoredTrack {
        StoredTrack(ref: track.ref, folderName: folderNames[track.ref.rootID] ?? "")
    }

    /// Falls back to folder name and path only when that is unambiguous.
    public func track(_ stored: StoredTrack) -> Track? {
        if let exact = byRef[stored.ref] { return exact }
        let matches = byName[StoredTrack(ref: TrackRef(rootID: "", path: stored.ref.path),
                                         folderName: stored.folderName)]
        return matches?.count == 1 ? matches?.first : nil
    }
}

public struct SavedQueue: Sendable, Codable, Equatable {
    public var tracks: [StoredTrack]
    public var playOrder: [Int]
    public var playPosition: Int
    public var isShuffled: Bool
    public var repeatMode: RepeatMode
    public var seconds: Double

    public init(_ queue: PlaybackQueue, seconds: Double, resolver: TrackResolver) {
        tracks = queue.tracks.map(resolver.stored)
        playOrder = queue.playOrder
        playPosition = queue.playPosition
        isShuffled = queue.isShuffled
        repeatMode = queue.repeatMode
        self.seconds = seconds
    }

    /// Tracks that no longer exist are dropped. `complete` is false when that happened.
    /// If the current track is gone, the next surviving one is selected, from its start.
    public func restore(_ resolver: TrackResolver) -> (queue: PlaybackQueue, seconds: Double, complete: Bool)? {
        var newIndex: [Int: Int] = [:]
        var found: [Track] = []
        for (index, stored) in tracks.enumerated() {
            guard let track = resolver.track(stored) else { continue }
            newIndex[index] = found.count
            found.append(track)
        }
        guard !found.isEmpty else { return nil }

        var order: [Int] = []
        var position: Int?
        var keptCurrent = false
        for (place, old) in playOrder.enumerated() {
            guard let index = newIndex[old] else { continue }
            if position == nil && place >= playPosition {
                position = order.count
                keptCurrent = place == playPosition
            }
            order.append(index)
        }
        let queue = PlaybackQueue(tracks: found, playOrder: order, playPosition: position ?? 0,
                                  isShuffled: isShuffled, repeatMode: repeatMode)
        return (queue, keptCurrent ? seconds : 0, found.count == tracks.count)
    }
}
