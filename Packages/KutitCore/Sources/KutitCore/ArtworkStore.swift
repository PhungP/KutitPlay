import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Covers, downscaled and stored once per distinct image.
public struct ArtworkStore: Sendable {
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    public func url(for name: String) -> URL { folder.appending(path: name) }

    /// Returns the stored file name, or nil when the data is not a usable image.
    public func save(_ data: Data) -> String? {
        let name = SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined() + "-l.jpg"
        let target = url(for: name)
        if FileManager.default.fileExists(atPath: target.path) { return name }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 1200]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let output = CGImageDestinationCreateWithURL(target as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(output) ? name : nil
    }
}
