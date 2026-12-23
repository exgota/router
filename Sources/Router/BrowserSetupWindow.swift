import AppKit
import RouterCore
import SwiftUI

/// The two things only the person can do in Chrome, next to the page where they are done. It looks
/// like the panel, and makes way for it as soon as Chrome is connected.
@MainActor
final class BrowserSetupWindow {
    private final class Window: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    private let window: NSPanel
    private let board: RoutingBoard
    private let browser: BoardApp.ID
    private let connected: () -> Void
    private var isOpen = true

    init(board: RoutingBoard, browser: BoardApp.ID, connected: @escaping () -> Void) {
        self.board = board
        self.browser = browser
        self.connected = connected
        window = Window(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.title = "Connect Chrome"
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .floating
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.contentView = NSHostingView(rootView: BrowserSetupView { [weak self] in self?.close() })
        window.setContentSize(window.contentView!.fittingSize)
        // Bottom left, away from the switch at the top right of Chrome's page.
        let screen = NSScreen.main?.visibleFrame ?? .zero
        window.setFrameOrigin(NSPoint(x: screen.minX + 28, y: screen.minY + 28))
        window.orderFrontRegardless()

        if let application = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser) {
            NSWorkspace.shared.open([URL(string: "chrome://extensions")!], withApplicationAt: application,
                                    configuration: NSWorkspace.OpenConfiguration())
        }
        waitForBrowser()
    }

    func close() {
        isOpen = false
        window.orderOut(nil)
    }

    private func waitForBrowser() {
        guard isOpen else { return }
        if board.browsers[browser] != nil {
            close()
            return connected()
        }
        withObservationTracking { _ = board.browsers } onChange: { [weak self] in
            Task { @MainActor in self?.waitForBrowser() }
        }
    }
}

struct BrowserSetupView: View {
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            step(1, "Switch on Developer mode.", "At the top right of the page Chrome just opened.") { EmptyView() }
            step(2, "Drag this onto the page.", "Then Chrome is connected.") { ExtensionHandle() }
                .overlay(alignment: .top) { Hairline() }
            HStack(alignment: .firstTextBaseline, spacing: BoardLayout.gap) {
                Text("Chrome says it can read every site. It looks for tabs that play, and nothing leaves this Mac.")
                    .font(.system(size: 11.5)).foregroundStyle(Style.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Not now", action: close).buttonStyle(ChipButtonStyle())
            }
            .padding(.vertical, BoardLayout.rowPadding)
            .padding(.leading, BoardLayout.nameInset)
            .padding(.trailing, BoardLayout.sideInset)
            .overlay(alignment: .top) { Hairline() }
        }
        .frame(width: BoardLayout.width)
        .background(Style.panel)
        .clipShape(.rect(cornerRadius: Style.corner, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Style.corner, style: .continuous).strokeBorder(Style.edge, lineWidth: 1) }
        .environment(\.colorScheme, .dark)
        .onExitCommand(perform: close)
    }

    private func step(_ number: Int, _ title: String, _ detail: String, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: BoardLayout.symbolGap) {
            Text("\(number)").font(.system(size: 13, weight: .medium)).foregroundStyle(Style.quiet)
                .frame(width: BoardLayout.symbolWidth)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Style.text)
                Text(detail).font(.system(size: 11.5)).foregroundStyle(Style.quiet)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            trailing()
        }
        .frame(height: BoardLayout.lineHeight)
        .padding(.vertical, BoardLayout.rowPadding)
        .padding(.horizontal, BoardLayout.sideInset)
    }
}

/// The extension's folder, to be picked up like any icon on the board.
private struct ExtensionHandle: View {
    @State private var isHovered = false

    var body: some View {
        chip
            .offset(y: isHovered ? -1.5 : 0)
            .animation(Style.hover, value: isHovered)
            .onHover { isHovered = $0 }
            .onDrag { NSItemProvider(object: BrowserSetup.extensionFolder as NSURL) } preview: { chip }
            .accessibilityLabel("Router extension")
    }

    private var chip: some View {
        HStack(spacing: 6) {
            icon
            Text("Router").font(.system(size: 12, weight: .medium)).foregroundStyle(Style.text)
        }
        .padding(.leading, 5)
        .padding(.trailing, 10)
        .frame(height: BoardLayout.lineHeight)
        .background(isHovered ? Style.chipHeld : Style.chip, in: .rect(cornerRadius: 8, style: .continuous))
        .contentShape(.rect)
    }

    private var icon: some View {
        Image(nsImage: Bundle.main.url(forResource: "icon", withExtension: "png", subdirectory: "Chrome Extension")
            .flatMap(NSImage.init(contentsOf:)) ?? NSImage())
            .resizable().interpolation(.high)
            .frame(width: 24, height: 24)
    }
}
