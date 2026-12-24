import Foundation

/// Pretend speakers and apps, to try the panel without moving any real sound.
@MainActor
public final class DemoBackend: RoutingBackend {
    private let board: RoutingBoard
    private static let volumes: [Speaker.ID: HardwareVolume] = ["pa": .init(level: 0.7), "headphones": .init(level: 0.45), "mini": .init(level: 0.3)]
    public private(set) var hardwareVolumes = volumes
    public private(set) var routes: [Route.Key: Route] = [:]
    public private(set) var tabs: [BrowserTab.ID: Speaker.ID] = [:]
    public private(set) var reloadedTabs: [BrowserTab.ID] = []
    public private(set) var tune: TuneSound?

    public static let speakers = [
        Speaker(id: "pa", name: "KEF LSX II", symbol: "hifispeaker", hasVolume: true),
        Speaker(id: "headphones", name: "AirPods Max", symbol: "airpodsmax", hasVolume: true),
        Speaker(id: "mini", name: "MacBook Pro", symbol: "laptopcomputer", hasVolume: true),
        Speaker(id: "acer", name: "Dell U2725QE", symbol: "display", hasVolume: false),
    ]
    public static let apps = [
        BoardApp(id: "com.google.Chrome", name: "Google Chrome", isPlaying: true),
        BoardApp(id: "com.hnc.Discord", name: "Discord", isPlaying: true),
        BoardApp(id: "com.colliderli.iina", name: "IINA", isPlaying: true),
        BoardApp(id: "com.tinyspeck.slackmacgap", name: "Slack", isPlaying: false),
        BoardApp(id: "us.zoom.xos", name: "zoom.us", isPlaying: true),
    ]

    public static let tabs = [
        tab(1, "Lofi beats to work to", "youtube.com", isPlaying: true),
        tab(2, "How to tile a shower", "youtube.com", isPlaying: false),
        tab(3, "Late night mix", "soundcloud.com", isPlaying: true),
    ]
    /// Its icon is black, which needs care on a dark panel.
    public static let blackIconTab = tab(4, "A repository's walkthrough", "github.com", isPlaying: true)
    public static let plainTab = tab(5, "A site without an icon", "example.com", isPlaying: true)
    private static func tab(_ number: Int, _ title: String, _ site: String, isPlaying: Bool) -> BrowserTab {
        BrowserTab(id: "com.google.Chrome|demo:\(number)", browser: "com.google.Chrome", title: title, site: site,
                   icon: icon(of: site), isPlaying: isPlaying)
    }
    private static func icon(of site: String) -> Data? {
        Bundle.main.url(forResource: site, withExtension: "png", subdirectory: "Demo Icons").flatMap { try? Data(contentsOf: $0) }
    }

    public init(board: RoutingBoard) {
        self.board = board
        board.backend = self
        board.update(hardwareVolumes: hardwareVolumes)
        board.update(speakers: Self.speakers, defaultSpeaker: "pa")
        board.update(apps: Self.apps)
        board.update(tabs: Self.tabs, of: "com.google.Chrome")
    }

    public func setConnected(_ isConnected: Bool, speaker id: Speaker.ID) {
        let speakers = Self.speakers.filter { $0.id == id ? isConnected : board.connected.contains($0.id) }
        board.update(speakers: speakers, defaultSpeaker: board.defaultSpeaker)
    }

    public func setDefaultSpeaker(_ id: Speaker.ID) {}
    public func setRoutes(_ routes: [Route.Key: Route]) { self.routes = routes }
    public func setTabs(_ tabs: [BrowserTab.ID: Speaker.ID]) { self.tabs = tabs }
    public func reloadTab(_ id: BrowserTab.ID) { reloadedTabs.append(id) }
    public func setTune(_ tune: TuneSound?) { self.tune = tune }
    public func setHardwareVolume(_ volume: Float, of id: Speaker.ID) { hardwareVolumes[id] = HardwareVolume(level: volume) }
    public func requestPermission() { board.update(permission: .granted) }
}
