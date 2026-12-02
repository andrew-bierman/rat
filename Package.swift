// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Rat",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Rat", targets: ["Rat"])],
    targets: [
        .target(name: "RatCore"),
        .executableTarget(name: "Rat", dependencies: ["RatCore"]),
        .testTarget(name: "RatCoreTests", dependencies: ["RatCore"], resources: [.copy("Fixtures/Codex")]),
    ]
)
