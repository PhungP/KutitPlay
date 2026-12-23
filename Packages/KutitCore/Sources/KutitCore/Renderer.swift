import Foundation

/// A UPnP/DLNA speaker or streamer on the local network.
public struct MediaRenderer: Identifiable, Hashable, Sendable {
    public let name: String
    /// Its AVTransport control address.
    public let control: URL

    public init(name: String, control: URL) {
        self.name = name
        self.control = control
    }

    public var id: URL { control }
}

/// A song as handed to a speaker, which fetches the file itself.
public struct RendererSong: Hashable, Sendable {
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
/// Volume is deliberately left alone: it stays wherever the speaker has it.
public enum AVTransport {
    private static let service = "urn:schemas-upnp-org:service:AVTransport:1"

    /// Nil when the device cannot be told what to play.
    public static func renderer(description: Data, at location: URL) -> MediaRenderer? {
        guard let root = XMLTree.parse(description),
              let service = root.all("service").first(where: {
                  $0.text("serviceType")?.contains(":service:AVTransport:") == true
              }),
              let path = service.text("controlURL") else { return nil }
        let base = root.text("URLBase").flatMap { URL(string: $0) } ?? location
        guard let control = URL(string: path, relativeTo: base)?.absoluteURL,
              UPnP.isWeb(control), control.host() == location.host() else { return nil }
        let name = root.all("device").first?.text("friendlyName")
        return MediaRenderer(name: name ?? location.host() ?? "", control: control)
    }

    static func request(_ renderer: MediaRenderer, _ action: String, _ arguments: String = "") -> URLRequest {
        var request = URLRequest(url: renderer.control, timeoutInterval: 8)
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
        let mimes = ["flac": "audio/flac", "wav": "audio/wav", "aif": "audio/aiff", "aiff": "audio/aiff",
                     "mp3": "audio/mpeg", "m4a": "audio/mp4", "aac": "audio/aac"]
        let mime = mimes[song.fileExtension.lowercased()] ?? "application/octet-stream"
        let artist = song.artist.map { "<upnp:artist>\(UPnP.escaped($0))</upnp:artist>" } ?? ""
        let didl = """
            <DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" \
            xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">\
            <item id="0" parentID="-1" restricted="1"><dc:title>\(UPnP.escaped(song.title))</dc:title>\(artist)\
            <upnp:class>object.item.audioItem.musicTrack</upnp:class>\
            <res protocolInfo="http-get:*:\(mime):*">\(UPnP.escaped(song.url.absoluteString))</res></item></DIDL-Lite>
            """
        return request(renderer, "SetAVTransportURI", "<CurrentURI>\(UPnP.escaped(song.url.absoluteString))</CurrentURI>"
            + "<CurrentURIMetaData>\(UPnP.escaped(didl))</CurrentURIMetaData>")
    }
}

/// Plays a list on one speaker. The speaker is asked now and then what it is doing (`refresh`),
/// and is given the next song when one has played to its end.
public actor SpeakerSession {
    public struct Status: Equatable, Sendable {
        public var index = 0
        public var isPlaying = false
        public var position = 0.0
        public var duration = 0.0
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

    public init(renderer: MediaRenderer, songs: [RendererSong], send: @escaping Send) {
        self.renderer = renderer
        self.songs = songs
        self.send = send
    }

    public func play(at index: Int) async {
        guard songs.indices.contains(index) else { return }
        generation += 1
        let mine = generation
        status = Status(index: index, isPlaying: true, duration: songs[index].duration ?? 0)
        (started, waiting, failures) = (false, 0, 0)
        // Many speakers refuse a new song while one is playing; refusing to stop nothing is fine.
        _ = try? await send(AVTransport.request(renderer, "Stop"))
        do {
            guard mine == generation else { return }
            _ = try await send(AVTransport.setSong(renderer, songs[index]))
            guard mine == generation else { return }
            _ = try await send(AVTransport.request(renderer, "Play", "<Speed>1</Speed>"))
        } catch {
            fail(.refused, ifStill: mine)
        }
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

    public func stop() async {
        generation += 1
        status.isPlaying = false
        started = false
        _ = try? await send(AVTransport.request(renderer, "Stop"))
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
        if started, let playing, !Self.same(playing, songs[status.index].url) {
            return fail(.takenOver, ifStill: mine)
        }
        if let length = info.text("TrackDuration").flatMap(UPnP.seconds), length > 0 { status.duration = length }
        switch state {
        case "PLAYING":
            started = true
            status.isPlaying = true
            if let time = info.text("RelTime").flatMap(UPnP.seconds) { status.position = time }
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
