// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KutitAudioEngineIOS",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "KutitAudioEngineIOS", targets: ["KutitAudioEngineIOS"])],
    dependencies: [.package(path: "../KutitAudio")],
    targets: [.target(name: "KutitAudioEngineIOS", dependencies: [
        "KutitAudio", .product(name: "CKutitRing", package: "KutitAudio"),
    ])]
)
