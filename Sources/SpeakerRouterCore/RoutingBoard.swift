import Foundation
import Observation

/// An output device as the board shows it. `id` is the Core Audio device UID, which survives
/// unplugging and restarts.
public struct Speaker: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var name: String
    public var symbol: String
    public var hasVolume: Bool

    public init(id: String, name: String, symbol: String, hasVolume: Bool) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.hasVolume = hasVolume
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
}

/// Sound that has to be moved or turned down, and so needs a tap.
public struct Route: Equatable, Sendable {
    public var speaker: Speaker.ID
    public var volume: Float
}

public struct BoardRow: Identifiable, Equatable, Sendable {
    public var speaker: Speaker
    public var isConnected: Bool
    public var hasEverythingElse: Bool
    /// Apps that play here because "Everything else" is here, then apps that were put here.
    public var apps: [BoardApp]
    public var id: Speaker.ID { speaker.id }
}

public enum CapturePermission: Sendable {
    case granted, undetermined, denied
}

@MainActor
public protocol RoutingBackend: AnyObject {
    func setDefaultSpeaker(_ id: Speaker.ID)
    func setRoutes(_ routes: [BoardApp.ID: Route])
    func volume(ofSpeaker id: Speaker.ID) -> Float?
    func setVolume(_ volume: Float, ofSpeaker id: Speaker.ID)
    func requestPermission()
}

/// Everything the board knows: which speakers exist, which apps make sound, and who goes where.
/// "Everything else" is the Mac's default output, so moving it is the same as choosing an output in
/// Control Center, and apps nobody placed never pass through this app at all.
@MainActor
@Observable
public final class RoutingBoard {
    /// What is remembered between launches.
    public struct Memory: Codable, Equatable, Sendable {
        /// Every speaker seen so far, in the order it was first seen, so rows never change places.
        public var speakers: [Speaker] = []
        public var placements: [BoardApp.ID: Placement] = [:]
        public var volumes: [BoardApp.ID: Float] = [:]
        public init() {}
    }

    public private(set) var connected: Set<Speaker.ID> = []
    public private(set) var defaultSpeaker: Speaker.ID?
    public private(set) var apps: [BoardApp] = []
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

        // An unplugged speaker keeps its row only while an app is waiting for it.
        let awaited = Set(apps.compactMap { app -> Speaker.ID? in
            guard case let .speaker(id) = memory.placements[app.id] else { return nil }
            return connected.contains(id) ? nil : id
        })
        return memory.speakers.filter { connected.contains($0.id) || awaited.contains($0.id) }.map { speaker in
            let group = here[speaker.id] ?? ([], [])
            return BoardRow(speaker: speaker, isConnected: connected.contains(speaker.id),
                            hasEverythingElse: speaker.id == home, apps: group.following + group.placed)
        }
    }

    public var hasPlacements: Bool {
        apps.contains { !followsEverythingElse($0) }
    }

    public func volume(of app: BoardApp.ID) -> Float { memory.volumes[app] ?? 1 }

    /// Taps are needed only for sound that would otherwise come out somewhere else or too loud.
    public var routes: [BoardApp.ID: Route] {
        var routes: [BoardApp.ID: Route] = [:]
        for app in apps {
            guard let target = speaker(of: app) else { continue }
            let native = app.ownSpeaker ?? defaultSpeaker
            let volume = volume(of: app.id)
            if target != native || volume < 0.999 {
                routes[app.id] = Route(speaker: target, volume: volume)
            }
        }
        return routes
    }

    // MARK: - What the person does

    public func canMove(_ item: BoardItem, to target: Placement) -> Bool {
        switch target {
        case let .speaker(id): connected.contains(id)
        case .everythingElse: item != .everythingElse
        }
    }

    public func move(_ item: BoardItem, to target: Placement) {
        guard canMove(item, to: target) else { return }
        switch (item, target) {
        case let (.everythingElse, .speaker(id)):
            defaultSpeaker = id
            backend?.setDefaultSpeaker(id)
        case let (.app(app), _):
            memory.placements[app] = target
        case (.everythingElse, .everythingElse):
            return
        }
        commit()
    }

    public func setVolume(_ volume: Float, of app: BoardApp.ID) {
        let volume = max(0, min(1, volume))
        memory.volumes[app] = volume < 0.999 ? volume : nil
        commit()
    }

    private func commit() {
        save(memory)
        backend?.setRoutes(routes)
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
        guard apps != self.apps else { return }
        self.apps = apps
        backend?.setRoutes(routes)
    }

    public func update(permission: CapturePermission) {
        guard permission != self.permission else { return }
        self.permission = permission
    }
}
