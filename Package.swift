// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LocalLLMBar",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "LocalLLMBarCore", targets: ["LocalLLMBarCore"]),
        .executable(name: "LocalLLMBar", targets: ["LocalLLMBar"]),
    ],
    targets: [
        .target(name: "LocalLLMBarCore"),
        .executableTarget(name: "LocalLLMBar", dependencies: ["LocalLLMBarCore"]),
        .testTarget(name: "LocalLLMBarCoreTests", dependencies: ["LocalLLMBarCore", "LocalLLMBar"]),
    ]
)
