@testable import RouterCore
import XCTest

@MainActor
final class FirstRunTests: XCTestCase {
    private let zoom = BoardItem.app("us.zoom.xos")
    private let tune = BoardItem.app(BoardApp.tune)
    private let chrome = "com.google.Chrome"
    private var saved: [FirstRun.Step] = []

    private func start(apps: [BoardApp] = DemoBackend.apps, hasChrome: Bool = true, step: FirstRun.Step? = nil,
                       board: RoutingBoard = RoutingBoard()) -> (FirstRun, RoutingBoard, DemoBackend) {
        let backend = DemoBackend(board: board)
        board.update(apps: apps)
        board.update(tabs: nil, of: chrome)
        let firstRun = FirstRun(board: board, step: step, hasChrome: { hasChrome }) { self.saved.append($0) }
        return (firstRun, board, backend)
    }

    /// It follows the board by itself, a moment after each change.
    private func followed() async { for _ in 0 ..< 10 { await Task.yield() } }

    func testAnAppAndThenATab() async {
        let (firstRun, board, _) = start()
        XCTAssertEqual(firstRun.guide, .app)
        XCTAssertNil(board.tune)
        board.move(zoom, to: .speaker("headphones"))
        await followed()
        XCTAssertEqual(firstRun.guide, .chrome)
        board.update(tabs: [], of: chrome)
        await followed()
        XCTAssertEqual(firstRun.guide, .playTab)
        board.update(tabs: DemoBackend.tabs, of: chrome)
        XCTAssertEqual(firstRun.guide, .tab)
        let tab = DemoBackend.tabs[0].id
        board.move(.tab(tab), to: .speaker("mini"))
        await followed()
        XCTAssertEqual(firstRun.guide, .tab, "Chrome has not said yet that it worked")
        board.tabIsStuck(tab, .page)
        await followed()
        XCTAssertEqual(firstRun.guide, .tab)
        board.move(.tab(tab), to: .speaker("mini"))
        board.tabMoved(tab)
        await followed()
        XCTAssertEqual(firstRun.guide, .farewell)
        firstRun.panelClosed()
        XCTAssertNil(firstRun.guide)
        XCTAssertEqual(saved, [.app, .chrome, .tab, .farewell, .finished])
    }

    func testTheTuneIsThereForSilenceOnly() async {
        let (firstRun, board, backend) = start(apps: [])
        XCTAssertEqual(firstRun.guide, .tune)
        XCTAssertNil(backend.tune)
        board.pickUp(tune)
        XCTAssertEqual(backend.tune, TuneSound(speaker: "pa", gain: 1))
        board.move(tune, to: .speaker("mini"))
        XCTAssertEqual(backend.tune, TuneSound(speaker: "mini", gain: 1))
        XCTAssertTrue(backend.routes.isEmpty, "the tune is not another app's sound and needs no permission")
        XCTAssertEqual(firstRun.guide, .playSomething)

        board.update(apps: DemoBackend.apps)
        await followed()
        XCTAssertNotNil(board.tune, "it keeps playing until a real app was moved")
        XCTAssertEqual(firstRun.guide, .app)
        board.move(zoom, to: .speaker("headphones"))
        await followed()
        XCTAssertNil(board.tune)
        XCTAssertNil(backend.tune)
        XCTAssertNil(board.memory.placements[BoardApp.tune])
    }

    func testATuneNobodyTouchedMakesWayForARealApp() async {
        let (firstRun, board, _) = start(apps: [])
        XCTAssertNotNil(board.tune)
        board.update(apps: DemoBackend.apps)
        await followed()
        XCTAssertNil(board.tune)
        XCTAssertEqual(firstRun.guide, .app)
    }

    func testClosingThePanelStopsTheTune() async {
        let (firstRun, board, backend) = start(apps: [])
        board.pickUp(tune)
        board.move(tune, to: .speaker("mini"))
        firstRun.panelClosed()
        XCTAssertNil(backend.tune)
        XCTAssertEqual(firstRun.guide, .tune)
    }

    func testNothingHasMovedBeforeMacOSAllowsIt() async {
        let (firstRun, board, _) = start()
        board.move(zoom, to: .speaker("headphones"))
        board.update(permission: .undetermined)
        await followed()
        XCTAssertEqual(firstRun.guide, .permission)
        board.update(permission: .denied)
        await followed()
        XCTAssertEqual(firstRun.guide, .denied)
        board.update(permission: .granted)
        await followed()
        XCTAssertEqual(firstRun.guide, .chrome)
    }

    func testDroppingAnAppWhereItAlreadyPlaysTeachesNothing() async {
        let (firstRun, board, _) = start()
        board.move(zoom, to: .speaker("pa"))
        await followed()
        XCTAssertEqual(firstRun.guide, .app)
    }

    func testOneSpeaker() async {
        let (firstRun, board, _) = start(apps: [])
        board.update(speakers: [DemoBackend.speakers[0]], defaultSpeaker: "pa")
        await followed()
        XCTAssertEqual(firstRun.guide, .oneSpeaker)
        XCTAssertNil(board.tune)
        board.update(speakers: DemoBackend.speakers, defaultSpeaker: "pa")
        await followed()
        XCTAssertEqual(firstRun.guide, .tune)
    }

    func testWithoutChromeAndWithoutInterest() async {
        let (firstRun, board, _) = start(hasChrome: false)
        board.move(zoom, to: .speaker("headphones"))
        await followed()
        XCTAssertEqual(firstRun.guide, .farewell)

        let (other, otherBoard, _) = start()
        otherBoard.move(zoom, to: .speaker("headphones"))
        await followed()
        other.skip()
        XCTAssertEqual(other.guide, .farewell)
    }

    func testARestartWhileMacOSBlocksTheFirstMove() async {
        let (_, board, _) = start()
        board.move(zoom, to: .speaker("headphones"))
        board.update(permission: .denied)
        await followed()
        let (firstRun, _, _) = start(step: saved.last, board: RoutingBoard(memory: board.memory))
        await followed()
        XCTAssertEqual(firstRun.guide, .chrome, "it was switched on in the meantime, and the lesson goes on")
    }

    func testItGoesOnWhereItStopped() async {
        XCTAssertEqual(start(step: .chrome).0.guide, .chrome)
        let known = RoutingBoard()
        _ = DemoBackend(board: known)
        known.move(zoom, to: .speaker("headphones"))
        XCTAssertNil(start(board: RoutingBoard(memory: known.memory)).0.guide, "an earlier version's user knows the way")
    }

    func testATabWaitsForTheAnswerAboutTheMicrophone() async {
        let (firstRun, board, backend) = start(step: .tab)
        board.update(tabs: DemoBackend.tabs, of: chrome)
        let tab = DemoBackend.tabs[0].id
        board.move(.tab(tab), to: .speaker("mini"))
        board.tabIsStuck(tab, .asking)
        await followed()
        XCTAssertEqual(firstRun.guide, .microphone)
        XCTAssertNotNil(backend.tabs[tab], "the browser keeps trying")
        board.tabMoved(tab)
        await followed()
        XCTAssertEqual(firstRun.guide, .farewell)
    }
}
