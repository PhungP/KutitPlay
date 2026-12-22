import Foundation

/// Turns what the user pasted into the address a file can be downloaded from.
public enum RemoteLink {
    public enum Failure: Error, Equatable {
        case notALink
        case driveFolder
    }

    public static func downloadURL(from text: String) throws -> URL {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: text), parts.scheme?.lowercased() == "https",
              let host = parts.host?.lowercased(), let url = parts.url else { throw Failure.notALink }
        guard host == "drive.google.com" || host == "docs.google.com" else { return url }

        let path = parts.path.split(separator: "/").map(String.init)
        if path.contains("folders") { throw Failure.driveFolder }
        let fromPath = path.firstIndex(of: "d").flatMap { $0 + 1 < path.count ? path[$0 + 1] : nil }
        let items = parts.queryItems ?? []
        guard let id = fromPath ?? items.first(where: { $0.name == "id" })?.value, !id.isEmpty else {
            throw Failure.notALink
        }
        // Not part of the Drive API: the address the web page itself downloads from.
        var direct = URLComponents(string: "https://drive.usercontent.google.com/download")!
        direct.queryItems = [URLQueryItem(name: "id", value: id), URLQueryItem(name: "export", value: "download"),
                             URLQueryItem(name: "confirm", value: "t")]
        // Older shared links only open with their resource key.
        if let key = items.first(where: { $0.name == "resourcekey" }) { direct.queryItems?.append(key) }
        return direct.url!
    }

    /// The file a Google Drive file link points to; its name is not in the link.
    public static func driveFile(from text: String) -> CloudItem? {
        guard let url = try? downloadURL(from: text), url.host == "drive.usercontent.google.com",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let id = items.first(where: { $0.name == "id" })?.value else { return nil }
        return CloudItem(id: id, name: "", isFolder: false,
                         resourceKey: items.first { $0.name == "resourcekey" }?.value)
    }

    /// The folder a Google Drive folder link points to.
    public static func driveFolder(from text: String) -> CloudItem? {
        guard let parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "https", parts.host?.lowercased() == "drive.google.com" else { return nil }
        let path = parts.path.split(separator: "/").map(String.init)
        guard let index = path.firstIndex(of: "folders"), index + 1 < path.count else { return nil }
        return CloudItem(id: path[index + 1], name: "Google Drive", isFolder: true,
                         resourceKey: parts.queryItems?.first { $0.name == "resourcekey" }?.value)
    }
}
