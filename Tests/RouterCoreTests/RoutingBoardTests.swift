@testable import RouterCore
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
        XCTAssertEqual(backend.tabs, [lofi: "headphones"])
    }

    func testMovedBrowserLeavesAPulledTabWhereItIs() {
        let (board, backend) = makeBoard()
        board.move(.tab(lofi), to: .speaker("headphones"))
        board.move(chrome, to: .speaker("mini"))
        XCTAssertEqual(backend.routes, [.app(chromeID): Route(speaker: "mini", volume: 1, source: "pa")])
        XCTAssertEqual(backend.tabs, [lofi: "headphones"])
    }

    // MARK: - From one tap to single tabs

    private let mix = "com.google.Chrome|demo:3"
    private let wholeTap = [Route.Key.app("com.google.Chrome"): Route(speaker: "mini", volume: 1)]

    /// The Mac plays on "pa", the browser was moved to "mini", and one of its tabs goes back to "pa".
    private func leaveTheBrowser() -> (RoutingBoard, DemoBackend) {
        let (board, backend) = makeBoard()
        board.move(chrome, to: .speaker("mini"))
        board.move(.tab(lofi), to: .speaker("pa"))
        return (board, backend)
    }

    func testTabLeftOnTheSpeakerItsBrowserWasMovedAwayFrom() {
        let (board, backend) = leaveTheBrowser()
        XCTAssertEqual(backend.tabs, [lofi: "pa", shower: "mini", mix: "mini"])
        XCTAssertEqual(backend.routes, wholeTap, "without it, the others are heard on the old speaker until they are moved")
        board.tabMoved(lofi)
        XCTAssertEqual(backend.routes, wholeTap)
        board.tabMoved(mix)
        XCTAssertTrue(backend.routes.isEmpty, "a quiet tab is not waited for")
        XCTAssertEqual(backend.tabs, [lofi: "pa", shower: "mini", mix: "mini"])
        XCTAssertEqual(speaker(of: .tab(lofi), on: board), "pa")
    }

    func testTheTapDoesNotWaitForeverForATabThatSaysNothing() {
        let (board, backend) = leaveTheBrowser()
        board.continueHandoffs(now: Date(timeIntervalSinceNow: 5))
        XCTAssertEqual(backend.routes, wholeTap)
        board.tabIsStuck(mix, .asking)
        board.continueHandoffs(now: Date(timeIntervalSinceNow: 60))
        XCTAssertEqual(backend.routes, wholeTap, "Chrome's question may take someone a while")
        board.tabMoved(mix)
        XCTAssertTrue(backend.routes.isEmpty)

        let (silent, other) = leaveTheBrowser()
        silent.continueHandoffs(now: Date(timeIntervalSinceNow: 10))
        XCTAssertTrue(other.routes.isEmpty)
    }

    func testPuttingTheTabBackWhileTheOthersAreBeingMovedKeepsTheTap() {
        let (board, backend) = leaveTheBrowser()
        board.move(.tab(lofi), to: .speaker("mini"))
        XCTAssertEqual(backend.routes, wholeTap)
        XCTAssertTrue(backend.tabs.isEmpty)
        board.tabMoved(mix)
        XCTAssertEqual(backend.routes, wholeTap)
    }

    func testTabComingFromAThirdSpeakerStaysThereUntilTheOthersAreMoved() {
        let (board, backend) = makeBoard()
        board.move(chrome, to: .speaker("mini"))
        board.move(.tab(lofi), to: .speaker("headphones"))
        board.tabMoved(lofi)
        let tap = [Route.Key.app(chromeID): Route(speaker: "mini", volume: 1, source: "pa")]
        XCTAssertEqual(backend.routes, tap)
        board.move(.tab(lofi), to: .speaker("pa"))
        XCTAssertEqual(backend.routes, tap)
        XCTAssertEqual(backend.tabs, [lofi: "headphones", shower: "mini", mix: "mini"], "the tap would take it to the browser's speaker")
        board.tabMoved(mix)
        XCTAssertTrue(backend.routes.isEmpty)
        XCTAssertEqual(backend.tabs, [lofi: "pa", shower: "mini", mix: "mini"])
    }

    func testTabFromBeforeTheExtensionKeepsOthersFromLeavingUntilItIsReloaded() {
        let (board, backend) = leaveTheBrowser()
        board.tabIsStuck(mix, .reload)
        XCTAssertEqual(board.stuckTabs, [mix: .reload])
        XCTAssertTrue(board.isInTheWay(mix))
        XCTAssertNil(speaker(of: .tab(lofi), on: board))
        XCTAssertEqual(backend.routes, wholeTap)
        XCTAssertTrue(backend.tabs.isEmpty)
        board.tabIsStuck(mix, .reload)
        XCTAssertTrue(backend.tabs.isEmpty, "a late answer to the last order changes nothing")

        board.reload(mix)
        XCTAssertEqual(backend.reloadedTabs, [mix])
        XCTAssertTrue(board.stuckTabs.isEmpty)
        XCTAssertEqual(speaker(of: .tab(lofi), on: board), "pa")
        XCTAssertEqual(backend.routes, wholeTap)
        XCTAssertEqual(backend.tabs, [lofi: "pa", shower: "mini", mix: "mini"])
        board.tabMoved(mix)
        XCTAssertTrue(backend.routes.isEmpty)
        XCTAssertNil(speaker(of: .tab(mix), on: board), "it never left the browser")
    }

    func testPageThatCannotBeMovedKeepsOthersFromLeaving() {
        let (board, backend) = leaveTheBrowser()
        board.tabIsStuck(mix, .page)
        XCTAssertEqual(board.stuckTabs, [mix: .page])
        XCTAssertFalse(board.isInTheWay(mix))
        XCTAssertNil(speaker(of: .tab(lofi), on: board))
        XCTAssertEqual(backend.routes, wholeTap)
        XCTAssertTrue(backend.tabs.isEmpty)
    }

    func testAnotherMoveForgetsWhatWaitedForAReload() {
        let (board, backend) = leaveTheBrowser()
        board.tabIsStuck(mix, .reload)
        board.move(.tab(lofi), to: .speaker("headphones"))
        XCTAssertTrue(board.stuckTabs.isEmpty)
        board.reload(mix)
        XCTAssertTrue(backend.reloadedTabs.isEmpty)
        XCTAssertEqual(speaker(of: .tab(lofi), on: board), "headphones")
    }

    /// For example after a restart of this app, when there was no tap to keep.
    func testTabInsideTheBrowserThatIsStuckKeepsItsOrder() {
        let (board, backend) = leaveTheBrowser()
        board.tabMoved(mix)
        board.tabIsStuck(mix, .reload)
        XCTAssertEqual(board.stuckTabs, [mix: .reload])
        XCTAssertFalse(board.isInTheWay(mix))
        XCTAssertEqual(speaker(of: .tab(lofi), on: board), "pa")
        XCTAssertEqual(backend.tabs[mix], "mini")
        board.reload(mix)
        XCTAssertEqual(backend.reloadedTabs, [mix])
        XCTAssertEqual(backend.tabs[mix], "mini")
        XCTAssertNil(board.memory.tabs[mix], "or it would be pulled out once the browser moves")
    }

    func testTabThatWasReloadedInTheBrowserLosesItsLabel() {
        let (board, _) = leaveTheBrowser()
        board.tabMoved(mix)
        board.tabIsStuck(mix, .reload)
        board.tabMoved(mix)
        XCTAssertTrue(board.stuckTabs.isEmpty)
    }

    // MARK: - Tabs that were pulled out

    func testDroppingATabOnItsBrowsersRowPutsItBack() {
        let (board, backend) = makeBoard()
        board.move(.tab(lofi), to: .speaker("headphones"))
        board.move(.tab(lofi), to: .speaker("pa"))
        XCTAssertNil(speaker(of: .tab(lofi), on: board))
        XCTAssertEqual(board.tabsInside(chromeID).count, 3)
        XCTAssertTrue(backend.tabs.isEmpty)
    }

    func testTabOnItsBrowsersSpeakerIsInsideTheBrowser() {
        let (board, backend) = makeBoard()
        board.move(.tab(lofi), to: .speaker("mini"))
        board.move(chrome, to: .speaker("mini"))
        XCTAssertNil(speaker(of: .tab(lofi), on: board))
        XCTAssertEqual(board.tabsInside(chromeID).count, 3)
        XCTAssertEqual(backend.routes, [.app(chromeID): Route(speaker: "mini", volume: 1)])
        XCTAssertTrue(backend.tabs.isEmpty)
        // What is inside goes along.
        board.move(chrome, to: .speaker("headphones"))
        XCTAssertEqual(board.tabsInside(chromeID).count, 3)
        XCTAssertTrue(backend.tabs.isEmpty)
    }

    func testALongListKeepsTheTabsThatPlayInTheBrowsersOrder() {
        let (board, _) = makeBoard()
        let tabs = (1 ... 20).map {
            BrowserTab(id: "long:\($0)", browser: chromeID, title: "\($0)", site: "example.com", icon: nil, isPlaying: $0 == 7 || $0 == 19)
        }
        board.update(tabs: tabs, of: chromeID)
        board.move(.tab("long:12"), to: .speaker("mini"))
        board.tabIsStuck("long:12", .reload)
        XCTAssertEqual(board.listedTabs(in: chromeID, atMost: 5).map(\.title), ["1", "2", "7", "12", "19"])
        XCTAssertEqual(board.listedTabs(in: chromeID, atMost: 20).count, 20)
    }

    func testTabComesOutAgainWhenOnlyTheMacsOutputWasOnItsSpeaker() {
        let (board, backend) = makeBoard()
        board.move(.tab(lofi), to: .speaker("mini"))
        board.update(speakers: DemoBackend.speakers, defaultSpeaker: "mini")
        XCTAssertNil(speaker(of: .tab(lofi), on: board))
        XCTAssertTrue(backend.tabs.isEmpty)
        board.update(speakers: DemoBackend.speakers, defaultSpeaker: "pa")
        XCTAssertEqual(speaker(of: .tab(lofi), on: board), "mini")
        XCTAssertEqual(backend.tabs, [lofi: "mini"])
    }

    func testTabThatNeedsAReloadGoesToItsSpeakerAfterwards() {
        let (board, backend) = makeBoard()
        board.move(.tab(lofi), to: .speaker("headphones"))
        board.tabIsStuck(lofi, .reload)
        XCTAssertEqual(board.stuckTabs, [lofi: .reload])
        XCTAssertNil(speaker(of: .tab(lofi), on: board))
        board.reload(lofi)
        XCTAssertEqual(backend.reloadedTabs, [lofi])
        XCTAssertEqual(speaker(of: .tab(lofi), on: board), "headphones")
        XCTAssertTrue(board.stuckTabs.isEmpty)
        board.reload(shower)
        XCTAssertEqual(backend.reloadedTabs, [lofi])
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

    func testMemoryOfOlderVersionsLoadsWithoutTheVolumesOfApps() throws {
        let old = Data(#"{"speakers":[],"placements":{"a":{"everythingElse":{}}},"volumes":{"a":0.5}}"#.utf8)
        let memory = try JSONDecoder().decode(RoutingBoard.Memory.self, from: old)
        XCTAssertEqual(memory.placements, ["a": .everythingElse])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(memory), as: UTF8.self).contains("0.5"))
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

    // MARK: - Volume

    private var later: Date { Date(timeIntervalSinceNow: 5) }

    func testUpTo100IsTheSpeakersOwnVolumeAndNeedsNoTap() {
        let (board, backend) = makeBoard()
        XCTAssertEqual(board.volume(of: "pa"), 0.7)
        board.setVolume(0.4, of: "pa")
        XCTAssertEqual(backend.hardwareVolumes["pa"], HardwareVolume(level: 0.4))
        XCTAssertEqual(board.volume(of: "pa"), 0.4)
        for almost in [Float(0.97), 1.03] {
            board.setVolume(almost, of: "pa")
            XCTAssertEqual(board.volume(of: "pa"), 1)
        }
        XCTAssertTrue(board.routes.isEmpty)
    }

    func testAbove100TheSpeakerIsAtFullVolumeAndEverythingOnItIsBoosted() {
        let (board, backend) = makeBoard()
        board.setVolume(5, of: "pa")
        XCTAssertEqual(backend.hardwareVolumes["pa"], HardwareVolume(level: 1))
        XCTAssertEqual(board.volume(of: "pa"), 2)
        XCTAssertEqual(backend.routes, [.speaker("pa"): Route(speaker: "pa", volume: 2, source: "pa")])
        board.setVolume(0.8, of: "pa")
        XCTAssertEqual(backend.hardwareVolumes["pa"], HardwareVolume(level: 0.8))
        XCTAssertTrue(backend.routes.isEmpty)
    }

    func testTurningTheSpeakerDownElsewhereEndsTheBoost() {
        let (board, backend) = makeBoard()
        board.setVolume(1.5, of: "pa")
        // Bluetooth takes a moment to say what it was told.
        board.update(hardwareVolumes: ["pa": .init(level: 0.7)])
        XCTAssertEqual(board.volume(of: "pa"), 1.5)
        board.update(hardwareVolumes: ["pa": .init(level: 1)], now: later)
        XCTAssertEqual(board.volume(of: "pa"), 1.5)
        board.update(hardwareVolumes: ["pa": .init(level: 0.94)], now: later)
        XCTAssertEqual(board.volume(of: "pa"), 0.94)
        XCTAssertTrue(backend.routes.isEmpty)
    }

    func testMutingElsewhereKeepsTheBoostForLater() {
        let (board, _) = makeBoard()
        board.setVolume(1.5, of: "pa")
        board.update(hardwareVolumes: ["pa": .init(level: 1, isMuted: true)], now: later)
        XCTAssertEqual(board.volume(of: "pa"), 0)
        board.update(hardwareVolumes: ["pa": .init(level: 1)], now: later)
        XCTAssertEqual(board.volume(of: "pa"), 1.5)
    }

    func testSpeakerWithoutAVolumeGetsOneFromThisApp() {
        let (board, backend) = makeBoard()
        XCTAssertEqual(board.volume(of: "acer"), 1)
        XCTAssertTrue(backend.routes.isEmpty)
        for level in [Float(0), 0.4, 1.6] {
            board.setVolume(level, of: "acer")
            XCTAssertEqual(board.volume(of: "acer"), level)
            XCTAssertEqual(backend.routes, [.speaker("acer"): Route(speaker: "acer", volume: level, source: "acer")])
        }
        XCTAssertNil(backend.hardwareVolumes["acer"])
        board.setVolume(1, of: "acer")
        XCTAssertTrue(backend.routes.isEmpty)
    }

    func testAppThatWasMovedIsAsLoudAsItsSpeakerAndCountsOnce() {
        let (board, backend) = makeBoard()
        board.setVolume(0.5, of: "acer")
        board.setVolume(1.5, of: "pa")
        board.move(zoom, to: .speaker("acer"))
        XCTAssertEqual(backend.routes, [
            .app("us.zoom.xos"): Route(speaker: "acer", volume: 0.5),
            .speaker("acer"): Route(speaker: "acer", volume: 0.5, source: "acer", excluded: ["us.zoom.xos"]),
            .speaker("pa"): Route(speaker: "pa", volume: 1.5, source: "pa", excluded: ["us.zoom.xos"]),
        ])
    }

    func testTabOnABoostedSpeakerIsBoostedWithEverythingElseThere() {
        let (board, backend) = makeBoard()
        board.setVolume(1.5, of: "headphones")
        board.move(chrome, to: .speaker("mini"))
        board.move(.tab(lofi), to: .speaker("headphones"))
        // Chrome's own tap takes what it plays on the Mac's output, and so not this tab.
        XCTAssertEqual(backend.routes, [
            .app(chromeID): Route(speaker: "mini", volume: 1, source: "pa"),
            .speaker("headphones"): Route(speaker: "headphones", volume: 1.5, source: "headphones"),
        ])
        XCTAssertEqual(backend.tabs, [lofi: "headphones"])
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
        board.setVolume(0.5, of: "acer")
        let decoded = try JSONDecoder().decode(RoutingBoard.Memory.self, from: JSONEncoder().encode(saved))
        let restarted = RoutingBoard(memory: decoded)
        let next = DemoBackend(board: restarted)
        XCTAssertEqual(next.routes[.app("us.zoom.xos")], Route(speaker: "headphones", volume: 1))
        XCTAssertEqual(next.routes[.speaker("acer")]?.volume, 0.5)
        withExtendedLifetime(backend) {}
    }

    // MARK: - Duplicate speaker names

    func testDuplicateSpeakerNamesAreNumberedAndRoutedSeparately() {
        let board = RoutingBoard()
        let first = Speaker(id: "acer-a", name: "Acer XFA240", symbol: "display", hasVolume: false, detail: "HDMI")
        let second = Speaker(id: "acer-b", name: "Acer XFA240", symbol: "display", hasVolume: false, detail: "HDMI")
        let mini = Speaker(id: "mini", name: "Mac mini", symbol: "macmini", hasVolume: true, detail: "Built-in")
        board.update(speakers: [mini, first, second], defaultSpeaker: "mini")
        board.update(apps: [BoardApp(id: "us.zoom.xos", name: "zoom.us", isPlaying: true),
                            BoardApp(id: "com.colliderli.iina", name: "IINA", isPlaying: true)])

        XCTAssertEqual(board.rows().map(\.speaker.name), ["Mac mini", "Acer XFA240 (1)", "Acer XFA240 (2)"])
        XCTAssertEqual(board.memory.speakers.map(\.name), ["Mac mini", "Acer XFA240", "Acer XFA240"],
                       "saved speaker names stay raw")

        board.move(.app("us.zoom.xos"), to: .speaker("acer-a"))
        board.move(.app("com.colliderli.iina"), to: .speaker("acer-b"))
        XCTAssertEqual(board.routes[.app("us.zoom.xos")]?.speaker, "acer-a")
        XCTAssertEqual(board.routes[.app("com.colliderli.iina")]?.speaker, "acer-b")

        // Unplugging one while an app waits keeps both visible and numbered.
        board.update(speakers: [mini, first], defaultSpeaker: "mini")
        XCTAssertEqual(board.rows().map(\.speaker.name), ["Mac mini", "Acer XFA240 (1)", "Acer XFA240 (2)"])

        // Once nothing waits for the unplugged duplicate, the lone connected one drops its number.
        board.move(.app("com.colliderli.iina"), to: .everythingElse)
        XCTAssertEqual(board.rows().map(\.speaker.name), ["Mac mini", "Acer XFA240"])
    }

    func testDuplicateSpeakerNamesUseConnectionKindWhenItDiffers() {
        let board = RoutingBoard()
        let hdmi = Speaker(id: "acer-hdmi", name: "Acer XFA240", symbol: "display", hasVolume: false, detail: "HDMI")
        let dp = Speaker(id: "acer-dp", name: "Acer XFA240", symbol: "display", hasVolume: false, detail: "DisplayPort")
        let hdmi2 = Speaker(id: "acer-hdmi-2", name: "Acer XFA240", symbol: "display", hasVolume: false, detail: "HDMI")
        board.update(speakers: [hdmi, dp], defaultSpeaker: "acer-hdmi")
        XCTAssertEqual(board.rows().map(\.speaker.name), ["Acer XFA240 (HDMI)", "Acer XFA240 (DisplayPort)"])

        board.update(speakers: [hdmi, dp, hdmi2], defaultSpeaker: "acer-hdmi")
        XCTAssertEqual(board.rows().map(\.speaker.name),
                       ["Acer XFA240 (HDMI 1)", "Acer XFA240 (DisplayPort)", "Acer XFA240 (HDMI 2)"])
    }

    func testSpeakerFromOlderVersionDecodesWithoutDetail() throws {
        let old = Data(#"{"id":"acer","name":"Acer XFA240","symbol":"display","hasVolume":false}"#.utf8)
        let speaker = try JSONDecoder().decode(Speaker.self, from: old)
        XCTAssertEqual(speaker.name, "Acer XFA240")
        XCTAssertNil(speaker.detail)
    }
}
