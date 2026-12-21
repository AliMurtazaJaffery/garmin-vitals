// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "GarminVitalsBar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "GarminVitalsBar", targets: ["GarminVitalsBar"])
    ],
    targets: [
        .executableTarget(
            name: "GarminVitalsBar",
            path: "Sources/GarminVitalsBar"
        )
    ]
)
