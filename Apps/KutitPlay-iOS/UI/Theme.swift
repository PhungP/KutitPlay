import SwiftUI

/// "Luxury Hybrid" tokens from docs/ARCHITECTURE.md.
enum Theme {
    static let background = Color(hex: 0x000000)
    static let surface = Color(hex: 0x0B0A09)
    static let surfaceRaised = Color(hex: 0x14110F)
    static let champagne = Color(hex: 0xCBA36B)
    static let text = Color(hex: 0xF2EFE8)
    static let secondary = Color(hex: 0x918B82)
    static let line = Color(hex: 0x3A3125)
}

private extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}
