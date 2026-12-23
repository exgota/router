import AppKit
import ServiceManagement
import RouterCore
import SwiftUI

/// The menu bar icon and the panel under it.
@MainActor
final class PanelController: NSObject {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    private final class HostingView: NSHostingView<AnyView> {
        /// The first click on the panel should already pick something up.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    /// Room around the panel for its shadow and for an icon dragged past the edge.
    private static let margin: CGFloat = 48

    private let board: RoutingBoard
    private let firstRun: FirstRun?
    private let updates: Updates?
    private let onVisibilityChange: (Bool) -> Void
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu: NSMenu
    /// Still there while it fades out.
    private var panel: Panel?
    private let presence = Presence()
    private var monitors: [Any] = []
    private var boardHeight: CGFloat = 0
    private var setupWindow: BrowserSetupWindow?

    init(board: RoutingBoard, firstRun: FirstRun?, updates: Updates?, menu: NSMenu, onVisibilityChange: @escaping (Bool) -> Void) {
        self.board = board
        self.firstRun = firstRun
        self.updates = updates
        self.menu = menu
        self.onVisibilityChange = onVisibilityChange
        super.init()
        // Without a name macOS forgets where the icon was, and may leave it out.
        statusItem.autosaveName = "Router"
        statusItem.isVisible = true
        let image = NSImage(systemSymbolName: "hifispeaker.2", accessibilityDescription: "Router")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.target = self
        statusItem.button?.action = #selector(clicked)
        statusItem.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
    }

    @objc private func clicked() {
        let isSecondary = NSApp.currentEvent.map { $0.type == .rightMouseDown || $0.modifierFlags.contains(.control) }
        if isSecondary == true {
            hide()
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            presence.isShown ? hide() : show()
        }
    }

    /// `isPinned` keeps the panel open while someone plays something in another app, or answers macOS.
    private var isPinned: Bool { firstRun.map { $0.step != .finished } ?? false }

    func show() {
        guard !presence.isShown, let (anchor, screen) = place else { return }
        panel?.orderOut(nil)
        let view = PanelView(board: board, firstRun: firstRun, updates: updates, act: { [weak self] in self?.act($0) },
                             setUpBrowser: { [weak self] in self?.setUp($0) },
                             heightChanged: { [weak self] in self?.boardHeight = $0 }, close: { [weak self] in self?.hide() })
        // As tall as the screen allows, because rows and drawers come and go. The empty part is
        // transparent.
        let height = anchor.minY - 6 - screen.minY
        let width = BoardLayout.width + 2 * Self.margin
        let x = min(max(anchor.midX - BoardLayout.width / 2, screen.minX + 8), screen.maxX - BoardLayout.width - 8)
        let frame = NSRect(x: x - Self.margin, y: anchor.minY - 6 - height, width: width, height: height)

        // It grows out of the icon it belongs to.
        let content = PresentedView(presence: presence, corner: UnitPoint(x: (anchor.midX - x) / BoardLayout.width, y: 0)) {
            view.shadow(color: .black.opacity(0.38), radius: 16, y: 8)
        }
        .padding(.horizontal, Self.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

        let panel = Panel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.title = "Router"
        panel.contentView = HostingView(rootView: AnyView(content))
        self.panel = panel
        onVisibilityChange(true)
        panel.makeKeyAndOrderFront(nil)
        withAnimation(Style.appear) { presence.isShown = true }
        statusItem.button?.highlight(true)
        watchForClicksOutside()
    }

    /// Under the icon. A full menu bar hides icons behind the notch, and then the panel opens at the
    /// top right. Nil on a Mac without a screen.
    private var place: (anchor: NSRect, screen: NSRect)? {
        if let button = statusItem.button, let window = button.window, let screen = window.screen {
            let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
            let isBehindNotch = screen.auxiliaryTopRightArea.map { anchor.minX < $0.minX && anchor.maxX > (screen.auxiliaryTopLeftArea?.maxX ?? 0) }
            if screen.frame.intersects(anchor), isBehindNotch != true { return (anchor, screen.visibleFrame) }
        }
        guard let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return nil }
        return (NSRect(x: screen.maxX, y: screen.maxY, width: 0, height: 0), screen)
    }

