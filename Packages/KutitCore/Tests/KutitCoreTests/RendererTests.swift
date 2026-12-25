import Foundation
import Testing
@testable import KutitCore

/// A speaker that records what it is told and reports what the test sets.
private final class FakeSpeaker: @unchecked Sendable {
    private let lock = NSLock()
    var actions: [String] = []
    var bodies: [String] = []
    var state = "STOPPED"
    var time = "0:00:00"
    var uri = ""
    var volume = 30
    var refusing: Set<String> = []

    func send(_ request: URLRequest) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        let action = String(request.value(forHTTPHeaderField: "SOAPACTION")!.split(separator: "#")[1].dropLast())
        actions.append(action)
        bodies.append(String(decoding: request.httpBody!, as: UTF8.self))
        if refusing.contains(action) { throw URLError(.badServerResponse) }
        if action == "SetAVTransportURI" {
            uri = XMLTree.parse(request.httpBody!)!.all("CurrentURI").first!.value
        }
        if action == "SetVolume" {
            volume = Int(XMLTree.parse(request.httpBody!)!.all("DesiredVolume").first!.value)!
        }
        let body = switch action {
        case "GetVolume": "<CurrentVolume>\(volume)</CurrentVolume>"
        case "GetTransportInfo": "<CurrentTransportState>\(state)</CurrentTransportState>"
        case "GetPositionInfo":
            "<TrackDuration>0:03:00</TrackDuration><RelTime>\(time)</RelTime><TrackURI>\(UPnP.escaped(uri))</TrackURI>"
        default: ""
        }
        return Data("<Envelope><Body>\(body)</Body></Envelope>".utf8)
    }
}

private let renderer = MediaRenderer(name: "Loa", control: URL(string: "http://192.168.1.5/av")!)
private let songs = ["a", "b"].map {
    RendererSong(url: URL(string: "http://192.168.1.2/\($0).flac?x=1&y=2")!, title: "<\($0)>", artist: nil,
                 fileExtension: "flac", duration: 180)
}

private func session(_ speaker: FakeSpeaker) -> SpeakerSession {
    SpeakerSession(renderer: renderer, songs: songs) { try speaker.send($0) }
}

@Test func findsTheTransportOfARenderer() {
    let description = Data("""
        <root><device><friendlyName>Loa bếp</friendlyName><serviceList><service>
        <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType><controlURL>/av</controlURL>
        </service></serviceList></device></root>
        """.utf8)
    let location = URL(string: "http://192.168.1.5:1400/desc.xml")!
    let found = AVTransport.renderer(description: description, at: location)
    #expect(found?.name == "Loa bếp")
    #expect(found?.control.absoluteString == "http://192.168.1.5:1400/av")
    #expect(AVTransport.renderer(description: Data("<root/>".utf8), at: location) == nil)
}

@Test func handsTheSongOverAndNeverTouchesVolume() async {
    let speaker = FakeSpeaker()
    let session = session(speaker)
    await session.play(at: 0)
    #expect(speaker.actions == ["Stop", "SetAVTransportURI", "Play", "SetNextAVTransportURI"])
    #expect(speaker.uri == songs[0].url.absoluteString)
    let metadata = XMLTree.parse(Data(speaker.bodies[1].utf8))!.all("CurrentURIMetaData").first!.value
    #expect(XMLTree.parse(Data(metadata.utf8))?.all("title").first?.value == "<a>")
    #expect(!speaker.bodies.joined().contains("Volume"))
}

@Test func movesOnOnlyWhenASongPlayedToItsEnd() async {
    let speaker = FakeSpeaker()
    let session = session(speaker)
    await session.play(at: 0)
    speaker.state = "PLAYING"
    speaker.time = "0:02:58"
    await session.refresh()
    speaker.state = "STOPPED"
    await session.refresh()
    #expect(await session.status.index == 1)
    #expect(speaker.uri == songs[1].url.absoluteString)

    // Stopped at the speaker in the middle of a song: nothing more is sent.
    speaker.state = "PLAYING"
    speaker.time = "0:00:20"
    await session.refresh()
    speaker.state = "STOPPED"
    await session.refresh()
    #expect(await session.status.isPlaying == false)
    #expect(speaker.actions.filter { $0 == "Play" }.count == 2)
}

