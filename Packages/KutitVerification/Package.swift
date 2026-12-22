// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KutitVerification",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "KutitVerification", targets: ["KutitVerification"])],
    targets: [
        .target(name: "KutitVerification"),
        .testTarget(name: "KutitVerificationTests", dependencies: ["KutitVerification"]),
    ]
)
