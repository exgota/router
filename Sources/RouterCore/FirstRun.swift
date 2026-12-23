import Foundation
import Observation

/// What someone does the first time: move an app, then a Chrome tab. It follows what happens on the
/// board, so nothing has to be confirmed, and it picks up where it stopped after a restart.
@MainActor
@Observable
public final class FirstRun {
    public enum Step: String, Sendable {
        case app, chrome, tab, farewell, finished
    }

    /// What the panel says right now.
    public enum Guide: Equatable, Sendable {
        case oneSpeaker
        /// Nothing is playing, so there is a tune to try it with.
        case tune, playSomething
        case app
        /// macOS is asking, or was told no.
        case permission, denied
        case chrome
        case playTab, tab
        case microphone
        case farewell
    }

    public private(set) var step: Step {
        didSet { if step != oldValue { save(step) } }
    }

    private static let browser = "com.google.Chrome"
    @ObservationIgnored private let board: RoutingBoard
    @ObservationIgnored private let hasChrome: () -> Bool
    @ObservationIgnored private let save: (Step) -> Void

    /// Someone who already moved apps with an older version has nothing left to learn.
    public init(board: RoutingBoard, step: Step?, hasChrome: @escaping () -> Bool, save: @escaping (Step) -> Void = { _ in }) {
        self.board = board
        self.step = step ?? (board.memory.placements.keys.contains { $0 != BoardApp.tune } ? .finished : .app)
        self.hasChrome = hasChrome
        self.save = save
        // Otherwise a restart halfway through the first step would look like an older version's memory.
        if step == nil { save(self.step) }
        follow()
    }

    public var guide: Guide? {
        switch step {
        case .app, .chrome, .tab:
            switch board.permission {
            case .undetermined: return .permission
            case .denied: return .denied
            case .granted: break
            }
        case .farewell, .finished: break
        }
        switch step {
        case .app where board.connected.count < 2: return .oneSpeaker
        case .app where board.hasPlayingApp: return .app
        case .app: return board.tune?.isPlaying == true && board.memory.placements[BoardApp.tune] != nil ? .playSomething : .tune
        case .chrome: return .chrome
        case .tab where board.isBrowserAsking: return .microphone
        case .tab: return (board.browsers[Self.browser] ?? []).isEmpty ? .playTab : .tab
        case .farewell: return .farewell
        case .finished: return nil
        }
    }

    /// Chrome, or a tab, is for another day.
    public func skip() {
        if step == .chrome || step == .tab { step = .farewell }
    }

    public func panelClosed() {
        board.stopTune()
        if step == .farewell { step = .finished }
    }

    private var next: Step? {
        switch step {
        case .app where board.hasMovedApp: hasChrome() ? .chrome : .farewell
        case .chrome where board.browsers[Self.browser] != nil: .tab
        case .tab where board.hasMovedTab: .farewell
        default: nil
        }
    }

    private func follow() {
        withObservationTracking { advance() } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
    }

    private func advance() {
        // Until it stands still: only what the last step looked at is watched from here on.
        while let next { step = next }
        // The tune is there for silence. Once it plays it stays until a real app was moved.
        let isPlaying = board.tune?.isPlaying == true
        board.offerTune(step == .app && board.connected.count > 1 && (isPlaying || !board.hasPlayingApp))
    }
}
