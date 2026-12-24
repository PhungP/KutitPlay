import Foundation

/// A UPnP/DLNA speaker or streamer on the local network.
public struct MediaRenderer: Identifiable, Hashable, Sendable, Codable {
    public let name: String
    /// Its AVTransport control address.
    public let control: URL

    /// Its RenderingControl address; nil when its volume cannot be set from here.
    public let rendering: URL?

    public init(name: String, control: URL, rendering: URL? = nil) {
        self.name = name
        self.control = control
        self.rendering = rendering
    }

    public var id: URL { control }
}

/// A song as handed to a speaker, which fetches the file itself.
public struct RendererSong: Hashable, Sendable, Codable {
    public let url: URL
    public let title: String
    public let artist: String?
    public let fileExtension: String
    public let duration: Double?

    public init(url: URL, title: String, artist: String?, fileExtension: String, duration: Double?) {
        self.url = url
        self.title = title
        self.artist = artist
        self.fileExtension = fileExtension
        self.duration = duration
    }
}

/// AVTransport: the part of UPnP that tells a speaker what to play.
/// Volume stays wherever the speaker has it until the user moves it from here.
public enum AVTransport {
    private static let service = "urn:schemas-upnp-org:service:AVTransport:1"

    private static let rendering = "urn:schemas-upnp-org:service:RenderingControl:1"

    /// Nil when the device cannot be told what to play.
    public static func renderer(description: Data, at location: URL) -> MediaRenderer? {
        guard let root = XMLTree.parse(description) else { return nil }
        let base = root.text("URLBase").flatMap { URL(string: $0) } ?? location
        func control(_ kind: String) -> URL? {
            guard let service = root.all("service").first(where: {
                      $0.text("serviceType")?.contains(":service:\(kind):") == true
                  }),
                  let path = service.text("controlURL"),
                  let url = URL(string: path, relativeTo: base)?.absoluteURL,
                  UPnP.isWeb(url), url.host() == location.host() else { return nil }
            return url
        }
        guard let transport = control("AVTransport") else { return nil }
        let name = root.all("device").first?.text("friendlyName")
        return MediaRenderer(name: name ?? location.host() ?? "", control: transport,
                             rendering: control("RenderingControl"))
    }

    /// Nil when the speaker offers no volume control.
    static func volume(_ renderer: MediaRenderer, _ action: String, _ arguments: String = "") -> URLRequest? {
        renderer.rendering.map {
            soap($0, rendering, action, "<Channel>Master</Channel>" + arguments)
        }
    }

    static func request(_ renderer: MediaRenderer, _ action: String, _ arguments: String = "") -> URLRequest {
        soap(renderer.control, service, action, arguments)
    }

    private static func soap(_ url: URL, _ service: String, _ action: String, _ arguments: String) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.httpMethod = "POST"
        request.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        request.setValue("\"\(service)#\(action)\"", forHTTPHeaderField: "SOAPACTION")
        request.httpBody = Data("""
            <?xml version="1.0" encoding="utf-8"?>
            <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" \
            s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>
            <u:\(action) xmlns:u="\(service)"><InstanceID>0</InstanceID>\(arguments)</u:\(action)>
            </s:Body></s:Envelope>
            """.utf8)
        return request
    }

    static func setSong(_ renderer: MediaRenderer, _ song: RendererSong) -> URLRequest {
        request(renderer, "SetAVTransportURI", arguments(song, "Current"))
    }

    /// The song to go on to by itself, so that it does not wait for the app. Not every speaker can.
    static func setNext(_ renderer: MediaRenderer, _ song: RendererSong) -> URLRequest {
        request(renderer, "SetNextAVTransportURI", arguments(song, "Next"))
    }

    /// What a speaker is told a file is.
    public static func mimeType(_ fileExtension: String) -> String {
        let mimes = ["flac": "audio/flac", "wav": "audio/wav", "aif": "audio/aiff", "aiff": "audio/aiff",
                     "mp3": "audio/mpeg", "m4a": "audio/mp4", "aac": "audio/aac"]
        return mimes[fileExtension.lowercased()] ?? "application/octet-stream"
    }

    private static func arguments(_ song: RendererSong, _ prefix: String) -> String {
        let mime = mimeType(song.fileExtension)
        let artist = song.artist.map { "<upnp:artist>\(UPnP.escaped($0))</upnp:artist>" } ?? ""
        let didl = """
            <DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" \
            xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">\
            <item id="0" parentID="-1" restricted="1"><dc:title>\(UPnP.escaped(song.title))</dc:title>\(artist)\
            <upnp:class>object.item.audioItem.musicTrack</upnp:class>\
            <res protocolInfo="http-get:*:\(mime):*">\(UPnP.escaped(song.url.absoluteString))</res></item></DIDL-Lite>
            """
        return "<\(prefix)URI>\(UPnP.escaped(song.url.absoluteString))</\(prefix)URI>"
            + "<\(prefix)URIMetaData>\(UPnP.escaped(didl))</\(prefix)URIMetaData>"
    }
}

