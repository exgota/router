import Foundation
import Observation

/// An output device as the board shows it. `id` is the Core Audio device UID, which survives
/// unplugging and restarts.
public struct Speaker: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var name: String
    public var symbol: String
    public var hasVolume: Bool
    /// Connection kind (such as "HDMI" or "USB"), shown only when two visible speakers share a name.
    public var detail: String?

    public init(id: String, name: String, symbol: String, hasVolume: Bool, detail: String? = nil) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.hasVolume = hasVolume
        self.detail = detail
    }
}

/// An app that is making sound, made sound recently, or was given a speaker.
public struct BoardApp: Identifiable, Hashable, Sendable {
    /// Bundle identifier, or `exe:<path>` for a program without a bundle.
    public let id: String
    public var name: String
    public var isPlaying: Bool
    /// The speaker chosen in the app's own settings, when that is not the Mac's default output.
    public var ownSpeaker: Speaker.ID?

    public init(id: String, name: String, isPlaying: Bool, ownSpeaker: Speaker.ID? = nil) {
        self.id = id
        self.name = name
        self.isPlaying = isPlaying
        self.ownSpeaker = ownSpeaker
    }

    /// The first run's sample, which this app plays itself.
    public static let tune = "tune"
}

/// A browser tab that is making sound or did so before. Known only for browsers with the extension.
public struct BrowserTab: Identifiable, Hashable, Sendable {
    /// The browser, its session and the tab, separated by `|` and `:`. Gone when the tab closes.
    public let id: String
    public let browser: BoardApp.ID
    public var title: String
    public var site: String
    /// The site's icon as an image file.
    public var icon: Data?
    public var isPlaying: Bool

    public init(id: String, browser: BoardApp.ID, title: String, site: String, icon: Data?, isPlaying: Bool) {
        self.id = id
        self.browser = browser
        self.title = title
        self.site = site
        self.icon = icon
        self.isPlaying = isPlaying
    }
}

/// How loud a speaker is set in macOS, for one that has a volume of its own.
public struct HardwareVolume: Equatable, Sendable {
    public var level: Float
    public var isMuted: Bool

    public init(level: Float, isMuted: Bool = false) {
        self.level = level
        self.isMuted = isMuted
    }
}

/// Why a tab's sound could not be moved.
public enum StuckReason: String, Decodable, Sendable {
    /// Its player belongs to another site, the page has no https, or Chrome lets no extension in there.
    case page
    /// The tab was open before the extension, which cannot reach what plays in it. A reload helps.
    case reload
    /// The speaker is a microphone too, and macOS is asking whether the browser may use that one.
    /// The tab moves as soon as there is an answer, whatever it is.
    case asking
}

/// Where the person put an app.
public enum Placement: Hashable, Codable, Sendable {
    case speaker(Speaker.ID)
    case everythingElse
}

/// Something on the board that can be picked up.
public enum BoardItem: Hashable, Sendable {
    case everythingElse
    case app(BoardApp.ID)
    case tab(BrowserTab.ID)
}

/// Sound that has to be moved, turned down or boosted, and so needs a tap.
public struct Route: Equatable, Sendable {
    public var speaker: Speaker.ID
    public var volume: Float
    /// Take only what plays on this speaker. For an app that is one with a tab on another speaker.
    public var source: Speaker.ID?
    /// For a whole speaker: the apps on it that have a tap of their own.
    public var excluded: Set<BoardApp.ID> = []

    /// What one tap is for.
    public enum Key: Hashable, Sendable {
        case app(BoardApp.ID)
        /// Everything that plays on this speaker by itself, when only this app can make it louder or
        /// quieter.
        case speaker(Speaker.ID)
    }
}

/// The first run's sample, which this app plays itself.
public struct TuneSound: Equatable, Sendable {
    public var speaker: Speaker.ID
    public var gain: Float
}

public struct BoardRow: Identifiable, Equatable, Sendable {
    public var speaker: Speaker
    public var isConnected: Bool
    public var hasEverythingElse: Bool
    /// Apps that play here because "Everything else" is here, then apps that were put here.
    public var apps: [BoardApp]
    /// Tabs that were pulled out of their browser onto this speaker.
    public var tabs: [BrowserTab]
    public var id: Speaker.ID { speaker.id }
    public var items: [BoardItem] {
        (hasEverythingElse ? [.everythingElse] : []) + apps.map { .app($0.id) } + tabs.map { .tab($0.id) }
    }
}

