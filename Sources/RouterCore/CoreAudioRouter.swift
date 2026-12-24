import AppKit
import CoreAudio
import os

/// Connects the board to the Mac: reports speakers and apps to it, and keeps one tap alive for
/// everything whose sound has to go somewhere else or be louder or quieter.
@MainActor
public final class CoreAudioRouter: RoutingBackend {
    private static let logger = Logger(subsystem: "com.exgota.router", category: "Router")

    private let board: RoutingBoard
    private let monitor = AppMonitor()
    private var devices: [Speaker.ID: SpeakerMonitor.Device] = [:]
    private var processes: [BoardApp.ID: [AudioObjectID]] = [:]
    /// This app, as Core Audio knows it.
    private var ownProcess: AudioObjectID?
    /// Where every app that plays is heard without this one.
    private var playing: [BoardApp.ID: Set<Speaker.ID>] = [:]
    /// Tabs that play, but not on their speaker, and since when.
    private var astray: [BrowserTab.ID: Date] = [:]
    private var routes: [Route.Key: Route] = [:]
    private var taps: [Route.Key: ProcessTap] = [:]
    private var browserLink: BrowserLink?
    private let tune = SampleTune()
    private var listeners: [HALListener] = []
    private var volumeListeners: [Speaker.ID: [HALListener]] = [:]
    private var wakeObserver: (any NSObjectProtocol)?
    private var pollTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var failures = 0
    private var hasAskedForPermission = false

    /// The panel is open, so changes should show up quickly.
    public var isWatched = false {
        didSet { if isWatched, !oldValue { startPolling() } }
    }

    /// It was switched on in System Settings after all, but only a new process can use it.
    private let needsRestart: () -> Void

    public init(board: RoutingBoard, needsRestart: @escaping () -> Void) {
        self.board = board
        self.needsRestart = needsRestart
        board.backend = self
    }

