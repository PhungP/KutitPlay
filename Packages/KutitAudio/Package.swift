// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KutitAudio",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "KutitAudio", targets: ["KutitAudio"]),
        // The render callback of a platform engine reads the ring directly.
        .library(name: "CKutitRing", targets: ["CKutitRing"]),
    ],
    dependencies: [.package(path: "../KutitCore")],
    targets: [
        .target(name: "CKutitRing"),
        .target(name: "KutitAudio", dependencies: ["CKutitRing", "KutitCore"]),
        .testTarget(name: "KutitAudioTests", dependencies: ["KutitAudio"]),
    ]
)
