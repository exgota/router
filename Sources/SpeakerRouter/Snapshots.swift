import AppKit
import SpeakerRouterCore
import SwiftUI

/// Draws the panel's states off screen, to look at them without a display.
@MainActor
enum Snapshots {
    static func write(to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let first = RoutingBoard()
        let firstBackend = DemoBackend(board: first)
        save(BoardView(board: first), "1_first_launch", folder)

        let board = RoutingBoard()
        let backend = DemoBackend(board: board)
        board.move(.app("us.zoom.xos"), to: .speaker("headphones"))
        board.move(.app("com.hnc.Discord"), to: .speaker("headphones"))
        board.move(.app("com.colliderli.iina"), to: .speaker("acer"))
        save(BoardView(board: board), "2_sorted", folder)

        let chrome = BoardItem.app("com.google.Chrome")
        save(BoardView(board: board, drag: .init(item: chrome, grip: .zero, pointer: CGPoint(x: 205, y: 138),
                                                 target: .speaker("mini"), tilt: -5)), "3_dragging", folder)
        save(BoardView(board: board, drag: .init(item: .app("us.zoom.xos"), grip: .zero, pointer: CGPoint(x: 236, y: 29),
                                                 target: .everythingElse, tilt: 3)), "4_onto_everything_else", folder)
        board.setVolume(0.6, of: "us.zoom.xos")
        save(BoardView(board: board, volume: .app("us.zoom.xos")), "5_volume", folder)
        board.setVolume(1.5, of: "us.zoom.xos")
        save(BoardView(board: board, volume: .app("us.zoom.xos")), "15_boosted", folder)
        backend.setConnected(false, speaker: "headphones")
        save(BoardView(board: board), "6_unplugged", folder)
        board.update(permission: .denied)
        save(BoardView(board: board), "7_permission", folder)

        let browser = RoutingBoard()
        let browserBackend = DemoBackend(board: browser)
        let tabs = DemoBackend.tabs.map(\.id)
        browser.move(.app("us.zoom.xos"), to: .speaker("headphones"))
        browser.move(.app("com.hnc.Discord"), to: .speaker("headphones"))
        save(BoardView(board: browser, volume: .app("com.google.Chrome")), "8_tabs", folder)
        save(BoardView(board: browser, volume: .app("com.google.Chrome"),
                       drag: .init(item: .tab(tabs[1]), grip: .zero, pointer: CGPoint(x: 215, y: 238),
                                   target: .speaker("mini"), tilt: 5)), "9_dragging_a_tab", folder)
        browser.move(.tab(tabs[1]), to: .speaker("mini"))
        browser.tabIsStuck(tabs[2], .page)
        save(BoardView(board: browser, volume: .app("com.google.Chrome")), "10_tab_pulled_out", folder)
        browser.tabIsStuck(tabs[0], .microphone)
        save(BoardView(board: browser, volume: .app("com.google.Chrome")), "13_needs_microphone", folder)
        browser.update(tabs: DemoBackend.tabs + [DemoBackend.blackIconTab, DemoBackend.plainTab], of: "com.google.Chrome")
        save(BoardView(board: browser, volume: .app("com.google.Chrome")), "14_other_icons", folder)
        browser.update(tabs: nil, of: "com.google.Chrome")
        save(BoardView(board: browser, volume: .app("com.google.Chrome")), "11_no_extension_yet", folder)
        save(BrowserSetupView(board: browser, browser: "com.google.Chrome") {}, "12_setup", folder)
        withExtendedLifetime((firstBackend, backend, browserBackend)) {}
    }

    private static func save(_ view: some View, _ name: String, _ folder: URL) {
        let renderer = ImageRenderer(content: view.padding(24).background(Color(white: 0.04)))
        renderer.scale = 2
        // The renderer hands back an HDR image, which looks washed out wherever its profile is ignored.
        guard let image = renderer.cgImage,
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return print("could not draw \(name)") }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let image = context.makeImage() else { return }
        let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        try? data?.write(to: folder.appendingPathComponent(name + ".png"))
        print(name)
    }
}
