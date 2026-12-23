import Foundation

/// Pretend speakers and apps, to try the panel without moving any real sound.
@MainActor
public final class DemoBackend: RoutingBackend {
    private let board: RoutingBoard
    private var volumes: [Speaker.ID: Float] = ["pa": 0.7, "headphones": 0.45, "mini": 0.3]
    public private(set) var routes: [BoardApp.ID: Route] = [:]

    public static let speakers = [
        Speaker(id: "pa", name: "Total PA Max", symbol: "hifispeaker", hasVolume: true),
        Speaker(id: "headphones", name: "Headphones", symbol: "headphones", hasVolume: true),
        Speaker(id: "mini", name: "Mac mini", symbol: "macmini", hasVolume: true),
        Speaker(id: "acer", name: "Acer XFA240", symbol: "display", hasVolume: false),
    ]
    public static let apps = [
        BoardApp(id: "com.google.Chrome", name: "Google Chrome", isPlaying: true),
        BoardApp(id: "com.hnc.Discord", name: "Discord", isPlaying: true),
        BoardApp(id: "com.colliderli.iina", name: "IINA", isPlaying: true),
        BoardApp(id: "com.tinyspeck.slackmacgap", name: "Slack", isPlaying: false),
        BoardApp(id: "us.zoom.xos", name: "zoom.us", isPlaying: true),
    ]

    public init(board: RoutingBoard) {
        self.board = board
        board.backend = self
        board.update(speakers: Self.speakers, defaultSpeaker: "pa")
        board.update(apps: Self.apps)
    }

    public func setConnected(_ isConnected: Bool, speaker id: Speaker.ID) {
        let speakers = Self.speakers.filter { $0.id == id ? isConnected : board.connected.contains($0.id) }
        board.update(speakers: speakers, defaultSpeaker: board.defaultSpeaker)
    }

    public func setDefaultSpeaker(_ id: Speaker.ID) {}
    public func setRoutes(_ routes: [BoardApp.ID: Route]) { self.routes = routes }
    public func volume(ofSpeaker id: Speaker.ID) -> Float? { volumes[id] }
    public func setVolume(_ volume: Float, ofSpeaker id: Speaker.ID) { volumes[id] = volume }
    public func requestPermission() { board.update(permission: .granted) }
}
