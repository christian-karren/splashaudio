// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "splashaudio",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio", exact: "0.18.8"),
    ],
    targets: [
        .executableTarget(
            name: "splashaudio",
            dependencies: [
                .product(name: "FluidAudio", package: "FluidAudio"),
            ],
            path: "Sources/splashaudio"
        ),
        .testTarget(
            name: "splashaudioTests",
            dependencies: ["splashaudio"]
        ),
    ]
)
