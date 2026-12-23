import SwiftUI

/// A cached cover, decoded off the main thread.
struct ArtworkView: View {
    let url: URL?
    let side: CGFloat
    @State private var image: UIImage?

    private static let cache = NSCache<NSString, UIImage>()

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note").foregroundStyle(Theme.secondary)
            }
        }
        .frame(width: side, height: side)
        .background(Theme.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityHidden(true)
        .task(id: "\(Int(side)) \(url?.path ?? "")") { image = await load() }
    }

    private func load() async -> UIImage? {
        guard let url else { return nil }
        let pixels = side * 3
        // By size too: a small copy made for a list must not be stretched over a whole screen.
        let key = "\(Int(pixels)) \(url.path)" as NSString
        if let cached = Self.cache.object(forKey: key) { return cached }
        let loaded = await UIImage(contentsOfFile: url.path)?
            .byPreparingThumbnail(ofSize: CGSize(width: pixels, height: pixels))
        if let loaded { Self.cache.setObject(loaded, forKey: key) }
        return loaded
    }
}
