// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SupaBar",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "SupaBar", targets: ["SupaBar"]),
    ],
    targets: [
        .target(name: "SupaBarCore"),
        .executableTarget(
            name: "SupaBar",
            dependencies: ["SupaBarCore"]
        ),
        .testTarget(
            name: "SupaBarTests",
            dependencies: ["SupaBarCore"]
        ),
    ]
)