    func hide() {
        guard presence.isShown, let panel else { return }
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        panel.ignoresMouseEvents = true
        withAnimation(Style.disappear) {
            presence.isShown = false
        } completion: { [weak self] in
            panel.orderOut(nil)
            if self?.panel === panel { self?.panel = nil }
        }
        statusItem.button?.highlight(false)
        onVisibilityChange(false)
        firstRun?.panelClosed()
    }

    private func iconContains(_ point: NSPoint) -> Bool {
        guard let button = statusItem.button, let window = button.window else { return false }
        return window.convertToScreen(button.convert(button.bounds, to: nil)).insetBy(dx: -2, dy: -4).contains(point)
    }

    private func watchForClicksOutside() {
        let events: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let outside = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in
            Task { @MainActor in
                // The icon closes the panel itself. Closing it here as well would make that click open it again.
                guard let self, !self.isPinned, !self.iconContains(NSEvent.mouseLocation) else { return }
                self.hide()
            }
        }) { monitors.append(outside) }
        // The transparent margin belongs to this window, but a click there is still a click outside.
        if let inside = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            guard let self, let panel, event.window === panel else { return event }
            let point = event.locationInWindow
            let isOnBoard = point.x >= Self.margin && point.x <= panel.frame.width - Self.margin
                && point.y >= panel.frame.height - boardHeight
            if isOnBoard { return event }
            if !isPinned { hide() }
            return nil
        }) { monitors.append(inside) }
    }

    // MARK: - What the strip offers

    private func act(_ action: Notice.Action) {
        switch action {
        case .askPermission: board.backend?.requestPermission()
        case .openPermissionSettings: openSettings("Privacy_AudioCapture")
        case .connectChrome: setUp("com.google.Chrome")
        case .skip: firstRun?.skip()
        case .openAtLogin: attempt { try SMAppService.mainApp.register() }
        case .moveToApplications: attempt { try Relocation.moveToApplications() }
        case .restart: updates?.restart()
        }
    }

    private func openSettings(_ pane: String) {
        if !isPinned { hide() }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }

    private func setUp(_ browser: BoardApp.ID) {
        attempt {
            try BrowserSetup.install(for: browser)
            hide()
            setupWindow?.close()
            setupWindow = BrowserSetupWindow(board: board, browser: browser) { [weak self] in self?.show() }
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { NSAlert(error: error).runModal() }
    }
}

@MainActor
@Observable
private final class Presence {
    var isShown = false
}

/// Comes and goes quickly, from the icon and back to it.
private struct PresentedView<Content: View>: View {
    let presence: Presence
    let corner: UnitPoint
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        content
            .scaleEffect(presence.isShown || reducesMotion ? 1 : 0.94, anchor: corner)
            .opacity(presence.isShown ? 1 : 0)
    }
}

/// The board with whatever its strip has to say.
private struct PanelView: View {
    let board: RoutingBoard
    let firstRun: FirstRun?
    let updates: Updates?
    let act: (Notice.Action) -> Void
    let setUpBrowser: (BoardApp.ID) -> Void
    let heightChanged: (CGFloat) -> Void
    let close: () -> Void
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        BoardView(board: board, notice: notice, hint: hint, opened: opened, act: {
            act($0)
            opensAtLogin = SMAppService.mainApp.status == .enabled
        }, setUpBrowser: setUpBrowser, heightChanged: heightChanged, close: close)
    }

    private var notice: Notice? {
        if Relocation.isNeeded { return .misplaced }
        if board.connected.isEmpty { return .noSpeaker }
        if let guide = firstRun?.guide { return .guide(guide, opensAtLogin: opensAtLogin) }
        return .permission(board.permission) ?? updates?.readyVersion.map(Notice.update)
    }

    private var hint: BoardApp.ID? {
        switch firstRun?.guide {
        case .tune: BoardApp.tune
        case .app: board.apps.first { $0.isPlaying && $0.id != BoardApp.tune }?.id
        default: nil
        }
    }

    private var opened: BoardView.Opened? {
        firstRun?.step == .tab ? .browser("com.google.Chrome") : nil
    }
}
