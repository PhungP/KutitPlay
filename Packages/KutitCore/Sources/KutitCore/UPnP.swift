import Foundation

/// A UPnP/DLNA media server found on the local network.
public struct MediaServer: Identifiable, Hashable, Sendable {
    public let name: String
    public let control: URL

    public init(name: String, control: URL) {
        self.name = name
        self.control = control
    }

    public var id: URL { control }
}

public struct MediaItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let isFolder: Bool
    /// Nil for folders.
    public var url: URL?
    public var fileExtension = ""
    public var artist: String?
    public var album: String?
    public var trackNumber: Int?
    public var duration: Double?
    public var artwork: URL?
}

/// ContentDirectory: the part of UPnP that lists a server's music.
public enum UPnP {
    public struct Unreadable: LocalizedError {
        public var errorDescription: String? { String(localized: "Máy chủ trả lời không đọc được") }
    }

    private static let service = "urn:schemas-upnp-org:service:ContentDirectory:1"

    /// Nil when the device has no music to list.
    public static func server(description: Data, at location: URL) -> MediaServer? {
        guard let root = XMLTree.parse(description),
              let service = root.all("service").first(where: {
                  $0.text("serviceType")?.contains(":service:ContentDirectory:") == true
              }),
              let path = service.text("controlURL") else { return nil }
        let base = root.text("URLBase").flatMap { URL(string: $0) } ?? location
        guard let control = URL(string: path, relativeTo: base)?.absoluteURL,
              isWeb(control), control.host() == location.host() else { return nil }
        let device = root.all("device").first
        return MediaServer(name: device?.text("friendlyName") ?? location.host() ?? String(localized: "Máy chủ"), control: control)
    }

    public static func browseRequest(_ server: MediaServer, folder: String, start: Int) -> URLRequest {
        var request = URLRequest(url: server.control, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        request.setValue("\"\(service)#Browse\"", forHTTPHeaderField: "SOAPACTION")
        request.httpBody = Data("""
            <?xml version="1.0" encoding="utf-8"?>
            <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" \
            s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>
            <u:Browse xmlns:u="\(service)"><ObjectID>\(escaped(folder))</ObjectID>
            <BrowseFlag>BrowseDirectChildren</BrowseFlag><Filter>*</Filter>
            <StartingIndex>\(start)</StartingIndex><RequestedCount>200</RequestedCount>
            <SortCriteria></SortCriteria></u:Browse></s:Body></s:Envelope>
            """.utf8)
        return request
    }

    /// `count` includes entries that were left out, for paging; `total` is 0 when unknown.
    public static func page(_ data: Data) throws -> (items: [MediaItem], count: Int, total: Int) {
        guard let root = XMLTree.parse(data), let result = root.all("Result").first?.value,
              let list = XMLTree.parse(Data(result.utf8)) else { throw Unreadable() }
        let items = list.children.compactMap(item)
        return (items, list.children.count, root.all("TotalMatches").first.flatMap { Int($0.value) } ?? 0)
    }

    private static func item(_ node: XMLTree) -> MediaItem? {
        guard let id = node.attributes["id"], let title = node.text("title") else { return nil }
        if node.name == "container" { return MediaItem(id: id, title: title, isFolder: true) }
        // The first playable resource is the original; later ones are conversions.
        for resource in node.children where resource.name == "res" {
            guard let url = URL(string: resource.value), isWeb(url),
                  let type = fileType(mime: resource.attributes["protocolInfo"], url: url) else { continue }
            var item = MediaItem(id: id, title: title, isFolder: false, url: url, fileExtension: type)
            item.artist = node.text("artist") ?? node.text("creator")
            item.album = node.text("album")
            item.trackNumber = node.text("originalTrackNumber").flatMap { Int($0) }
            item.duration = resource.attributes["duration"].flatMap(seconds)
            item.artwork = node.text("albumArtURI").flatMap { URL(string: $0) }.flatMap { isWeb($0) ? $0 : nil }
            return item
        }
        return nil
    }

    private static func fileType(mime protocolInfo: String?, url: URL) -> String? {
        let parts = (protocolInfo ?? "").split(separator: ":", omittingEmptySubsequences: false)
        let mime = parts.count > 2 ? parts[2].lowercased() : ""
        let types = ["audio/flac": "flac", "audio/x-flac": "flac", "audio/wav": "wav", "audio/x-wav": "wav",
                     "audio/aiff": "aiff", "audio/x-aiff": "aiff", "audio/mpeg": "mp3", "audio/mp4": "m4a",
                     "audio/x-m4a": "m4a", "audio/aac": "aac"]
        if let type = types[mime] { return type }
        let suffix = url.pathExtension.lowercased()
        return mime.hasPrefix("video") || !LibraryScanner.audioExtensions.contains(suffix) ? nil : suffix
    }

    /// "0:03:25.000"
    private static func seconds(_ text: String) -> Double? {
        let parts = text.split(separator: ":").map { Double($0) }
        guard parts.count == 3, !parts.contains(nil) else { return nil }
        return parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
    }

    static func isWeb(_ url: URL) -> Bool { url.scheme == "http" || url.scheme == "https" }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

/// Just enough of a document tree; names are kept without their namespace prefix.
final class XMLTree {
    let name: String
    let attributes: [String: String]
    var children: [XMLTree] = []
    var value = ""

    private init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    func text(_ child: String) -> String? {
        let found = all(child).first?.value.trimmingCharacters(in: .whitespacesAndNewlines)
        return found?.isEmpty == false ? found : nil
    }

    func all(_ name: String) -> [XMLTree] {
        children.flatMap { ($0.name == name ? [$0] : []) + $0.all(name) }
    }

    static func parse(_ data: Data) -> XMLTree? {
        let builder = Builder()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = builder
        return parser.parse() ? builder.stack.first?.children.first : nil
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var stack = [XMLTree(name: "", attributes: [:])]

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            // A hostile server must not be able to exhaust the stack.
            guard stack.count < 40 else { return parser.abortParsing() }
            let node = XMLTree(name: name, attributes: attributes)
            stack.last?.children.append(node)
            stack.append(node)
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            stack.removeLast()
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            stack.last?.value += string
        }
    }
}
