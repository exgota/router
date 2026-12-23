import AppKit
import SpeakerRouterCore
import SwiftUI

/// The two things only the person can do in Chrome, next to the page where they are done.
@MainActor
final class BrowserSetupWindow {
    private let window: NSPanel

    init(board: RoutingBoard, browser: BoardApp.ID) {
        window = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        window.title = "Connect Chrome"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = false
        window.backgroundColor = NSColor(Style.panel)
        window.contentView = NSHostingView(rootView: BrowserSetupView(board: board, browser: browser) { [weak self] in
            self?.close()
        })
        window.setContentSize(window.contentView!.fittingSize)
        // Bottom left, away from the switch at the top right of Chrome's page.
        let screen = NSScreen.main?.visibleFrame ?? .zero
        window.setFrameOrigin(NSPoint(x: screen.minX + 28, y: screen.minY + 28))
        window.orderFrontRegardless()

        if let application = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser) {
            NSWorkspace.shared.open([URL(string: "chrome://extensions")!], withApplicationAt: application,
                                    configuration: NSWorkspace.OpenConfiguration())
        }
    }

    func close() { window.close() }
}

struct BrowserSetupView: View {
    let board: RoutingBoard
    let browser: BoardApp.ID
    let close: () -> Void
    private var isConnected: Bool { board.browsers[browser] != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if isConnected {
                Text("Chrome is connected").font(.system(size: 15, weight: .semibold))
                Text("Click Chrome on the board to see its tabs, then drag one to a speaker.")
                    .foregroundStyle(Style.quiet)
                Button("Done", action: close).buttonStyle(ChipButtonStyle()).keyboardShortcut(.defaultAction)
            } else {
                Text("Connect Chrome").font(.system(size: 15, weight: .semibold))
                Text("1. On Chrome's Extensions page, switch on Developer mode at the top right.")
                Text("2. Drag this folder onto that page.")
                HStack(spacing: 10) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: BrowserSetup.extensionFolder.path))
                        .resizable().frame(width: 44, height: 44)
                    Text("Speaker Router for Chrome").fontWeight(.medium)
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(Style.chip, in: .rect(cornerRadius: 11, style: .continuous))
                .contentShape(.rect)
                .onDrag { NSItemProvider(object: BrowserSetup.extensionFolder as NSURL) }
                .accessibilityLabel("Extension folder")
                Text("Chrome will warn that it can read every site. It needs that to find what is playing. Nothing leaves this Mac.")
                    .font(.system(size: 11.5)).foregroundStyle(Style.quiet)
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(Style.text)
        .fixedSize(horizontal: false, vertical: true)
        .padding(EdgeInsets(top: 34, leading: 20, bottom: 20, trailing: 20))
        .frame(width: 320, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Style.panel)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }
}
