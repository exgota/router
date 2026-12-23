import Foundation

/// The app's end of the connection to browsers that have the extension.
@MainActor
final class BrowserLink {
    private struct Connection {
        let browser: BoardApp.ID
        /// Nil until the extension has reported them, and for an extension of another version.
        var tabs: [BrowserTab]?
    }

    /// Two profiles of one browser are two connections.
    private var connections: [Int32: Connection] = [:]
    private let writing = DispatchQueue(label: "com.exgota.router.browser")
    private let onTabs: (BoardApp.ID, [BrowserTab]?) -> Void
    private let onStuck: (BrowserTab.ID, StuckReason, String) -> Void
    private let onMoved: (BrowserTab.ID) -> Void

    /// `onTabs` gets a browser's tabs, or nil when it is gone.
    init(onTabs: @escaping (BoardApp.ID, [BrowserTab]?) -> Void, onStuck: @escaping (BrowserTab.ID, StuckReason, String) -> Void,
         onMoved: @escaping (BrowserTab.ID) -> Void) {
        self.onTabs = onTabs
        self.onStuck = onStuck
        self.onMoved = onMoved
        signal(SIGPIPE, SIG_IGN)
        guard let listener = BrowserMessages.listen() else { return }
        Thread.detachNewThread { [weak self] in
            while true {
                let descriptor = accept(listener, nil, nil)
                if descriptor >= 0 { Self.serve(descriptor, for: self) } else if errno != EINTR { return }
            }
        }
    }

    private nonisolated static func serve(_ descriptor: Int32, for link: BrowserLink?) {
        Thread.detachNewThread { [weak link] in
            func onMain(_ work: @escaping @MainActor @Sendable (BrowserLink) -> Void) {
                DispatchQueue.main.async { [weak link] in
                    MainActor.assumeIsolated { if let link { work(link) } }
                }
            }
            let decoder = JSONDecoder()
            if let first = BrowserMessages.read(from: descriptor),
               let hello = try? decoder.decode(BrowserMessages.Hello.self, from: first), !hello.browser.isEmpty {
                onMain {
                    $0.connections[descriptor] = Connection(browser: hello.browser)
                    $0.send(.init(version: BrowserMessages.extensionVersion), to: descriptor)
                }
                while let message = BrowserMessages.read(from: descriptor) {
                    guard let report = try? decoder.decode(BrowserMessages.Report.self, from: message) else { continue }
                    onMain { $0.received(report, from: descriptor) }
                }
            }
            onMain { $0.disconnected(descriptor) }
        }
    }

    private func received(_ report: BrowserMessages.Report, from descriptor: Int32) {
        guard let browser = connections[descriptor]?.browser else { return }
        if let tabs = report.tabs {
            let isCurrent = BrowserMessages.extensionVersion == nil || report.version == BrowserMessages.extensionVersion
            connections[descriptor]?.tabs = !isCurrent ? nil : tabs.map {
                BrowserTab(id: "\(browser)|\($0.id)", browser: browser, title: $0.title, site: $0.site,
                           icon: Data(base64Encoded: $0.icon), isPlaying: $0.isPlaying)
            }
            reportTabs(of: browser)
        }
        if let stuck = report.stuck { onStuck("\(browser)|\(stuck.id)", stuck.reason, stuck.problem) }
        if let moved = report.moved { onMoved("\(browser)|\(moved)") }
    }

    private func disconnected(_ descriptor: Int32) {
        let browser = connections.removeValue(forKey: descriptor)?.browser
        // After whatever is still being written.
        writing.async { close(descriptor) }
        if let browser { reportTabs(of: browser) }
    }

    private func reportTabs(of browser: BoardApp.ID) {
        let mine = connections.sorted { $0.key < $1.key }.map(\.value).filter { $0.browser == browser }.compactMap(\.tabs)
        onTabs(browser, mine.isEmpty ? nil : mine.flatMap(\.self))
    }

    /// Each extension picks out its own tabs.
    func send(_ speakers: [BrowserTab.ID: String]) {
        for (descriptor, connection) in connections where connection.tabs != nil {
            let mine = speakers.compactMap { tab, speaker in Self.tab(tab, of: connection).map { ($0, speaker) } }
            send(.init(sounds: Dictionary(uniqueKeysWithValues: mine)), to: descriptor)
        }
    }

    func reload(_ tab: BrowserTab.ID) {
        for (descriptor, connection) in connections {
            if let id = Self.tab(tab, of: connection) { send(.init(reload: id), to: descriptor) }
        }
    }

    /// What the extension calls it. Nil for a tab of another browser.
    private static func tab(_ id: BrowserTab.ID, of connection: Connection) -> String? {
        let prefix = connection.browser + "|"
        return id.hasPrefix(prefix) ? String(id.dropFirst(prefix.count)) : nil
    }

    private func send(_ orders: BrowserMessages.Orders, to descriptor: Int32) {
        guard let message = try? JSONEncoder().encode(orders) else { return }
        writing.async { BrowserMessages.write(message, to: descriptor) }
    }
}
