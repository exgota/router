@testable import SpeakerRouterCore
import XCTest

@MainActor
final class RoutingBoardTests: XCTestCase {
    private let zoom = BoardItem.app("us.zoom.xos")
    private let chrome = BoardItem.app("com.google.Chrome")

    private func makeBoard() -> (RoutingBoard, DemoBackend) {
        let board = RoutingBoard()
        return (board, DemoBackend(board: board))
    }

    private func speaker(of item: BoardItem, on board: RoutingBoard) -> Speaker.ID? {
        board.rows().first { $0.items.contains(item) }?.id
    }

    // MARK: - Tabs

    private let lofi = "com.google.Chrome|demo:1"
    private let shower = "com.google.Chrome|demo:2"
    private let chromeID = "com.google.Chrome"

    func testTabPulledOutOfABrowserThatFollowsNeedsNoTap() {
        let (board, backend) = makeBoard()
        board.move(.tab(lofi), to: .speaker("headphones"))
        XCTAssertEqual(speaker(of: .tab(lofi), on: board), "headphones")
        XCTAssertEqual(board.tabsInside(chromeID).count, 2)
        XCTAssertTrue(backend.routes.isEmpty)
        XCTAssertEqual(backend.tabs, [lofi: TabSound(speaker: "headphones", gain: 1)])
    }

    func testMovedBrowserLeavesAPulledTabWhereItIs() {
        let (board, backend) = makeBoard()
        board.move(.tab(lofi), to: .speaker("headphones"))
        board.move(chrome, to: .speaker("mini"))
        XCTAssertEqual(backend.routes, [.app(chromeID): Route(speaker: "mini", volume: 1, source: "pa")])
        XCTAssertEqual(backend.tabs, [lofi: TabSound(speaker: "headphones", gain: 1)])
    }

    func testTabLeftOnTheSpeakerItsBrowserWasMovedAwayFrom() {
        let (board, backend) = makeBoard()
        board.move(chrome, to: .speaker("mini"))
        board.setVolume(0.5, of: chromeID)
        board.move(.tab(lofi), to: .speaker("pa"))
        XCTAssertTrue(backend.routes.isEmpty)
        XCTAssertEqual(backend.tabs[lofi], TabSound(speaker: "pa", gain: 1))
        XCTAssertEqual(backend.tabs[shower], TabSound(speaker: "mini", gain: 0.125))
    }

    func testDroppingATabOnItsBrowsersRowPutsItBack() {
        let (board, backend) = makeBoard()
        board.move(.tab(lofi), to: .speaker("headphones"))
        board.setVolume(0.3, of: lofi)
        board.move(.tab(lofi), to: .speaker("pa"))
        XCTAssertNil(speaker(of: .tab(lofi), on: board))
        XCTAssertEqual(board.tabsInside(chromeID).count, 3)
        XCTAssertEqual(board.volume(of: lofi), 1)
        XCTAssertTrue(backend.tabs.isEmpty)
    }

    func testTabWaitsForItsUnpluggedSpeaker() {
        let (board, backend) = makeBoard()
        board.move(.tab(lofi), to: .speaker("headphones"))
        backend.setConnected(false, speaker: "headphones")
        XCTAssertEqual(board.tabsInside(chromeID).count, 3)
        XCTAssertEqual(board.rows().first { $0.id == "headphones" }?.isConnected, false)
        backend.setConnected(true, speaker: "headphones")
        XCTAssertEqual(speaker(of: .tab(lofi), on: board), "headphones")
    }

    func testStuckTabGoesBackAndSaysSo() {
        let (board, backend) = makeBoard()
        board.move(.tab(lofi), to: .speaker("headphones"))
        board.tabIsStuck(lofi, .page)
        XCTAssertNil(speaker(of: .tab(lofi), on: board))
        XCTAssertEqual(board.stuckTabs, [lofi: .page])
        XCTAssertTrue(backend.tabs.isEmpty)
        board.move(.tab(lofi), to: .speaker("mini"))
        XCTAssertTrue(board.stuckTabs.isEmpty)
    }

