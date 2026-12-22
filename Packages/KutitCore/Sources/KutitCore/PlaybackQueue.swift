public enum RepeatMode: String, Sendable, CaseIterable, Codable {
    case off, all, one
}

/// Play order over a list of tracks. Value type, no I/O.
public struct PlaybackQueue: Sendable {
    public private(set) var tracks: [Track] = []
    public var repeatMode: RepeatMode = .off
    public private(set) var isShuffled = false
    private var order: [Int] = []
    private var position = 0

    public init() {}

    public var current: Track? {
        order.indices.contains(position) ? tracks[order[position]] : nil
    }

    /// Indices into `tracks`, in play order.
    public var playOrder: [Int] { order }
    public var playPosition: Int { position }

    /// Rebuilds a saved queue. Inconsistent input falls back to the plain track order.
    public init(tracks: [Track], playOrder: [Int], playPosition: Int, isShuffled: Bool, repeatMode: RepeatMode) {
        self.tracks = tracks
        order = playOrder.sorted() == Array(tracks.indices) ? playOrder : Array(tracks.indices)
        position = order.indices.contains(playPosition) ? playPosition : 0
        self.isShuffled = isShuffled
        self.repeatMode = repeatMode
    }

    /// Tracks in the order they will play.
    public var ordered: [Track] { order.map { tracks[$0] } }

    /// What plays when the current track ends by itself.
    public var following: Track? {
        var copy = self
        return copy.advance(automatic: true)
    }

    /// Selects an item of `ordered`.
    @discardableResult
    public mutating func jump(to playPosition: Int) -> Track? {
        guard order.indices.contains(playPosition) else { return nil }
        position = playPosition
        return current
    }

    public mutating func replace(with tracks: [Track], startingAt index: Int = 0) {
        self.tracks = tracks
        order = Array(tracks.indices)
        position = tracks.indices.contains(index) ? index : 0
        if isShuffled { shuffle() }
    }

    public mutating func setShuffled(_ on: Bool) {
        var generator = SystemRandomNumberGenerator()
        setShuffled(on, using: &generator)
    }

    public mutating func setShuffled(_ on: Bool, using generator: inout some RandomNumberGenerator) {
        guard on != isShuffled else { return }
        isShuffled = on
        guard !order.isEmpty else { return }
        if on {
            shuffle(using: &generator)
        } else {
            let playing = order[position]
            order = Array(tracks.indices)
            position = playing
        }
    }

    /// Moves to the following track. `automatic` is true when a track ended by itself,
    /// which is the only case where repeat-one replays. Returns nil at the end of the queue.
    @discardableResult
    public mutating func advance(automatic: Bool) -> Track? {
        guard !order.isEmpty else { return nil }
        if automatic && repeatMode == .one { return current }
        if position + 1 < order.count {
            position += 1
        } else if repeatMode == .off {
            return nil
        } else {
            position = 0
        }
        return current
    }

    @discardableResult
    public mutating func goBack() -> Track? {
        guard !order.isEmpty else { return nil }
        if position > 0 {
            position -= 1
        } else if repeatMode != .off {
            position = order.count - 1
        }
        return current
    }

    private mutating func shuffle() {
        var generator = SystemRandomNumberGenerator()
        shuffle(using: &generator)
    }

    /// Keeps the current track first so turning shuffle on never interrupts it.
    private mutating func shuffle(using generator: inout some RandomNumberGenerator) {
        guard order.indices.contains(position) else { return }
        let playing = order.remove(at: position)
        order.shuffle(using: &generator)
        order.insert(playing, at: 0)
        position = 0
    }
}