/// Plays a list on one speaker. The speaker is asked now and then what it is doing (`refresh`),
/// and is given the song after the current one in advance; one that cannot take it is sent the next
/// song when one has played to its end.
public actor SpeakerSession {
    public struct Status: Equatable, Sendable {
        public var index = 0
        public var isPlaying = false
        public var position = 0.0
        public var duration = 0.0
        /// 0 to 100 as the speaker reports it; nil until it has.
        public var volume: Int?
        public var problem: Problem?

        public init(index: Int = 0, isPlaying: Bool = false, duration: Double = 0) {
            (self.index, self.isPlaying, self.duration) = (index, isPlaying, duration)
        }
    }

    public enum Problem: Equatable, Sendable {
        case unreachable, refused, takenOver
    }

    public typealias Send = @Sendable (URLRequest) async throws -> Data

    public let renderer: MediaRenderer
    public let songs: [RendererSong]
    public private(set) var status = Status()
    private let send: Send
    /// Goes up with every command, so that an answer to an older question is dropped.
    private var generation = 0
    /// The speaker has said it is playing the current song.
    private var started = false
    private var waiting = 0
    private var failures = 0
    private var volumeGeneration = 0
    /// The song the speaker has accepted to go on to by itself.
    private var queued: Int?
    /// The speaker was taken up again and has not yet been told what follows.
    private var needsNext = false

    public init(renderer: MediaRenderer, songs: [RendererSong], send: @escaping Send) {
        self.renderer = renderer
        self.songs = songs
        self.send = send
    }

    public func play(at index: Int) async {
        guard songs.indices.contains(index) else { return }
        generation += 1
        let mine = generation
        let volume = status.volume
        status = Status(index: index, isPlaying: true, duration: songs[index].duration ?? 0)
        status.volume = volume
        (started, waiting, failures, queued, needsNext) = (false, 0, 0, nil, false)
        // Many speakers refuse a new song while one is playing; refusing to stop nothing is fine.
        _ = try? await send(AVTransport.request(renderer, "Stop"))
        do {
            guard mine == generation else { return }
            _ = try await send(AVTransport.setSong(renderer, songs[index]))
            guard mine == generation else { return }
            _ = try await send(AVTransport.request(renderer, "Play", "<Speed>1</Speed>"))
        } catch {
            return fail(.refused, ifStill: mine)
        }
        await queueNext(ifStill: mine)
    }

    private func queueNext(ifStill mine: Int) async {
        let next = status.index + 1
        // The same file twice in a row could not be told apart from the first.
        guard mine == generation, songs.indices.contains(next), songs[next].url != songs[status.index].url,
              (try? await send(AVTransport.setNext(renderer, songs[next]))) != nil,
              mine == generation else { return }
        queued = next
    }

    public func next() async { await play(at: status.index + 1) }

    public func previous() async { await play(at: max(status.index - 1, 0)) }

    public func toggle() async {
        if status.problem != nil || (!status.isPlaying && !started) { return await play(at: status.index) }
        generation += 1
        let mine = generation
        let pause = status.isPlaying
        status.isPlaying = !pause
        do {
            _ = try await send(pause ? AVTransport.request(renderer, "Pause")
                                     : AVTransport.request(renderer, "Play", "<Speed>1</Speed>"))
        } catch {
            if mine == generation { status.isPlaying = pause }
        }
    }

    /// Moves to a place in the current song. A speaker that cannot is left where it is.
    public func seek(to seconds: Double) async {
        guard status.problem == nil, started || status.isPlaying else { return }
        generation += 1
        let mine = generation
        let before = status.position
        let target = Int(max(0, status.duration > 0 ? min(seconds, status.duration) : seconds))
        status.position = Double(target)
        let time = String(format: "%d:%02d:%02d", target / 3600, target / 60 % 60, target % 60)
        do {
            _ = try await send(AVTransport.request(renderer, "Seek", "<Unit>REL_TIME</Unit><Target>\(time)</Target>"))
        } catch {
            if mine == generation { status.position = before }
        }
    }

    public func stop() async {
        generation += 1
        status.isPlaying = false
        started = false
        _ = try? await send(AVTransport.request(renderer, "Stop"))
    }

    /// Takes up a speaker that is already on one of these songs, after the app was away.
    /// Only asks; nothing on the speaker changes. False when it is on none of them.
    public func adopt() async -> Bool {
        let mine = generation
        guard let answer = try? await send(AVTransport.request(renderer, "GetTransportInfo")),
              let position = try? await send(AVTransport.request(renderer, "GetPositionInfo")),
              let state = XMLTree.parse(answer)?.all("CurrentTransportState").first?.value,
              ["PLAYING", "PAUSED_PLAYBACK", "TRANSITIONING"].contains(state),
              let info = XMLTree.parse(position), let playing = info.text("TrackURI"),
              let index = songs.firstIndex(where: { Self.same(playing, $0.url) }),
              mine == generation else { return false }
        status.index = index
        status.isPlaying = state != "PAUSED_PLAYBACK"
        status.position = info.text("RelTime").flatMap(UPnP.seconds) ?? 0
        status.duration = info.text("TrackDuration").flatMap(UPnP.seconds) ?? songs[index].duration ?? 0
        status.problem = nil
        (started, waiting, failures, queued, needsNext) = (true, 0, 0, nil, true)
        return true
    }

    public func refreshVolume() async {
        let mine = volumeGeneration
        guard let request = AVTransport.volume(renderer, "GetVolume"), let answer = try? await send(request),
              let value = XMLTree.parse(answer)?.all("CurrentVolume").first.flatMap({ Int($0.value) }),
              mine == volumeGeneration else { return }
        status.volume = value
    }

    public func setVolume(_ value: Int) async {
        let value = min(max(value, 0), 100)
        guard let request = AVTransport.volume(renderer, "SetVolume", "<DesiredVolume>\(value)</DesiredVolume>")
        else { return }
        volumeGeneration += 1
        let mine = volumeGeneration
        let before = status.volume
        status.volume = value
        do {
            _ = try await send(request)
        } catch {
            if mine == volumeGeneration { status.volume = before }
        }
    }

    public func refresh() async {
        guard status.isPlaying || started, status.problem == nil else { return }
        let mine = generation
        let state: String
        let info: XMLTree
        do {
            let answer = try await send(AVTransport.request(renderer, "GetTransportInfo"))
            let position = try await send(AVTransport.request(renderer, "GetPositionInfo"))
            guard let first = XMLTree.parse(answer)?.all("CurrentTransportState").first?.value,
                  let second = XMLTree.parse(position) else { throw UPnP.Unreadable() }
            (state, info) = (first, second)
        } catch {
            guard mine == generation else { return }
            failures += 1
            if failures >= 5 { fail(.unreachable, ifStill: mine) }
            return
        }
        guard mine == generation else { return }
        failures = 0
        let playing = info.text("TrackURI")
        if let next = queued, let playing, Self.same(playing, songs[next].url) {
            // The speaker went on by itself.
            (status.index, status.position, status.duration) = (next, 0, songs[next].duration ?? 0)
            (started, queued, needsNext) = (true, nil, true)
        } else if started, let playing, !Self.same(playing, songs[status.index].url) {
            return fail(.takenOver, ifStill: mine)
        }
        if let length = info.text("TrackDuration").flatMap(UPnP.seconds), length > 0 { status.duration = length }
        switch state {
        case "PLAYING":
            started = true
            status.isPlaying = true
            if let time = info.text("RelTime").flatMap(UPnP.seconds) { status.position = time }
            if needsNext {
                needsNext = false
                await queueNext(ifStill: mine)
            }
        case "PAUSED_PLAYBACK":
            status.isPlaying = false
        case "STOPPED", "NO_MEDIA_PRESENT":
            if !started {
                waiting += 1
                if waiting >= 10 { fail(.refused, ifStill: mine) }
                return
            }
            started = false
            // Stopping early means somebody stopped it at the speaker.
            let ended = status.duration == 0 || status.position >= status.duration - 5
            if status.isPlaying && ended && status.index + 1 < songs.count {
                await play(at: status.index + 1)
            } else {
                status.isPlaying = false
            }
        default:
            break
        }
    }

    private func fail(_ problem: Problem, ifStill mine: Int) {
        guard mine == generation else { return }
        status.problem = problem
        status.isPlaying = false
        started = false
    }

    private static func same(_ reported: String, _ url: URL) -> Bool {
        reported.removingPercentEncoding == url.absoluteString.removingPercentEncoding
    }
}
