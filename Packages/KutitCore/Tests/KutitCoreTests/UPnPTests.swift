import Foundation
import Testing
@testable import KutitCore

private let location = URL(string: "http://192.168.1.5:8200/rootDesc.xml")!

@Test func descriptionGivesTheContentDirectory() throws {
    let xml = """
    <root xmlns="urn:schemas-upnp-org:device-1-0"><device><friendlyName>NAS nhà</friendlyName><serviceList>
    <service><serviceType>urn:schemas-upnp-org:service:ConnectionManager:1</serviceType><controlURL>/cm</controlURL></service>
    <service><serviceType>urn:schemas-upnp-org:service:ContentDirectory:1</serviceType><controlURL>/ctl/cd</controlURL></service>
    </serviceList></device></root>
    """
    let server = try #require(UPnP.server(description: Data(xml.utf8), at: location))
    #expect(server.name == "NAS nhà" && server.control.absoluteString == "http://192.168.1.5:8200/ctl/cd")
    // A description may not send the app to another machine.
    let elsewhere = xml.replacingOccurrences(of: "/ctl/cd", with: "http://example.com/cd")
    #expect(UPnP.server(description: Data(elsewhere.utf8), at: location) == nil)
}

@Test func browseAnswerListsFoldersAndTheOriginalAudio() throws {
    let didl = """
    <DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" xmlns:dc="http://purl.org/dc/elements/1.1/" \
    xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">
    <container id="64"><dc:title>Album &amp; bạn</dc:title></container>
    <item id="9"><dc:title>Đêm xanh</dc:title><upnp:artist>A</upnp:artist><upnp:originalTrackNumber>2</upnp:originalTrackNumber>
    <upnp:albumArtURI>http://192.168.1.5:8200/art/1.jpg</upnp:albumArtURI>
    <res protocolInfo="http-get:*:audio/x-flac:*" duration="0:01:05.500">http://192.168.1.5:8200/m/9.flac</res>
    <res protocolInfo="http-get:*:audio/mpeg:*">http://192.168.1.5:8200/t/9.mp3</res></item>
    <item id="10"><dc:title>Phim</dc:title><res protocolInfo="http-get:*:video/mp4:*">http://192.168.1.5:8200/m/10.mp4</res></item>
    </DIDL-Lite>
    """
    let escaped = didl.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
    let soap = """
    <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><u:BrowseResponse xmlns:u="x">
    <Result>\(escaped)</Result><NumberReturned>3</NumberReturned><TotalMatches>3</TotalMatches>
    </u:BrowseResponse></s:Body></s:Envelope>
    """
    let page = try UPnP.page(Data(soap.utf8))
    #expect(page.count == 3 && page.total == 3 && page.items.count == 2)
    #expect(page.items[0].isFolder && page.items[0].title == "Album & bạn")
    let song = page.items[1]
    #expect(song.fileExtension == "flac" && song.url?.lastPathComponent == "9.flac")
    #expect(song.artist == "A" && song.trackNumber == 2 && song.duration == 65.5 && song.artwork != nil)
}

@Test func searchAnswerGivesTheDescriptionAddress() {
    #expect(SSDP.location("HTTP/1.1 200 OK\r\nLocation: http://192.168.1.5:8200/rootDesc.xml\r\n\r\n") == location)
    #expect(SSDP.location("HTTP/1.1 200 OK\r\nLOCATION: file:///etc/passwd\r\n") == nil)
}

@Test func anAnswerMayPointAtAnotherAskedAddressButNoFurther() {
    let asked = ["192.168.1.5", "192.168.1.8"]
    #expect(SSDP.accepts(location, from: "192.168.1.8", asked: asked))
    #expect(!SSDP.accepts(URL(string: "http://example.com/d.xml")!, from: "192.168.1.8", asked: asked))
}
