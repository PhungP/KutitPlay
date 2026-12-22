// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KutitCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "KutitCore", targets: ["KutitCore"])],
    dependencies: [.package(url: "https://github.com/groue/GRDB.swift", from: "7.0.0")],
    targets: [
        .target(name: "KutitCore", dependencies: [.product(name: "GRDB", package: "GRDB.swift")]),
        .testTarget(name: "KutitCoreTests", dependencies: ["KutitCore"]),
    ]
)
