// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "mizuvm",
    platforms: [
        .macOS(.v12)
    ],
    products: [
        .library(name: "MizuCore", targets: ["MizuCore"]),
        .executable(name: "MizuVM", targets: ["MizuApp"]),
        .executable(name: "MizuSelfTest", targets: ["MizuSelfTest"]),
    ],
    targets: [
        .target(
            name: "MizuCore",
            path: "Sources/MizuCore"
        ),
        .executableTarget(
            name: "MizuApp",
            dependencies: ["MizuCore"],
            path: "Sources/MizuApp",
            resources: [
                .copy("Resources/OSIcons")
            ]
        ),
        .executableTarget(
            name: "MizuSelfTest",
            dependencies: ["MizuCore"],
            path: "Sources/MizuSelfTest"
        ),
        .testTarget(
            name: "MizuCoreTests",
            dependencies: ["MizuCore"],
            path: "Tests/MizuCoreTests"
        ),
    ]
)
