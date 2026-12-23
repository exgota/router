// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SpeakerRouter",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "SpeakerRouterCore", exclude: ["Fader/LICENSE"]),
        .executableTarget(name: "SpeakerRouter", dependencies: ["SpeakerRouterCore"]),
        .executableTarget(name: "audio_route_check", dependencies: ["SpeakerRouterCore"]),
        .testTarget(name: "SpeakerRouterCoreTests", dependencies: ["SpeakerRouterCore"]),
    ]
)
