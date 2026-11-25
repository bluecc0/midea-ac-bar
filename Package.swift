// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MideaACBar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "MideaACBar", targets: ["MideaACBar"])
    ],
    targets: [
        .executableTarget(
            name: "MideaACBar",
            path: "Sources/MideaACBar"
        )
    ]
)