    func testClosedTabIsForgottenAndAnotherProfilesTabIsNot() {
        let (board, _) = makeBoard()
        board.move(.tab(lofi), to: .speaker("headphones"))
        board.update(tabs: nil, of: chromeID)
        board.update(tabs: [BrowserTab(id: "com.google.Chrome|other:1", browser: chromeID, title: "", site: "", icon: nil, isPlaying: true)],
                     of: chromeID)
        XCTAssertEqual(board.memory.tabs, [lofi: "headphones"])
        board.update(tabs: Array(DemoBackend.tabs.dropFirst()), of: chromeID)
        XCTAssertTrue(board.memory.tabs.isEmpty)
    }

    func testMemoryFromBeforeTabsStillLoads() throws {
        let old = Data(#"{"speakers":[],"placements":{},"volumes":{"a":0.5}}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(RoutingBoard.Memory.self, from: old).volumes, ["a": 0.5])
    }

    func testNothingIsTappedUntilSomethingMoves() {
        let (board, backend) = makeBoard()
        XCTAssertEqual(speaker(of: zoom, on: board), "pa")
        XCTAssertTrue(board.routes.isEmpty)
        XCTAssertTrue(backend.routes.isEmpty)
    }

    func testMovedAppGetsARouteAndOthersDoNot() {
        let (board, backend) = makeBoard()
        board.move(zoom, to: .speaker("headphones"))
        XCTAssertEqual(speaker(of: zoom, on: board), "headphones")
        XCTAssertEqual(backend.routes, [.app("us.zoom.xos"): Route(speaker: "headphones", volume: 1)])
    }

    func testEverythingElseTakesOnlyAppsNobodyPlaced() {
        let (board, _) = makeBoard()
        board.move(zoom, to: .speaker("pa"))
        board.move(.everythingElse, to: .speaker("mini"))
        XCTAssertEqual(board.defaultSpeaker, "mini")
        XCTAssertEqual(speaker(of: chrome, on: board), "mini")
        XCTAssertEqual(speaker(of: zoom, on: board), "pa")
        XCTAssertEqual(Set(board.routes.keys), [.app("us.zoom.xos")])
    }

    func testDroppingOnEverythingElseMakesAnAppFollowItAgain() {
        let (board, _) = makeBoard()
        board.move(zoom, to: .speaker("headphones"))
        board.move(zoom, to: .everythingElse)
        board.move(.everythingElse, to: .speaker("mini"))
        XCTAssertEqual(speaker(of: zoom, on: board), "mini")
        XCTAssertTrue(board.routes.isEmpty)
    }

    func testUnpluggedSpeakerFallsBackAndReturns() {
        let (board, backend) = makeBoard()
        board.move(zoom, to: .speaker("headphones"))
        backend.setConnected(false, speaker: "headphones")
        XCTAssertEqual(speaker(of: zoom, on: board), "pa")
        XCTAssertEqual(board.rows().first { $0.id == "headphones" }?.isConnected, false)
        XCTAssertTrue(board.routes.isEmpty)
        XCTAssertFalse(board.canMove(chrome, to: .speaker("headphones")))
        backend.setConnected(true, speaker: "headphones")
        XCTAssertEqual(speaker(of: zoom, on: board), "headphones")
        XCTAssertEqual(backend.routes[.app("us.zoom.xos")]?.speaker, "headphones")
    }

    func testUnpluggedSpeakerNobodyWaitsForIsHidden() {
        let (board, backend) = makeBoard()
        backend.setConnected(false, speaker: "headphones")
        XCTAssertNil(board.rows().first { $0.id == "headphones" })
    }

    func testRowsKeepTheirOrderAcrossUnplugAndRestart() {
        let (board, backend) = makeBoard()
        backend.setConnected(false, speaker: "pa")
        backend.setConnected(true, speaker: "pa")
        XCTAssertEqual(board.rows().map(\.id), ["pa", "headphones", "mini", "acer"])
        let restarted = RoutingBoard(memory: board.memory)
        restarted.update(speakers: DemoBackend.speakers.reversed(), defaultSpeaker: "pa")
        XCTAssertEqual(restarted.rows().map(\.id), ["pa", "headphones", "mini", "acer"])
    }

    func testTurningDownNeedsATapAndFullVolumeDoesNot() {
        let (board, _) = makeBoard()
        board.setVolume(0.4, of: "com.google.Chrome")
        XCTAssertEqual(board.routes[.app("com.google.Chrome")], Route(speaker: "pa", volume: 0.4))
        board.setVolume(1, of: "com.google.Chrome")
        XCTAssertTrue(board.routes.isEmpty)
    }

    func testBoostNeedsATapAndTheSliderCatchesAt100() {
        let (board, _) = makeBoard()
        XCTAssertEqual(board.volume(of: "us.zoom.xos"), 1)
        board.setVolume(5, of: "us.zoom.xos")
        XCTAssertEqual(board.routes, [.app("us.zoom.xos"): Route(speaker: "pa", volume: 2)])
        for almost in [Float(0.97), 1.03] {
            board.setVolume(almost, of: "us.zoom.xos")
            XCTAssertEqual(board.volume(of: "us.zoom.xos"), 1)
            XCTAssertTrue(board.routes.isEmpty)
        }
    }

    func testBoostedTabGetsATapOnItsSpeakerAndItsNeighborStaysAsLoud() {
        let (board, backend) = makeBoard()
        board.move(.tab(lofi), to: .speaker("headphones"))
        board.move(.tab(shower), to: .speaker("headphones"))
        board.setVolume(2, of: lofi)
        XCTAssertEqual(backend.routes, [.tabs(of: chromeID, on: "headphones"): Route(speaker: "headphones", volume: 2, source: "headphones")])
        let boost = VolumeTaper.gain(position: 2)
        XCTAssertEqual(backend.tabs[lofi]!.gain, 1)
        XCTAssertEqual(backend.tabs[shower]!.gain * boost, 1, accuracy: 0.001)
        board.setVolume(1, of: lofi)
        XCTAssertTrue(backend.routes.isEmpty)
        XCTAssertEqual(backend.tabs[shower]!.gain, 1)
    }

    func testBoostedBrowserThatMovesTabByTabIsBoostedWhereItsTabsAre() {
        let (board, backend) = makeBoard()
        board.move(chrome, to: .speaker("mini"))
        board.setVolume(1.5, of: chromeID)
        board.move(.tab(lofi), to: .speaker("pa"))
        XCTAssertEqual(backend.routes, [.tabs(of: chromeID, on: "mini"): Route(speaker: "mini", volume: 1.5, source: "mini")])
        XCTAssertEqual(backend.tabs[lofi], TabSound(speaker: "pa", gain: 1))
        XCTAssertEqual(backend.tabs[shower], TabSound(speaker: "mini", gain: 1))
    }

    func testAppWithItsOwnSpeakerIsShownThereAndCanBeMoved() {
        let (board, _) = makeBoard()
        board.update(apps: [BoardApp(id: "us.zoom.xos", name: "zoom.us", isPlaying: true, ownSpeaker: "acer")])
        XCTAssertEqual(speaker(of: zoom, on: board), "acer")
        XCTAssertTrue(board.routes.isEmpty)
        board.move(zoom, to: .everythingElse)
        XCTAssertEqual(speaker(of: zoom, on: board), "pa")
        XCTAssertEqual(board.routes[.app("us.zoom.xos")]?.speaker, "pa")
    }

    func testPreviewDoesNotChangeAnything() {
        let (board, _) = makeBoard()
        let preview = board.rows(moving: zoom, to: .speaker("mini"))
        XCTAssertTrue(preview.first { $0.id == "mini" }!.apps.contains { $0.id == "us.zoom.xos" })
        XCTAssertEqual(speaker(of: zoom, on: board), "pa")
    }

    func testMemorySurvivesARestart() throws {
        var saved = RoutingBoard.Memory()
        let board = RoutingBoard(save: { saved = $0 })
        let backend = DemoBackend(board: board)
        board.move(zoom, to: .speaker("headphones"))
        board.setVolume(0.5, of: "us.zoom.xos")
        let decoded = try JSONDecoder().decode(RoutingBoard.Memory.self, from: JSONEncoder().encode(saved))
        let restarted = RoutingBoard(memory: decoded)
        let next = DemoBackend(board: restarted)
        XCTAssertEqual(next.routes[.app("us.zoom.xos")], Route(speaker: "headphones", volume: 0.5))
        withExtendedLifetime(backend) {}
    }
}
