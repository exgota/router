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
        board.rows().first { row in
            switch item {
            case .everythingElse: row.hasEverythingElse
            case let .app(id): row.apps.contains { $0.id == id }
            }
        }?.id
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
        XCTAssertEqual(backend.routes, ["us.zoom.xos": Route(speaker: "headphones", volume: 1)])
    }

    func testEverythingElseTakesOnlyAppsNobodyPlaced() {
        let (board, _) = makeBoard()
        board.move(zoom, to: .speaker("pa"))
        board.move(.everythingElse, to: .speaker("mini"))
        XCTAssertEqual(board.defaultSpeaker, "mini")
        XCTAssertEqual(speaker(of: chrome, on: board), "mini")
        XCTAssertEqual(speaker(of: zoom, on: board), "pa")
        XCTAssertEqual(Set(board.routes.keys), ["us.zoom.xos"])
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
        XCTAssertEqual(backend.routes["us.zoom.xos"]?.speaker, "headphones")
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
        XCTAssertEqual(board.routes["com.google.Chrome"], Route(speaker: "pa", volume: 0.4))
        board.setVolume(1, of: "com.google.Chrome")
        XCTAssertTrue(board.routes.isEmpty)
    }

    func testAppWithItsOwnSpeakerIsShownThereAndCanBeMoved() {
        let (board, _) = makeBoard()
        board.update(apps: [BoardApp(id: "us.zoom.xos", name: "zoom.us", isPlaying: true, ownSpeaker: "acer")])
        XCTAssertEqual(speaker(of: zoom, on: board), "acer")
        XCTAssertTrue(board.routes.isEmpty)
        board.move(zoom, to: .everythingElse)
        XCTAssertEqual(speaker(of: zoom, on: board), "pa")
        XCTAssertEqual(board.routes["us.zoom.xos"]?.speaker, "pa")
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
        XCTAssertEqual(next.routes["us.zoom.xos"], Route(speaker: "headphones", volume: 0.5))
        withExtendedLifetime(backend) {}
    }
}
