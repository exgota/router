import AppKit
import CoreAudio
import os

/// Connects the board to the Mac: reports speakers and apps to it, and keeps one tap alive for
/// everything whose sound has to go somewhere else.
@MainActor
public final class CoreAudioRouter: RoutingBackend {
    private static let logger = Logger(subsystem: "com.exgota.router", category: "Router")

    private let board: RoutingBoard
    private let monitor = AppMonitor()
    private var devices: [Speaker.ID: SpeakerMonitor.Device] = [:]
    private var processes: [BoardApp.ID: [AudioObjectID]] = [:]
    private var playing: Set<BoardApp.ID> = []
    private var routes: [Route.Key: Route] = [:]
    private var taps: [Route.Key: ProcessTap] = [:]
    private var browserLink: BrowserLink?
    private let tune = SampleTune()
    private var listeners: [HALListener] = []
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
                                  onStuck: { [board] in board.tabIsStuck($0, $1) },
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
        devices = Dictionary(found.map { ($0.speaker.id, $0) }, uniquingKeysWith: { first, _ in first })
        let defaultSpeaker = SpeakerMonitor.defaultSpeaker()
        if defaultSpeaker != board.defaultSpeaker { monitor.defaultSpeakerChanged() }
        board.update(speakers: found.map(\.speaker), defaultSpeaker: defaultSpeaker)

        let kept = Set(board.memory.placements.keys).union(board.memory.volumes.keys)
            .union(board.browsers.filter { !$0.value.isEmpty }.keys)
        if let entries = monitor.entries(placed: kept, browsers: Set(board.browsers.keys), defaultSpeaker: defaultSpeaker) {
            processes = Dictionary(uniqueKeysWithValues: entries.map { ($0.app.id, $0.processObjectIDs) })
            playing = Set(entries.filter(\.app.isPlaying).map(\.app.id))
            board.update(apps: entries.map(\.app))
        }
        synchronizeTaps()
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

    public func setTabs(_ sounds: [BrowserTab.ID: TabSound]) {
        browserLink?.send(sounds.compactMapValues { sound in
            devices[sound.speaker].map { .init(speaker: $0.fullName, gain: sound.gain) }
        })
    }

    public func setTune(_ sound: TabSound?) { tune.play(sound) }

    public func volume(ofSpeaker id: Speaker.ID) -> Float? {
        devices[id].flatMap { SpeakerMonitor.volume(of: $0.output.id) }
    }

    public func setVolume(_ volume: Float, ofSpeaker id: Speaker.ID) {
        guard let device = devices[id] else { return }
        SpeakerMonitor.setVolume(max(0, min(1, volume)), of: device.output.id)
    }

    public func requestPermission() {
        hasAskedForPermission = true
        AudioCapturePermission.request { [weak self] _ in
            Task { @MainActor in self?.synchronizeTaps() }
        }
    }

    // MARK: - Taps

    private func synchronizeTaps() {
        for (key, tap) in taps where routes[key] == nil || processes[key.app] == nil {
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
            guard let processIDs = processes[key.app], let device = devices[route.speaker] else { continue }
            if let tap = taps[key], tap.processObjectIDs == processIDs, tap.output == device.output,
               tap.source == route.source,
               !tap.isHeld, !tap.isSilent, tap.isAlive {
                tap.volume = route.volume
                tap.updatePlaybackState(isPlaying: playing.contains(key.app))
            } else {
                install(key, processIDs: processIDs, route: route, output: device.output)
            }
        }
    }

    /// The new tap starts before the old one goes, so the app is never heard from its native output
    /// in between.
    private func install(_ key: Route.Key, processIDs: [AudioObjectID], route: Route, output: ProcessTap.Output) {
        let old = taps[key]
        let tap = ProcessTap(processObjectIDs: processIDs, source: route.source, output: output, volume: route.volume)
        if let old {
            tap.rampInFromSilence()
            if old.isSilent { tap.health = old.health }
        }
        do {
            try tap.activate()
        } catch {
            Self.logger.error("Tap for \(key.app, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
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
        tap.updatePlaybackState(isPlaying: playing.contains(key.app))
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