public enum CapturePermission: Sendable {
    case granted, undetermined, denied
}

@MainActor
public protocol RoutingBackend: AnyObject {
    func setDefaultSpeaker(_ id: Speaker.ID)
    func setRoutes(_ routes: [Route.Key: Route])
    /// Tabs their browser has to put on a speaker itself.
    func setTabs(_ tabs: [BrowserTab.ID: Speaker.ID])
    func reloadTab(_ id: BrowserTab.ID)
    /// Nil for silence.
    func setTune(_ tune: TuneSound?)
    /// The speaker's own volume, from 0 to 1.
    func setHardwareVolume(_ volume: Float, of id: Speaker.ID)
    func requestPermission()
}

/// Everything the board knows: which speakers exist, which apps make sound, and who goes where.
/// "Everything else" is the Mac's default output, so moving it is the same as choosing an output in
/// Control Center, and apps nobody placed never pass through this app at all.
@MainActor
@Observable
public final class RoutingBoard {
    /// Volumes go from 0 to this, and 1 is the sound as it is.
    public nonisolated static let loudest: Float = 2

    /// What is remembered between launches.
    public struct Memory: Codable, Equatable, Sendable {
        /// Every speaker seen so far, in the order it was first seen, so rows never change places.
        public var speakers: [Speaker] = []
        public var placements: [BoardApp.ID: Placement] = [:]
        /// How loud this app makes a speaker: a boost above 1, and all of it for one without a volume
        /// of its own.
        public var levels: [Speaker.ID: Float] = [:]
        /// Tabs that were pulled out of their browser.
        public var tabs: [BrowserTab.ID: Speaker.ID] = [:]
        public init() {}

        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            speakers = try values.decode([Speaker].self, forKey: .speakers)
            placements = try values.decode([BoardApp.ID: Placement].self, forKey: .placements)
            // Older versions had no levels, and the first ones no tabs.
            levels = try values.decodeIfPresent([Speaker.ID: Float].self, forKey: .levels) ?? [:]
            tabs = try values.decodeIfPresent([BrowserTab.ID: Speaker.ID].self, forKey: .tabs) ?? [:]
        }
    }

    public private(set) var connected: Set<Speaker.ID> = []
    public private(set) var defaultSpeaker: Speaker.ID?
    public private(set) var apps: [BoardApp] = []
    public var tune: BoardApp? { apps.first { $0.id == BoardApp.tune } }
    /// The tabs of every browser that has the extension.
    public private(set) var browsers: [BoardApp.ID: [BrowserTab]] = [:]
    public private(set) var stuckTabs: [BrowserTab.ID: StuckReason] = [:]
    private var arrivedTabs: Set<BrowserTab.ID> = []
    /// Where a tab was meant to go that has to be reloaded first.
    private var wantedSpeakers: [BrowserTab.ID: Speaker.ID] = [:]
    /// Tabs that have to be reloaded before others can leave the browser without them, and where those
    /// were meant to go.
    private var inTheWay: [BrowserTab.ID: [BrowserTab.ID: Speaker.ID]] = [:]
    @ObservationIgnored private var handoffs: [BoardApp.ID: Handoff] = [:]
    /// What the backend was told last.
    @ObservationIgnored private var orders: (routes: [Route.Key: Route], tabs: [BrowserTab.ID: Speaker.ID]) = ([:], [:])
    /// Tabs that were heard of since their last order, so they are where it sent them.
    @ObservationIgnored private var obeyed: Set<BrowserTab.ID> = []
    /// Of the connected speakers that have a volume.
    public private(set) var hardwareVolumes: [Speaker.ID: HardwareVolume] = [:]
    /// Speakers whose volume was just set here. Some take a moment to report it.
    @ObservationIgnored private var settling: [Speaker.ID: Date] = [:]
    public private(set) var memory: Memory
    public private(set) var permission: CapturePermission = .granted

    @ObservationIgnored public weak var backend: (any RoutingBackend)?
    @ObservationIgnored private let save: (Memory) -> Void

    public init(memory: Memory = Memory(), save: @escaping (Memory) -> Void = { _ in }) {
        self.memory = memory
        self.save = save
    }

    // MARK: - What the board shows

    /// The speaker an app is heard from right now.
    public func speaker(of app: BoardApp, placement: Placement? = nil) -> Speaker.ID? {
        switch placement ?? memory.placements[app.id] {
        case let .speaker(id) where connected.contains(id): id
        case .speaker, .everythingElse: defaultSpeaker
        case nil: app.ownSpeaker.flatMap { connected.contains($0) ? $0 : nil } ?? defaultSpeaker
        }
    }

    /// Apps that go along when "Everything else" is moved.
    public func followsEverythingElse(_ app: BoardApp) -> Bool {
        switch memory.placements[app.id] {
        case let .speaker(id): !connected.contains(id)
        case .everythingElse: true
        case nil: speaker(of: app) == defaultSpeaker
        }
    }

    /// The rows, or what they would be if `item` were dropped on `target`.
    public func rows(moving item: BoardItem? = nil, to target: Placement? = nil) -> [BoardRow] {
        var home = defaultSpeaker
        if item == .everythingElse, case let .speaker(id) = target { home = id }

        var here: [Speaker.ID: (following: [BoardApp], placed: [BoardApp])] = [:]
        for app in apps {
            if item == .app(app.id), let target {
                guard let id = speaker(of: app, placement: target) else { continue }
                if target == .everythingElse { here[id, default: ([], [])].following.append(app) }
                else { here[id, default: ([], [])].placed.append(app) }
            } else if followsEverythingElse(app) {
                guard let home else { continue }
                here[home, default: ([], [])].following.append(app)
            } else if let id = speaker(of: app) {
                here[id, default: ([], [])].placed.append(app)
            }
        }

        var pulledTabs: [Speaker.ID: [BrowserTab]] = [:]
        for tab in browsers.values.joined() {
            var id = separateSpeaker(of: tab)
            if item == .tab(tab.id), case let .speaker(over) = target { id = over == speaker(ofBrowser: tab.browser) ? nil : over }
            if let id { pulledTabs[id, default: []].append(tab) }
        }

        // An unplugged speaker keeps its row only while something is waiting for it.
        let awaited = Set(apps.compactMap { app -> Speaker.ID? in
            guard case let .speaker(id) = memory.placements[app.id] else { return nil }
            return id
        } + browsers.values.joined().compactMap { memory.tabs[$0.id] }).subtracting(connected)
        let visible = Self.disambiguated(memory.speakers.filter { connected.contains($0.id) || awaited.contains($0.id) })
        return visible.map { speaker in
            let group = here[speaker.id] ?? ([], [])
            return BoardRow(speaker: speaker, isConnected: connected.contains(speaker.id),
                            hasEverythingElse: speaker.id == home, apps: group.following + group.placed,
                            tabs: (pulledTabs[speaker.id] ?? []).sorted { $0.id < $1.id })
        }
    }

    /// Distinguishes visible speakers that share a name, using their connection kind when it differs
    /// and stable numbers otherwise.
    static func disambiguated(_ speakers: [Speaker]) -> [Speaker] {
        var groups: [String: [Int]] = [:]
        for (index, speaker) in speakers.enumerated() { groups[speaker.name, default: []].append(index) }
        var result = speakers
        for indices in groups.values where indices.count > 1 {
            let details = indices.map { speakers[$0].detail.flatMap { $0.isEmpty ? nil : $0 } }
            let usesDetail = Set(details).count > 1
            if usesDetail {
                var byDetail: [String?: [Int]] = [:]
                for (index, detail) in zip(indices, details) { byDetail[detail, default: []].append(index) }
                for (detail, group) in byDetail {
                    for (position, index) in group.enumerated() {
                        let suffix = switch (detail, group.count > 1) {
                        case let (detail?, false): detail
                        case let (detail?, true): "\(detail) \(position + 1)"
                        case (nil, _): "\(position + 1)"
                        }
                        result[index].name = "\(speakers[index].name) (\(suffix))"
                    }
                }
            } else {
                for (position, index) in indices.enumerated() {
                    result[index].name = "\(speakers[index].name) (\(position + 1))"
                }
            }
        }
        return result
    }

    // MARK: - Tabs

    public func tab(_ id: BrowserTab.ID) -> BrowserTab? { browsers.values.joined().first { $0.id == id } }

    /// Where a tab was pulled out to. Nil while it plays where its browser plays.
    public func separateSpeaker(of tab: BrowserTab) -> Speaker.ID? {
        guard let id = memory.tabs[tab.id], connected.contains(id), id != speaker(ofBrowser: tab.browser) else { return nil }
        return id
    }

    /// The tabs that play wherever their browser plays, in the browser's order.
    public func tabsInside(_ browser: BoardApp.ID) -> [BrowserTab] {
        (browsers[browser] ?? []).filter { separateSpeaker(of: $0) == nil }
    }

    /// What fits on a small screen of the tabs inside a browser, in the browser's order. Quiet ones make
    /// way for those that play or have something to say.
    public func listedTabs(in browser: BoardApp.ID, atMost limit: Int) -> [BrowserTab] {
        let tabs = tabsInside(browser)
        guard tabs.count > limit else { return tabs }
        let isUrgent = { (tab: BrowserTab) in tab.isPlaying || self.stuckTabs[tab.id] != nil }
        let listed = Set((tabs.filter(isUrgent) + tabs.filter { !isUrgent($0) }).prefix(limit).map(\.id))
        return tabs.filter { listed.contains($0.id) }
    }

    public func speaker(ofBrowser id: BoardApp.ID) -> Speaker.ID? {
        apps.first { $0.id == id }.flatMap { speaker(of: $0) } ?? defaultSpeaker
    }

    /// A tap can pick out what a browser plays on one speaker, but not one tab among others there.
    /// So when a pulled-out tab is on the very speaker the browser is being moved away from, the
    /// browser's other tabs are moved one by one, like the pulled-out ones.
    private func movesTabByTab(_ browser: BoardApp, from native: Speaker.ID?) -> Bool {
        (browsers[browser.id] ?? []).contains { tab in separateSpeaker(of: tab).map { $0 == native } ?? false }
    }

    /// What browsers have to do themselves: tabs, and the speaker each one goes to. Tabs that are not
    /// listed play normally.
    public var movedTabs: [BrowserTab.ID: Speaker.ID] {
        var moved: [BrowserTab.ID: Speaker.ID] = [:]
        for tab in browsers.values.joined() { moved[tab.id] = separateSpeaker(of: tab) }
        for app in apps where browsers[app.id] != nil {
            guard let move = neededMove(of: app), movesTabByTab(app, from: move.native) else { continue }
            for tab in tabsInside(app.id) { moved[tab.id] = move.target }
        }
        for handoff in handoffs.values { moved.merge(handoff.held) { _, held in held } }
        return moved
    }

    /// Taps are needed only for sound that would otherwise come out somewhere else, too loud or too quiet.
    public var routes: [Route.Key: Route] {
        var routes: [Route.Key: Route] = [:]
        for app in apps {
            guard let move = neededMove(of: app) else { continue }
            var source: Speaker.ID?
            if movesTabByTab(app, from: move.native) {
                guard let handoff = handoffs[app.id] else { continue }
                source = handoff.source
            } else if (browsers[app.id] ?? []).contains(where: { separateSpeaker(of: $0) != nil }) {
                source = move.native
            }
            routes[.app(app.id)] = Route(speaker: move.target, volume: level(of: move.target), source: source)
        }
        for id in connected where level(of: id) != 1 {
            let excluded = apps.map(\.id).filter { app in
                routes[.app(app)].map { $0.source == nil || $0.source == id } ?? false
            }
            routes[.speaker(id)] = Route(speaker: id, volume: level(of: id), source: id, excluded: Set(excluded))
        }
        return routes
    }

    private func neededMove(of app: BoardApp) -> (target: Speaker.ID, native: Speaker.ID?)? {
        guard app.id != BoardApp.tune, let target = speaker(of: app) else { return nil }
        let native = app.ownSpeaker ?? defaultSpeaker
        return target != native ? (target, native) : nil
    }

    // MARK: - From one tap to single tabs

    /// Without its tap, a browser is heard from its old speaker until the extension has moved every tab.
    /// So the tap stays until the tabs that play have arrived.
    private struct Handoff {
        /// What the tap takes.
        let source: Speaker.ID?
        /// Tabs on their way to the browser's old speaker, which the tap would take along. They stay where
        /// they are for now.
        let held: [BrowserTab.ID: Speaker.ID]
        let start: Date
    }

    /// The extension says nothing about a tab that has just gone quiet.
    private nonisolated static let patience: TimeInterval = 8

    private func updateHandoffs(now: Date) {
        for app in apps where browsers[app.id] != nil {
            guard let move = neededMove(of: app), movesTabByTab(app, from: move.native) else { handoffs[app.id] = nil; continue }
            if handoffs[app.id] == nil {
                guard let tap = orders.routes[.app(app.id)] else { continue }
                let leaving = (browsers[app.id] ?? []).filter { separateSpeaker(of: $0) == move.native }
                let held = leaving.compactMap { tab in orders.tabs[tab.id].map { (tab.id, $0) } }.filter { $0.1 != move.native }
                handoffs[app.id] = Handoff(source: tap.source, held: Dictionary(uniqueKeysWithValues: held), start: now)
            }
            let wanted = movedTabs
            let missing = tabsInside(app.id).filter { tab in
                tab.isPlaying && !(obeyed.contains(tab.id) && orders.tabs[tab.id] == wanted[tab.id])
            }
            let isLate = now.timeIntervalSince(handoffs[app.id]!.start) > Self.patience
            if missing.isEmpty || isLate && !missing.contains(where: { stuckTabs[$0.id] == .asking }) { handoffs[app.id] = nil }
        }
        handoffs = handoffs.filter { handoff in browsers[handoff.key] != nil && apps.contains { $0.id == handoff.key } }
    }

    /// Nobody reports that a tab said nothing, so this has to be called now and then.
    public func continueHandoffs(now: Date = Date()) {
        if !handoffs.isEmpty { route(now: now) }
    }

    /// One of the tabs that would stay behind can't be moved. Without the tap it would be heard from the
    /// wrong speaker, so nothing changes, and the tabs that were leaving go back.
    private func cancelHandoff(of browser: BoardApp.ID, because tab: BrowserTab.ID, _ reason: StuckReason) {
        guard let handoff = handoffs.removeValue(forKey: browser) else { return }
        let native = apps.first { $0.id == browser }.flatMap { neededMove(of: $0)?.native }
        var leaving: [BrowserTab.ID: Speaker.ID] = [:]
        for other in browsers[browser] ?? [] where separateSpeaker(of: other) == native {
            leaving[other.id] = native
            memory.tabs[other.id] = handoff.held[other.id]
        }
        if reason == .reload { inTheWay[tab] = leaving }
    }

    /// It has to be reloaded before another tab can leave the browser without it.
    public func isInTheWay(_ tab: BrowserTab.ID) -> Bool { inTheWay[tab] != nil }

    // MARK: - Volume

    /// From 0 to `loudest`. Up to 1 it is the speaker's own volume, the same one as in Control Center,
    /// and above that a boost on top of it. A speaker without a volume gets all of it from this app.
    public func volume(of id: Speaker.ID) -> Float {
        guard let hardware = hardwareVolumes[id] else { return memory.levels[id] ?? 1 }
        if hardware.isMuted { return 0 }
        return max(hardware.level, level(of: id) > 1 ? level(of: id) : 0)
    }

    public func setVolume(_ volume: Float, of id: Speaker.ID) {
        guard connected.contains(id) else { return }
        // The slider catches at 100, where the sound is left as it is and needs no tap.
        let volume = abs(volume - 1) < 0.04 ? 1 : max(0, min(Self.loudest, volume))
        if let hardware = hardwareVolumes[id] {
            let wanted = HardwareVolume(level: min(1, volume))
            if hardware != wanted {
                hardwareVolumes[id] = wanted
                settling[id] = Date(timeIntervalSinceNow: 1)
                backend?.setHardwareVolume(wanted.level, of: id)
            }
            memory.levels[id] = volume > 1 ? volume : nil
        } else {
            memory.levels[id] = volume == 1 ? nil : volume
        }
        commit()
    }

    /// What this app does to a speaker's sound. 1 is nothing.
    private func level(of id: Speaker.ID) -> Float {
        let level = memory.levels[id] ?? 1
        return hardwareVolumes[id] == nil ? level : max(1, level)
    }

    /// Someone turned a speaker up or down elsewhere, with the keys or in Control Center. A boost only
    /// makes sense at full volume, so turning it down there ends it.
    public func update(hardwareVolumes volumes: [Speaker.ID: HardwareVolume], now: Date = Date()) {
        settling = settling.filter { $0.value > now }
        var next = volumes
        for id in settling.keys where volumes[id] != nil { next[id] = hardwareVolumes[id] }
        let isNew = Set(next.keys) != Set(hardwareVolumes.keys)
        if next != hardwareVolumes { hardwareVolumes = next }
        let lowered = memory.levels.keys.filter { id in next[id].map { !$0.isMuted && $0.level < 0.99 } ?? false }
        lowered.forEach { memory.levels[$0] = nil }
        if !lowered.isEmpty { commit() } else if isNew { route() }
    }

    // MARK: - The first run

    public var hasPlayingApp: Bool { apps.contains { $0.id != BoardApp.tune && $0.isPlaying } }

    /// An app is heard from a speaker it was put on.
    public var hasMovedApp: Bool {
        permission == .granted && apps.contains { app in
            guard app.id != BoardApp.tune, case let .speaker(id) = memory.placements[app.id] else { return false }
            return id != defaultSpeaker && connected.contains(id)
        }
    }

    public var isBrowserAsking: Bool { stuckTabs.values.contains(.asking) }
    public var hasMovedTab: Bool { memory.tabs.keys.contains(where: arrivedTabs.contains) }

    func offerTune(_ isOffered: Bool) {
        guard isOffered != (tune != nil) else { return }
        memory.placements[BoardApp.tune] = nil
        if isOffered {
            apps.insert(BoardApp(id: BoardApp.tune, name: "Sample tune", isPlaying: false), at: 0)
        } else {
            apps.removeAll { $0.id == BoardApp.tune }
        }
        commit()
    }

    func stopTune() { setTune(isPlaying: false) }

    private func setTune(isPlaying: Bool) {
        guard let index = apps.firstIndex(where: { $0.id == BoardApp.tune }), apps[index].isPlaying != isPlaying else { return }
        apps[index].isPlaying = isPlaying
        if !isPlaying { memory.placements[BoardApp.tune] = nil }
        commit()
    }

    // MARK: - What the person does

    /// The tune starts in the hand that takes it.
    public func pickUp(_ item: BoardItem) {
        if item == .app(BoardApp.tune) { setTune(isPlaying: true) }
    }

    public func canMove(_ item: BoardItem, to target: Placement) -> Bool {
        switch target {
        case let .speaker(id): connected.contains(id)
        case .everythingElse: if case .app = item { true } else { false }
        }
    }

    public func move(_ item: BoardItem, to target: Placement) {
        guard canMove(item, to: target) else { return }
        for tab in inTheWay.keys { stuckTabs[tab] = nil }
        inTheWay = [:]
        switch (item, target) {
        case let (.everythingElse, .speaker(id)):
            defaultSpeaker = id
            backend?.setDefaultSpeaker(id)
        case let (.app(app), _):
            memory.placements[app] = target
        case let (.tab(id), .speaker(speaker)):
            guard let tab = tab(id) else { return }
            stuckTabs[id] = nil
            arrivedTabs.remove(id)
            memory.tabs[id] = speaker == self.speaker(ofBrowser: tab.browser) ? nil : speaker
        case (.everythingElse, .everythingElse), (.tab, .everythingElse):
            return
        }
        // A browser that is put on a tab's speaker takes the tab in, and from then on along.
        for tab in browsers.values.joined() where item == .everythingElse || item == .app(tab.browser) {
            if memory.tabs[tab.id] == speaker(ofBrowser: tab.browser) { memory.tabs[tab.id] = nil }
        }
        commit()
    }

    /// For a tab that could not be moved because it was open before the extension. It starts again on
    /// the speaker it was meant for, and the tabs that waited for it go to theirs.
    public func reload(_ id: BrowserTab.ID) {
        var speakers = inTheWay.removeValue(forKey: id) ?? [:]
        if let speaker = wantedSpeakers.removeValue(forKey: id) { speakers[id] = speaker }
        guard !speakers.isEmpty else { return }
        stuckTabs[id] = nil
        for (id, speaker) in speakers {
            guard let tab = tab(id) else { continue }
            memory.tabs[id] = speaker == self.speaker(ofBrowser: tab.browser) ? nil : speaker
        }
        // First, so that the old page is not asked to move once more.
        backend?.reloadTab(id)
        commit()
    }

    private func commit() {
        save(memory)
        route()
    }

    private func route(now: Date = Date()) {
        updateHandoffs(now: now)
        let next = (routes: routes, tabs: movedTabs)
        obeyed = obeyed.filter { next.tabs[$0] != nil && next.tabs[$0] == orders.tabs[$0] }
        orders = next
        backend?.setRoutes(next.routes)
        backend?.setTabs(next.tabs)
        backend?.setTune(tune.flatMap { tune in
            guard tune.isPlaying, let speaker = speaker(of: tune) else { return nil }
            return TuneSound(speaker: speaker, gain: VolumeTaper.gain(position: level(of: speaker)))
        })
    }

    // MARK: - What the Mac reports

    public func update(speakers: [Speaker], defaultSpeaker: Speaker.ID?) {
        var remembered = memory
        for speaker in speakers {
            if let index = remembered.speakers.firstIndex(where: { $0.id == speaker.id }) {
                remembered.speakers[index] = speaker
            } else {
                remembered.speakers.append(speaker)
            }
        }
        let connected = Set(speakers.map(\.id))
        guard remembered != memory || connected != self.connected || defaultSpeaker != self.defaultSpeaker else { return }
        memory = remembered
        self.connected = connected
        self.defaultSpeaker = defaultSpeaker
        commit()
    }

    public func update(apps: [BoardApp]) {
        let apps = [tune].compactMap(\.self) + apps
        guard apps != self.apps else { return }
        self.apps = apps
        route()
    }

    /// `tabs` is nil when the browser is closed or lost the extension.
    public func update(tabs: [BrowserTab]?, of browser: BoardApp.ID) {
        guard tabs != browsers[browser] else { return }
        let isNew = browsers[browser] == nil
        browsers[browser] = tabs
        stuckTabs = stuckTabs.filter { tab($0.key) != nil }
        wantedSpeakers = wantedSpeakers.filter { stuckTabs[$0.key] != nil }
        inTheWay = inTheWay.filter { stuckTabs[$0.key] != nil }
        arrivedTabs = arrivedTabs.filter { tab($0) != nil }
        // Tabs that were closed are not coming back. Another session's tabs might belong to a
        // profile that has not reported yet, so those stay.
        let open = Set((tabs ?? []).map(\.id)), sessions = Set(open.map(Self.session))
        let closed = memory.tabs.keys.filter { sessions.contains(Self.session(of: $0)) && !open.contains($0) }
        closed.forEach { memory.tabs[$0] = nil }
        if !closed.isEmpty { save(memory) }
        if isNew || !closed.isEmpty || !memory.tabs.isEmpty { route() }
    }

    private static func session(of tab: BrowserTab.ID) -> Substring { tab.prefix { $0 != ":" } }

    /// The extension heard from the page that its sound is on the speaker now.
    public func tabMoved(_ id: BrowserTab.ID) {
        guard tab(id) != nil else { return }
        // Also after someone reloaded it in the browser.
        stuckTabs[id] = nil
        wantedSpeakers[id] = nil
        inTheWay[id] = nil
        arrivedTabs.insert(id)
        guard orders.tabs[id] != nil else { return }
        obeyed.insert(id)
        continueHandoffs()
    }

    /// The tab's sound could not be moved, so the tab goes back to its browser.
    public func tabIsStuck(_ id: BrowserTab.ID, _ reason: StuckReason) {
        // Without an order this is an answer to an earlier one.
        guard let tab = tab(id), let speaker = movedTabs[id] else { return }
        stuckTabs[id] = reason
        arrivedTabs.remove(id)
        obeyed.remove(id)
        guard reason != .asking else { return }
        if separateSpeaker(of: tab) == nil, handoffs[tab.browser] != nil {
            cancelHandoff(of: tab.browser, because: id, reason)
        } else {
            wantedSpeakers[id] = reason == .reload ? speaker : nil
            memory.tabs[id] = nil
        }
        commit()
    }

    public func update(permission: CapturePermission) {
        guard permission != self.permission else { return }
        self.permission = permission
    }
}
