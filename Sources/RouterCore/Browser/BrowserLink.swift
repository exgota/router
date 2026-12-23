import Foundation

/// The app's end of the connection to browsers that have the extension.
@MainActor
final class BrowserLink {
    private struct Connection {
        let browser: BoardApp.ID
        var tabs: [BrowserTab] = []
    }

    /// Two profiles of one browser are two connections.
    private var connections: [Int32: Connection] = [:]
    private let writing = DispatchQueue(label: "com.exgota.router.browser")
    private let onTabs: (BoardApp.ID, [BrowserTab]?) -> Void
    private let onStuck: (BrowserTab.ID, StuckReason) -> Void
    private let onMoved: (BrowserTab.ID) -> Void

    /// `onTabs` gets a browser's tabs, or nil when it is gone.
    init(onTabs: @escaping (BoardApp.ID, [BrowserTab]?) -> Void, onStuck: @escaping (BrowserTab.ID, StuckReason) -> Void,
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
                onMain { $0.connections[descriptor] = Connection(browser: hello.browser) }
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
            connections[descriptor]?.tabs = tabs.map {
                BrowserTab(id: "\(browser)|\($0.id)", browser: browser, title: $0.title, site: $0.site,
                           icon: Data(base64Encoded: $0.icon), isPlaying: $0.isPlaying)
            }
            reportTabs(of: browser)
        }
        if let stuck = report.stuck { onStuck("\(browser)|\(stuck.id)", stuck.reason) }
        if let moved = report.moved { onMoved("\(browser)|\(moved)") }
    }

    private func disconnected(_ descriptor: Int32) {
        let browser = connections.removeValue(forKey: descriptor)?.browser
        // After whatever is still being written.
        writing.async { close(descriptor) }
        if let browser { reportTabs(of: browser) }
    }

    private func reportTabs(of browser: BoardApp.ID) {
        let mine = connections.sorted { $0.key < $1.key }.map(\.value).filter { $0.browser == browser }
        onTabs(browser, mine.isEmpty ? nil : mine.flatMap(\.tabs))
    }

    /// Each extension picks out its own tabs.
    func send(_ sounds: [BrowserTab.ID: BrowserMessages.Orders.Sound]) {
        for (descriptor, connection) in connections {
            let prefix = connection.browser + "|"
            let mine = sounds.filter { $0.key.hasPrefix(prefix) }.map { (String($0.key.dropFirst(prefix.count)), $0.value) }
            let orders = BrowserMessages.Orders(sounds: Dictionary(uniqueKeysWithValues: mine))
            guard let message = try? JSONEncoder().encode(orders) else { continue }
            writing.async { BrowserMessages.write(message, to: descriptor) }
        }
    }
}
