import AppKit
import SpeakerRouterCore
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
    private static let margin: CGFloat = 56

    private let board: RoutingBoard
    private let onVisibilityChange: (Bool) -> Void
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu: NSMenu
    private var panel: Panel?
    private var monitors: [Any] = []

    init(board: RoutingBoard, menu: NSMenu, onVisibilityChange: @escaping (Bool) -> Void) {
        self.board = board
        self.menu = menu
        self.onVisibilityChange = onVisibilityChange
        super.init()
        let image = NSImage(systemSymbolName: "hifispeaker.2", accessibilityDescription: "Speaker Router")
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
            panel == nil ? show() : hide()
        }
    }

    func show() {
        guard panel == nil, let button = statusItem.button, let window = button.window else { return }
        let view = BoardView(board: board, openPermissionSettings: { [weak self] in
            self?.hide()
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!)
        }, close: { [weak self] in self?.hide() })
        let content = view
            .shadow(color: .black.opacity(0.38), radius: 20, y: 10)
            .padding(.horizontal, Self.margin)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = (window.screen ?? NSScreen.main)!.visibleFrame
        // Tall enough for every row, an open volume drawer and the permission line. The empty part
        // is transparent.
        let height = CGFloat(board.memory.speakers.count) * BoardLayout.rowHeight
            + BoardLayout.volumeHeight + BoardLayout.permissionHeight + Self.margin
        let width = BoardLayout.width + 2 * Self.margin
        let x = min(max(anchor.midX - BoardLayout.width / 2, screen.minX + 8), screen.maxX - BoardLayout.width - 8)
        let frame = NSRect(x: x - Self.margin, y: anchor.minY - 6 - height, width: width, height: height)

        let panel = Panel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.title = "Speaker Router"
        panel.contentView = HostingView(rootView: AnyView(content))
        self.panel = panel
        onVisibilityChange(true)
        panel.makeKeyAndOrderFront(nil)
        button.highlight(true)
        watchForClicksOutside()
    }

    func hide() {
        guard let panel else { return }
        self.panel = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        panel.orderOut(nil)
        statusItem.button?.highlight(false)
        onVisibilityChange(false)
    }

    private func watchForClicksOutside() {
        let events: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let outside = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in
            Task { @MainActor in self?.hide() }
        }) { monitors.append(outside) }
        // The transparent margin belongs to this window, but a click there is still a click outside.
        if let inside = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            guard let self, let panel, event.window === panel else { return event }
            let point = event.locationInWindow
            let isOnBoard = point.x >= Self.margin && point.x <= panel.frame.width - Self.margin
                && point.y >= panel.frame.height - boardHeight
            if isOnBoard { return event }
            hide()
            return nil
        }) { monitors.append(inside) }
    }

    private var boardHeight: CGFloat {
        CGFloat(board.rows().count) * BoardLayout.rowHeight + BoardLayout.volumeHeight
            + (board.permission == .granted ? 0 : BoardLayout.permissionHeight)
    }
}
