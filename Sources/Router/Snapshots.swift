import AppKit
import RouterCore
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
        save(BoardView(board: board, open: .speaker("headphones")), "5_volume", folder)
        board.setVolume(1.5, of: "headphones")
        save(BoardView(board: board, open: .speaker("headphones")), "15_boosted", folder)
        save(BoardView(board: board, open: .speaker("acer")), "16_no_volume_of_its_own", folder)
        backend.setConnected(false, speaker: "headphones")
        save(BoardView(board: board), "6_unplugged", folder)
        board.update(permission: .denied)
        save(BoardView(board: board, notice: .permission(.denied)), "7_permission", folder)

        let browser = RoutingBoard()
        let browserBackend = DemoBackend(board: browser)
        let tabs = DemoBackend.tabs.map(\.id)
        browser.move(.app("us.zoom.xos"), to: .speaker("headphones"))
        browser.move(.app("com.hnc.Discord"), to: .speaker("headphones"))
        save(BoardView(board: browser, open: .browser("com.google.Chrome")), "8_tabs", folder)
        save(BoardView(board: browser, open: .browser("com.google.Chrome"),
                       drag: .init(item: .tab(tabs[1]), grip: .zero, pointer: CGPoint(x: 215, y: 238),
                                   target: .speaker("mini"), tilt: 5)), "9_dragging_a_tab", folder)
        browser.move(.tab(tabs[1]), to: .speaker("mini"))
        for (tab, reason) in [(tabs[2], StuckReason.page), (tabs[0], .reload)] {
            browser.move(.tab(tab), to: .speaker("mini"))
            browser.tabIsStuck(tab, reason)
        }
        save(BoardView(board: browser, open: .browser("com.google.Chrome")), "10_tab_pulled_out", folder)
        browser.update(tabs: DemoBackend.tabs + [DemoBackend.blackIconTab, DemoBackend.plainTab], of: "com.google.Chrome")
        save(BoardView(board: browser, open: .browser("com.google.Chrome")), "14_other_icons", folder)
        browser.update(tabs: nil, of: "com.google.Chrome")
        save(BoardView(board: browser, open: .browser("com.google.Chrome")), "11_no_extension_yet", folder)
        save(BrowserSetupView {}, "12_connect_chrome", folder)
        saveFirstRun(in: folder)

        let moved = RoutingBoard()
        let movedBackend = DemoBackend(board: moved)
        moved.move(.app("com.google.Chrome"), to: .speaker("mini"))
        moved.move(.tab(tabs[0]), to: .speaker("pa"))
        moved.tabIsStuck(tabs[2], .reload)
        save(BoardView(board: moved, open: .browser("com.google.Chrome")), "17_reload_first", folder)
        withExtendedLifetime((firstBackend, backend, browserBackend, movedBackend)) {}
    }

    /// Every step in the order a new user meets them, and the ways it can go wrong.
    private static func saveFirstRun(in folder: URL) {
        let chrome = "com.google.Chrome"
        let zoom = BoardItem.app("us.zoom.xos")

        let silent = RoutingBoard()
        let silentBackend = DemoBackend(board: silent)
        silent.update(apps: [])
        silent.update(tabs: nil, of: chrome)
        let first = FirstRun(board: silent, step: nil, hasChrome: { true })
        save(BoardView(board: silent, notice: .guide(.tune)), "first_run_1_tune", folder)
        silent.pickUp(.app(BoardApp.tune))
        silent.move(.app(BoardApp.tune), to: .speaker("headphones"))
        save(BoardView(board: silent, notice: .guide(.playSomething)), "first_run_2_tune_moved", folder)

        let board = RoutingBoard()
        let backend = DemoBackend(board: board)
        board.update(tabs: nil, of: chrome)
        save(BoardView(board: board, notice: .guide(.app)), "first_run_3_app", folder)
        board.move(zoom, to: .speaker("headphones"))
        save(BoardView(board: board, notice: .guide(.permission)), "first_run_4_permission", folder)
        save(BoardView(board: board, notice: .guide(.denied)), "first_run_4b_denied", folder)
        save(BoardView(board: board, notice: .guide(.chrome)), "first_run_5_chrome", folder)
        save(BrowserSetupView {}, "first_run_6_connect", folder)
        board.update(tabs: [], of: chrome)
        save(BoardView(board: board, notice: .guide(.playTab), open: .browser(chrome)), "first_run_7_no_tab_yet", folder)
        board.update(tabs: DemoBackend.tabs, of: chrome)
        save(BoardView(board: board, notice: .guide(.tab), open: .browser(chrome)), "first_run_8_tab", folder)
        board.move(.tab(DemoBackend.tabs[0].id), to: .speaker("mini"))
        save(BoardView(board: board, notice: .guide(.microphone), open: .browser(chrome)), "first_run_9_microphone", folder)
        save(BoardView(board: board, notice: .guide(.farewell)), "first_run_10_done", folder)
        save(BoardView(board: board, notice: .update("0.3.0")), "update", folder)
        save(BoardView(board: board, notice: .misplaced), "misplaced", folder)

        let single = RoutingBoard()
        let singleBackend = DemoBackend(board: single)
        single.update(apps: [])
        single.update(speakers: [DemoBackend.speakers[2]], defaultSpeaker: "mini")
        save(BoardView(board: single, notice: .guide(.oneSpeaker)), "first_run_1b_one_speaker", folder)
        withExtendedLifetime((silentBackend, backend, singleBackend, first)) {}
        saveExtremes(in: folder)
    }

    /// Nothing at all, and far too much.
    private static func saveExtremes(in folder: URL) {
        let chrome = "com.google.Chrome"
        let quiet = RoutingBoard()
        let quietBackend = DemoBackend(board: quiet)
        quiet.update(apps: [])
        quiet.update(tabs: nil, of: chrome)
        save(BoardView(board: quiet), "nothing_plays", folder)
        quiet.update(speakers: [], defaultSpeaker: nil)
        save(BoardView(board: quiet, notice: .noSpeaker), "no_speaker", folder)

        let crowded = RoutingBoard()
        let crowdedBackend = DemoBackend(board: crowded)
        let speakers = DemoBackend.speakers + [
            Speaker(id: "bose", name: "Bose QuietComfort Ultra Headphones", symbol: "headphones", hasVolume: true),
            Speaker(id: "second", name: "Dell U2725QE", symbol: "display", hasVolume: false),
        ]
        crowded.update(speakers: speakers, defaultSpeaker: "pa")
        crowded.update(apps: DemoBackend.apps + (1 ... 9).map { BoardApp(id: "exe:/pretend/\($0)", name: "App \($0)", isPlaying: $0 < 4) })
        crowded.update(tabs: (1 ... 24).map {
            BrowserTab(id: "\(chrome)|demo:\($0)", browser: chrome, title: "Video number \($0) with a title that is far too long for one line",
                       site: "example.com", icon: nil, isPlaying: $0 == 23)
        }, of: chrome)
        save(BoardView(board: crowded, open: .browser(chrome)), "crowded", folder)
        withExtendedLifetime((quietBackend, crowdedBackend)) {}
    }

    private static func save(_ view: some View, _ name: String, _ folder: URL) {
        let renderer = ImageRenderer(content: view.padding(24).background(Color(white: 0.04)).environment(\.isPicture, true))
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

extension EnvironmentValues {
    /// Drawn for a picture, where AppKit views show up as a warning sign.
    @Entry var isPicture = false
}
