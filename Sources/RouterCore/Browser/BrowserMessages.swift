import Foundation

/// How the app and its Chrome extension talk. Chrome starts this app's executable a second time as
/// a relay (`BrowserRelay`), which passes messages on to the running app (`BrowserLink`) over a
/// socket. A message is its length in four bytes and then JSON, on both sides, because that is the
/// format Chrome uses.
enum BrowserMessages {
    /// The relay's first message, so the app knows whose tabs these are.
    struct Hello: Codable {
        let browser: String
    }

    /// From the extension: every tab that has made sound, one that could not be moved, or one that
    /// arrived at its speaker.
    struct Report: Decodable {
        struct Tab: Decodable {
            let id: String
            let title: String
            let site: String
            let icon: String
            let isPlaying: Bool
        }
        struct Stuck: Decodable {
            let id: String
            let reason: StuckReason
            /// What Chrome said, for the log.
            let problem: String
        }
        /// Of the extension, with every list of tabs.
        let version: String?
        let tabs: [Tab]?
        let stuck: Stuck?
        let moved: String?
    }

    /// To the extension.
    struct Orders: Encodable {
        /// Every tab that needs something else than Chrome's normal output, and its speaker's name.
        var sounds: [String: String]?
        var reload: String?
        /// Of the extension that belongs to this app. An older one starts again to load it.
        var version: String?
    }

    /// Chrome keeps running the extension it has when an update of this app brings a new one. The two
    /// may no longer understand each other.
    static let extensionVersion: String? = Bundle.main
        .url(forResource: "manifest", withExtension: "json", subdirectory: "Chrome Extension")
        .flatMap { try? JSONSerialization.jsonObject(with: Data(contentsOf: $0)) as? [String: Any] }
        .flatMap { $0["version"] as? String }

    /// From the relay to the extension: whether the app is there.
    struct Status: Encodable {
        let isOpen: Bool
    }

    static let folder = URL.applicationSupportDirectory.appending(path: "Router")
    private static let socketPath = folder.appending(path: "browser.socket").path
    private static let longestMessage = 32 * 1024 * 1024

    /// Waits for the next message. Nil when the other side is gone.
    static func read(from descriptor: Int32) -> Data? {
        guard let header = readExactly(4, from: descriptor) else { return nil }
        let length = Int(header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
        guard length <= longestMessage else { return nil }
        return readExactly(length, from: descriptor)
    }

    @discardableResult
    static func write(_ message: Data, to descriptor: Int32) -> Bool {
        let bytes = withUnsafeBytes(of: UInt32(message.count)) { Data($0) } + message
        return bytes.withUnsafeBytes { buffer in
            var sent = 0
            while sent < buffer.count {
                let count = Darwin.write(descriptor, buffer.baseAddress! + sent, buffer.count - sent)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return false }
                sent += count
            }
            return true
        }
    }

    private static func readExactly(_ count: Int, from descriptor: Int32) -> Data? {
        var data = Data(count: count)
        let isComplete = data.withUnsafeMutableBytes { buffer in
            var received = 0
            while received < count {
                let more = Darwin.read(descriptor, buffer.baseAddress! + received, count - received)
                if more < 0, errno == EINTR { continue }
                guard more > 0 else { return false }
                received += more
            }
            return true
        }
        return isComplete ? data : nil
    }

    // MARK: - The socket

    static func listen() -> Int32? {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        unlink(socketPath)
        guard let descriptor = openSocket({ Darwin.bind($0, $1, $2) }) else { return nil }
        // Only this person's own programs may connect.
        chmod(socketPath, 0o600)
        guard Darwin.listen(descriptor, 8) == 0 else {
            close(descriptor)
            return nil
        }
        return descriptor
    }

    static func connect() -> Int32? { openSocket { Darwin.connect($0, $1, $2) } }

    private static func openSocket(_ use: (Int32, UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32? {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let isShortEnough = withUnsafeMutableBytes(of: &address.sun_path) { path in
            socketPath.utf8.count < path.count && { path.copyBytes(from: socketPath.utf8); return true }()
        }
        let status = withUnsafePointer(to: address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                use(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard isShortEnough, status == 0 else {
            close(descriptor)
            return nil
        }
        return descriptor
    }
}
