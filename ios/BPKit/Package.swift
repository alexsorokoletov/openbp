// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BPKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "BPKit", targets: ["BPKit"]),
    ],
    targets: [
        // Pure protocol code: no CoreBluetooth. Runs with `swift test` on macOS.
        .target(name: "BPKit"),
        .testTarget(name: "BPKitTests", dependencies: ["BPKit"]),
    ]
)
