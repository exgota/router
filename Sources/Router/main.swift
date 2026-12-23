import AppKit
import ServiceManagement
import RouterCore

/// `--demo` fills the panel with pretend speakers and apps and leaves the Mac's sound alone.
/// `--snapshots FOLDER` writes pictures of the demo's states and quits.
@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let memoryKey = "routing"
    private static let firstRunKey = "firstRun"
    private let arguments = CommandLine.arguments
    private var isDemo: Bool { arguments.contains("--demo") }
    private var board: RoutingBoard!
    private var router: CoreAudioRouter?
    private var demo: DemoBackend?
    private var panel: PanelController?
    private var firstRun: FirstRun?
    private var updates: Updates?
    private let loginItem = NSMenuItem(title: "Open at Login", action: #selector(toggleLoginItem), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let index = arguments.firstIndex(of: "--snapshots"), arguments.indices.contains(index + 1) {
            Snapshots.write(to: URL(fileURLWithPath: arguments[index + 1]))
            exit(0)
        }
        Task {
            await Relocation.waitForOldCopy()
            start()
        }
    }

    private func start() {
        // Two copies would fight over the same apps. The one already running wins.
        let copies = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        if copies.contains(where: { $0.processIdentifier != getpid() && kill($0.processIdentifier, 0) == 0 }) { exit(0) }
        // macOS may otherwise quit an app without windows when it wants its memory back.
        ProcessInfo.processInfo.disableSuddenTermination()
        ProcessInfo.processInfo.disableAutomaticTermination("Keeps apps on their speakers")

        if isDemo {
            board = RoutingBoard()
            demo = DemoBackend(board: board)
        } else {
            let stored = UserDefaults.standard.data(forKey: Self.memoryKey)
            let memory = stored.flatMap { try? JSONDecoder().decode(RoutingBoard.Memory.self, from: $0) }
            board = RoutingBoard(memory: memory ?? .init()) { memory in
                UserDefaults.standard.set(try? JSONEncoder().encode(memory), forKey: Self.memoryKey)
            }
            router = CoreAudioRouter(board: board) { Relocation.restart() }
            router?.start()
            if !Relocation.isNeeded {
                BrowserSetup.refresh()
                updates = Updates()
                updates?.start()
            }
            let step = UserDefaults.standard.string(forKey: Self.firstRunKey).flatMap(FirstRun.Step.init)
            firstRun = FirstRun(board: board, step: step, hasChrome: {
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") != nil
            }) { UserDefaults.standard.set($0.rawValue, forKey: Self.firstRunKey) }
        }
        panel = PanelController(board: board, firstRun: firstRun, updates: updates, menu: makeMenu()) { [weak self] in
            self?.router?.isWatched = $0
        }
        // The first time nobody knows yet that there is an icon in the menu bar. It needs a moment to
        // get its place there.
        if arguments.contains("--open") || Relocation.isNeeded || firstRun.map({ $0.step != .finished }) == true {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.panel?.show() }
        }
    }

    /// Opened again from the Finder or Spotlight, for example because the icon cannot be found.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        panel?.show()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) { router?.stop() }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        loginItem.target = self
        menu.addItem(loginItem)
        if updates != nil {
            let item = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Router", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        return menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func checkForUpdates() { updates?.check() }

    @objc private func toggleLoginItem() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

if BrowserRelay.isWanted(CommandLine.arguments) { BrowserRelay.run() }
if PermissionCheck.isWanted(CommandLine.arguments) { PermissionCheck.run() }
let application = NSApplication.shared
application.setActivationPolicy(.accessory)
let delegate = ApplicationDelegate()
application.delegate = delegate
application.run()
