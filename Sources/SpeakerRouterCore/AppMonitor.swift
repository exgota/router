import AppKit
import CoreAudio

/// Finds the apps that make sound. Browser tabs and other helper processes count as the app that
/// started them.
@MainActor
final class AppMonitor {
    struct Entry: Equatable {
        let app: BoardApp
        let processObjectIDs: [AudioObjectID]
    }

    /// Apps heard since they were launched. They stay listed between songs, until they quit.
    private var heard: [BoardApp.ID: Set<pid_t>] = [:]
    /// When an app was first seen playing somewhere other than the default output.
    private var elsewhereSince: [BoardApp.ID: (speaker: Speaker.ID, date: Date)] = [:]

    /// An app needs a moment to follow a new default output. Until then its old speaker is not a
    /// choice it made.
    func defaultSpeakerChanged() { elsewhereSince.removeAll() }

    /// `browsers` have the extension. Their tabs can be on any speaker, so what the process plays on
    /// says nothing about the browser.
    func entries(placed: Set<BoardApp.ID>, browsers: Set<BoardApp.ID>, defaultSpeaker: Speaker.ID?) -> [Entry]? {
        guard let objectIDs = try? AudioObjectID.readProcessList() else { return nil }

        struct Group {
            var identity: ProcessIdentity.Identity
            var pids: Set<pid_t> = []
            var objects: [AudioObjectID] = []
            var isPlaying = false
            var speakers: Set<Speaker.ID> = []
        }
        var groups: [BoardApp.ID: Group] = [:]
        for object in objectIDs {
            guard let pid = try? object.readProcessPID(), let identity = Self.identity(for: pid) else { continue }
            var group = groups[identity.key] ?? Group(identity: identity)
            group.pids.insert(pid)
            group.objects.append(object)
            if object.readProcessIsRunningOutput() {
                group.isPlaying = true
                let devices = (try? object.readArray(kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput,
                                                     of: AudioObjectID.self)) ?? []
                group.speakers.formUnion(devices.compactMap { try? $0.readDeviceUID() })
            }
            groups[identity.key] = group
        }

        heard = heard.filter { groups[$0.key]?.pids.isDisjoint(with: $0.value) == false }
        elsewhereSince = elsewhereSince.filter { groups[$0.key] != nil }

        var entries: [Entry] = []
        for (key, group) in groups {
            if group.isPlaying, group.identity.isRegular { heard[key] = group.pids }
            guard group.isPlaying || heard[key] != nil || placed.contains(key) else { continue }
            let own = browsers.contains(key) ? nil
                : ownSpeaker(of: key, playingOn: group.speakers, defaultSpeaker: defaultSpeaker)
            let app = BoardApp(id: key, name: group.identity.name, isPlaying: group.isPlaying, ownSpeaker: own)
            entries.append(Entry(app: app, processObjectIDs: group.objects.sorted()))
        }
        // By name, so an icon never moves just because it went quiet.
        return entries.sorted { $0.app.name.localizedCaseInsensitiveCompare($1.app.name) == .orderedAscending }
    }

    private func ownSpeaker(of key: BoardApp.ID, playingOn speakers: Set<Speaker.ID>,
                            defaultSpeaker: Speaker.ID?) -> Speaker.ID? {
        guard speakers.count == 1, let speaker = speakers.first else {
            return speakers.isEmpty ? settled(key) : nil
        }
        guard speaker != defaultSpeaker else {
            elsewhereSince[key] = nil
            return nil
        }
        if elsewhereSince[key]?.speaker != speaker { elsewhereSince[key] = (speaker, Date()) }
        return settled(key)
    }

    private func settled(_ key: BoardApp.ID) -> Speaker.ID? {
        guard let since = elsewhereSince[key], Date().timeIntervalSince(since.date) > 2.5 else { return nil }
        return since.speaker
    }

    // MARK: - Which app a process belongs to

    private static func identity(for pid: pid_t) -> ProcessIdentity.Identity? {
        guard pid != ProcessInfo.processInfo.processIdentifier else { return nil }
        return ProcessIdentity.identity(
            pid: pid,
            executablePath: ProcessIdentity.executablePath(for: pid),
            process: runningProcess(pid),
            owner: runningProcess(responsiblePID(for: pid)),
            ownBundleID: Bundle.main.bundleIdentifier
        )
    }

    private static func runningProcess(_ pid: pid_t) -> ProcessIdentity.RunningProcess? {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return nil }
        return .init(pid: app.processIdentifier, bundleID: app.bundleIdentifier, bundlePath: app.bundleURL?.path,
                     name: app.localizedName, isRegular: app.activationPolicy == .regular)
    }

    private typealias ResponsiblePIDFunction = @convention(c) (pid_t) -> pid_t

    /// Private but stable since macOS 10.14. Without it a browser shows up as its helper process.
    private static let responsiblePIDFunction: ResponsiblePIDFunction? = {
        guard let symbol = dlsym(dlopen(nil, RTLD_NOW), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: ResponsiblePIDFunction.self)
    }()

    private static func responsiblePID(for pid: pid_t) -> pid_t {
        let owner = responsiblePIDFunction?(pid) ?? pid
        return owner > 0 ? owner : pid
    }
}