    public func start() {
        // Never take a device exclusively, and never keep the Mac awake.
        try? AudioObjectID.system.write(kAudioHardwarePropertySleepingIsAllowed, value: UInt32(1))
        installListeners()
        browserLink = BrowserLink(onTabs: { [board] browser, tabs in board.update(tabs: tabs, of: browser) },
                                  onStuck: { [board] tab, reason, problem in
                                      Self.logger.notice("Tab \(tab, privacy: .public) is stuck: \(problem, privacy: .public)")
                                      board.tabIsStuck(tab, reason)
                                  },
                                  onMoved: { [board] in board.tabMoved($0) })
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.scheduleRefresh() } }
        refresh()
        startPolling()
    }

    /// Gives every app its native output back.
    public func stop() {
        pollTask?.cancel()
        for tap in taps.values { tap.invalidate() }
        taps.removeAll()
    }

    private func installListeners() {
        let selectors = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice,
                         kAudioHardwarePropertyProcessObjectList]
        listeners = selectors.map { selector in
            AudioObjectID.system.listen(selector) { [weak self] in Task { @MainActor in self?.scheduleRefresh() } }
        }
        listeners.append(AudioObjectID.system.listen(kAudioHardwarePropertyServiceRestarted) { [weak self] in
            Task { @MainActor in self?.audioServiceRestarted() }
        })
    }

    /// Every object from before the restart is gone, including the taps.
    private func audioServiceRestarted() {
        for tap in taps.values { tap.invalidate() }
        taps.removeAll()
        volumeListeners = [:]
        ownProcess = nil
        installListeners()
        refresh()
    }

    /// Core Audio reports nothing when a process starts or stops playing, so that is polled.
    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                // That can only change while System Settings is open.
                if self?.board.permission == .denied, Self.isSettingsOpen, await PermissionCheck.isGranted() {
                    self?.needsRestart()
                    return
                }
                let interval: Duration = self?.isWatched == true ? .milliseconds(500) : .seconds(2)
                try? await Task.sleep(for: interval, tolerance: interval / 4)
            }
        }
    }

    private static var isSettingsOpen: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").isEmpty
    }

    /// One plugged-in speaker sends a burst of notifications.
    private func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    private func refresh() {
        let found = SpeakerMonitor.devices()
        let outputs = devices.mapValues(\.output)
        devices = Dictionary(found.map { ($0.speaker.id, $0) }, uniquingKeysWith: { first, _ in first })
        if devices.mapValues(\.output) != outputs || volumeListeners.isEmpty { listenToVolumes() }
        board.update(hardwareVolumes: devices.compactMapValues { device in
            device.speaker.hasVolume ? SpeakerMonitor.volume(of: device.output.id) : nil
        })
        let defaultSpeaker = SpeakerMonitor.defaultSpeaker()
        if defaultSpeaker != board.defaultSpeaker { monitor.defaultSpeakerChanged() }
        board.update(speakers: found.map(\.speaker), defaultSpeaker: defaultSpeaker)

        let kept = Set(board.memory.placements.keys).union(board.browsers.filter { !$0.value.isEmpty }.keys)
        if let entries = monitor.entries(placed: kept, browsers: Set(board.browsers.keys), defaultSpeaker: defaultSpeaker) {
            processes = Dictionary(uniqueKeysWithValues: entries.map { ($0.app.id, $0.processObjectIDs) })
            playing = Dictionary(uniqueKeysWithValues: entries.filter(\.app.isPlaying).map { ($0.app.id, $0.speakers) })
            board.update(apps: entries.map(\.app))
        }
        checkTabs()
        board.continueHandoffs()
        synchronizeTaps()
    }

    /// The volume keys and Control Center show up on an open slider right away, and end a boost.
    private func listenToVolumes() {
        volumeListeners = devices.filter(\.value.speaker.hasVolume).mapValues { device in
            [SpeakerMonitor.virtualMainVolume, kAudioDevicePropertyMute].map { selector in
                device.output.id.listen(selector, scope: kAudioDevicePropertyScopeOutput) { [weak self] in
                    Task { @MainActor in self?.scheduleRefresh() }
                }
            }
        }
    }

    /// The extension says what it did, and Core Audio what came of it. A tab that is heard while its
    /// browser plays nothing on the tab's speaker did not arrive, whatever the page says.
    private func checkTabs() {
        let moved = board.movedTabs
        astray = astray.filter { moved[$0.key] != nil }
        for (id, speaker) in moved {
            guard let tab = board.tab(id), tab.isPlaying, board.stuckTabs[id] == nil, let speakers = playing[tab.browser],
                  !speakers.contains(speaker)
            else {
                astray[id] = nil
                continue
            }
            // Chrome calls a tab audible for two more seconds after its last sound.
            guard let since = astray[id] else { astray[id] = Date(); continue }
            guard Date().timeIntervalSince(since) > 4 else { continue }
            astray[id] = nil
            Self.logger.notice("Tab \(id, privacy: .public) plays on \(speakers, privacy: .public) and not on \(speaker, privacy: .public)")
            board.tabIsStuck(id, .reload)
        }
    }

    // MARK: - RoutingBackend

    public func setDefaultSpeaker(_ id: Speaker.ID) {
        guard let device = devices[id] else { return }
        monitor.defaultSpeakerChanged()
        do {
            try AudioObjectID.system.write(kAudioHardwarePropertyDefaultOutputDevice, value: device.output.id)
        } catch {
            Self.logger.error("Could not change the default output: \(error.localizedDescription)")
            scheduleRefresh()
        }
    }

    public func setRoutes(_ routes: [Route.Key: Route]) {
        self.routes = routes
        synchronizeTaps()
    }

    public func setTabs(_ tabs: [BrowserTab.ID: Speaker.ID]) {
        browserLink?.send(tabs.compactMapValues { devices[$0]?.fullName })
    }

    public func reloadTab(_ id: BrowserTab.ID) { browserLink?.reload(id) }

    public func setTune(_ sound: TuneSound?) { tune.play(sound) }

    public func setHardwareVolume(_ volume: Float, of id: Speaker.ID) {
        guard let device = devices[id] else { return }
        SpeakerMonitor.setVolume(volume, of: device.output.id)
    }

    public func requestPermission() {
        hasAskedForPermission = true
        AudioCapturePermission.request { [weak self] _ in
            Task { @MainActor in self?.synchronizeTaps() }
        }
    }

    // MARK: - Taps

    private func synchronizeTaps() {
        for (key, tap) in taps where routes[key].flatMap({ tapped(by: key, $0) }) == nil {
            taps[key] = nil
            tap.invalidate()
        }
        guard !routes.isEmpty else { return board.update(permission: .granted) }

        let permission = AudioCapturePermission.current
        board.update(permission: permission)
        guard permission == .granted else {
            if permission == .undetermined, !hasAskedForPermission { requestPermission() }
            return
        }

        for (key, route) in routes {
            guard let processes = tapped(by: key, route), let device = devices[route.speaker] else { continue }
            let source = tapSource(for: key, route: route)
            if let tap = taps[key], tap.processes == processes, tap.output == device.output,
               tap.source == source,
               !tap.isHeld, !tap.isSilent, tap.isAlive {
                tap.volume = route.volume
                tap.updatePlaybackState(isPlaying: isPlaying(key, route))
            } else {
                install(key, processes: processes, source: source, route: route, output: device.output)
            }
        }
    }

    /// Resolves a stream-specific tap source when required by the route (a browser with a pulled-out
    /// tab, or a speaker boost) or when the app's native non-aggregate output stream has more than
    /// two channels (where Core Audio's stereo mixdown attenuates L/R across silent extra channels).
    private func tapSource(for key: Route.Key, route: Route) -> ProcessTap.Source? {
        if let explicit = route.source {
            let stream = devices[explicit]?.output.stereoStream
            return ProcessTap.Source(deviceUID: explicit, stream: stream?.index ?? 0,
                                     left: stream?.left ?? 0, right: stream?.right ?? 1,
                                     fallsBackToMixdown: false)
        }
        guard case let .app(appID) = key else { return nil }
        let nativeID: Speaker.ID? = {
            if let active = playing[appID], active.count == 1 { return active.first }
            return board.defaultSpeaker
        }()
        guard let nativeID, let device = devices[nativeID], !device.isAggregate,
              device.output.stereoStream.channels > 2
        else { return nil }
        let stream = device.output.stereoStream
        return ProcessTap.Source(deviceUID: device.output.uid, stream: stream.index,
                                 left: stream.left, right: stream.right,
                                 fallsBackToMixdown: true)
    }

    /// Nil when there is nothing to tap.
    private func tapped(by key: Route.Key, _ route: Route) -> ProcessTap.Processes? {
        switch key {
        case let .app(id): return processes[id].map { .only($0) }
        case let .speaker(id):
            // What this app plays itself comes from other taps. Taking that too would feed the speaker
            // its own sound.
            ownProcess = ownProcess ?? AudioObjectID.readOwnProcess()
            guard let own = ownProcess else { return nil }
            return .allBut(([own] + route.excluded.flatMap { processes[$0] ?? [] }).sorted(), on: id)
        }
    }

    private func isPlaying(_ key: Route.Key, _ route: Route) -> Bool {
        switch key {
        case let .app(id): playing[id] != nil
        case let .speaker(id): playing.contains { !route.excluded.contains($0.key) && $0.value.contains(id) }
        }
    }

    /// The new tap starts before the old one goes, so the app is never heard from its native output
    /// in between.
    private func install(_ key: Route.Key, processes: ProcessTap.Processes, source: ProcessTap.Source?,
                         route: Route, output: ProcessTap.Output) {
        let old = taps[key]
        let tap = ProcessTap(processes: processes, source: source, output: output, volume: route.volume)
        if let old {
            tap.rampInFromSilence()
            if old.isSilent { tap.health = old.health }
        }
        do {
            try tap.activate()
        } catch {
            Self.logger.error("Tap for \(String(describing: key), privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            // Without the new tap the app is heard from its old speaker, or natively. Both beat silence.
            tap.invalidate()
            if let old, !old.isAlive {
                taps[key] = nil
                old.invalidate()
            }
            return scheduleRetry()
        }
        tap.onOutputResumed = { [weak self] in self?.scheduleRefresh() }
        tap.onBroken = { [weak self] in self?.scheduleRefresh() }
        tap.updatePlaybackState(isPlaying: isPlaying(key, route))
        taps[key] = tap
        failures = 0
        guard let old else { return }
        old.volume = 0
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            old.invalidate()
        }
    }

    private func scheduleRetry() {
        guard retryTask == nil else { return }
        failures += 1
        let delay = TapRebuildPolicy.retryDelay(afterFailures: failures)
        retryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard let self else { return }
            retryTask = nil
            synchronizeTaps()
        }
    }
}