@Test func givesWayToAnotherController() async {
    let speaker = FakeSpeaker()
    let session = session(speaker)
    await session.play(at: 0)
    speaker.state = "PLAYING"
    await session.refresh()
    speaker.uri = "http://192.168.1.9/other.mp3"
    await session.refresh()
    #expect(await session.status.problem == .takenOver)
}

@Test func reportsASpeakerThatRefusesTheSong() async {
    let speaker = FakeSpeaker()
    speaker.refusing = ["SetAVTransportURI"]
    let session = session(speaker)
    await session.play(at: 0)
    #expect(await session.status.problem == .refused)
    #expect(!speaker.actions.contains("Play"))
}

@Test func seeksInTheCurrentSongAndStaysPutWhenTheSpeakerCannot() async {
    let speaker = FakeSpeaker()
    let session = session(speaker)
    await session.play(at: 0)
    speaker.state = "PLAYING"
    await session.refresh()
    await session.seek(to: 75.6)
    #expect(speaker.actions.last == "Seek")
    #expect(speaker.bodies.last!.contains("<Unit>REL_TIME</Unit><Target>0:01:15</Target>"))
    #expect(await session.status.position == 75)
    // Past the end is the end.
    await session.seek(to: 999)
    #expect(await session.status.position == 180)

    speaker.refusing = ["Seek"]
    await session.seek(to: 10)
    #expect(await session.status.position == 180)
    #expect(await session.status.problem == nil)
}

@Test func takesUpASpeakerThatIsAlreadyOnOneOfTheSongsWithoutTellingItAnything() async {
    let speaker = FakeSpeaker()
    let session = session(speaker)
    speaker.uri = songs[1].url.absoluteString
    speaker.time = "0:01:10"
    // Stopped, or on something else: left alone.
    #expect(await session.adopt() == false)
    speaker.state = "PLAYING"
    speaker.uri = "http://192.168.1.9/other.mp3"
    #expect(await session.adopt() == false)

    speaker.uri = songs[1].url.absoluteString
    #expect(await session.adopt())
    let status = await session.status
    #expect(status.index == 1 && status.isPlaying && status.position == 70 && status.duration == 180)
    #expect(speaker.actions.allSatisfy { $0.hasPrefix("Get") })
}

@Test func setsTheVolumeOnlyWhenAskedAndOnlyOnASpeakerThatHasOne() async {
    let speaker = FakeSpeaker()
    let loud = MediaRenderer(name: "Loa", control: renderer.control,
                             rendering: URL(string: "http://192.168.1.5/rc")!)
    let session = SpeakerSession(renderer: loud, songs: songs) { try speaker.send($0) }
    await session.play(at: 0)
    await session.refreshVolume()
    #expect(!speaker.actions.contains("SetVolume"))
    #expect(await session.status.volume == 30)
    await session.setVolume(140)
    #expect(speaker.volume == 100)
    #expect(speaker.bodies.last!.contains("<Channel>Master</Channel><DesiredVolume>100</DesiredVolume>"))
    // The next song keeps showing it.
    await session.next()
    #expect(await session.status.volume == 100)

    speaker.refusing = ["SetVolume"]
    await session.setVolume(10)
    #expect(await session.status.volume == 100)

    let mute = SpeakerSession(renderer: renderer, songs: songs) { try speaker.send($0) }
    await mute.setVolume(50)
    #expect(await mute.status.volume == nil)
}

@Test func followsASpeakerThatGoesOnByItself() async {
    let speaker = FakeSpeaker()
    let session = session(speaker)
    await session.play(at: 0)
    speaker.state = "PLAYING"
    await session.refresh()
    speaker.uri = songs[1].url.absoluteString
    speaker.time = "0:00:03"
    await session.refresh()
    let status = await session.status
    #expect(status.index == 1 && status.position == 3 && status.problem == nil)
    // Nothing is sent again for a song the speaker already has, and there is none after it.
    #expect(speaker.actions.filter { $0 == "Play" }.count == 1)
    #expect(speaker.actions.filter { $0 == "SetNextAVTransportURI" }.count == 1)
}

@Test func playsOnWithASpeakerThatTakesNoNextSong() async {
    let speaker = FakeSpeaker()
    speaker.refusing = ["SetNextAVTransportURI"]
    let session = session(speaker)
    await session.play(at: 0)
    speaker.state = "PLAYING"
    speaker.time = "0:02:58"
    await session.refresh()
    speaker.state = "STOPPED"
    await session.refresh()
    #expect(await session.status.index == 1)
    #expect(await session.status.problem == nil)
}
