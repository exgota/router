import AppKit
import ServiceManagement
import SpeakerRouterCore

/// `--demo` fills the panel with pretend speakers and apps and leaves the Mac's sound alone.
/// `--snapshots FOLDER` writes pictures of the demo's states and quits.
@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let memoryKey = "routing"
    private let arguments = CommandLine.arguments
    private var isDemo: Bool { arguments.contains("--demo") }
    private var board: RoutingBoard!
    private var router: CoreAudioRouter?
    private var demo: DemoBackend?
    private var panel: PanelController?
    private let loginItem = NSMenuItem(title: "Open at Login", action: #selector(toggleLoginItem), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let index = arguments.firstIndex(of: "--snapshots"), arguments.indices.contains(index + 1) {
            Snapshots.write(to: URL(fileURLWithPath: arguments[index + 1]))
            exit(0)
        }
        // Two copies would fight over the same apps. The one already running wins.
        let copies = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        if copies.contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) { exit(0) }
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
            router = CoreAudioRouter(board: board)
            router?.start()
            BrowserSetup.refresh()
        }
        panel = PanelController(board: board, menu: makeMenu()) { [weak self] in self?.router?.isWatched = $0 }
        if arguments.contains("--open") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.panel?.show() } }
    }

    func applicationWillTerminate(_ notification: Notification) { router?.stop() }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Speaker Router", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        return menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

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
let application = NSApplication.shared
application.setActivationPolicy(.accessory)
let delegate = ApplicationDelegate()
application.delegate = delegate
application.run()
