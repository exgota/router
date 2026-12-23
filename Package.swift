// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Router",
    platforms: [.macOS(.v15)],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.10.1")],
    targets: [
        .target(name: "RouterCore", exclude: ["Fader/LICENSE"]),
        .executableTarget(name: "Router",
                          dependencies: ["RouterCore", .product(name: "Sparkle", package: "Sparkle")],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .executableTarget(name: "audio_route_check", dependencies: ["RouterCore"]),
        .testTarget(name: "RouterCoreTests", dependencies: ["RouterCore"]),
    ]
)
