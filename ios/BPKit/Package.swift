// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BPKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "BPKit", targets: ["BPKit"]),
        .library(name: "BPKitBLE", targets: ["BPKitBLE"]),
    ],
    targets: [
        // Pure protocol code: no CoreBluetooth. Runs with `swift test` on macOS.
        .target(name: "BPKit"),
        // CoreBluetooth transport. All CoreBluetooth state is confined to one serial queue.
        .target(
            name: "BPKitBLE",
            dependencies: ["BPKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "BPKitTests", dependencies: ["BPKit"]),
    ]
)
