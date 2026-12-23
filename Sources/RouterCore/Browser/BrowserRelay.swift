import AppKit
import os

/// What this executable does when Chrome starts it: pass messages between the extension and the
/// running app, and keep looking for the app while it is closed. Ends when Chrome closes the pipe.
public enum BrowserRelay {
    /// Chrome passes the extension's address as the first argument.
    public static func isWanted(_ arguments: [String]) -> Bool {
        arguments.dropFirst().first?.hasPrefix("chrome-extension://") == true
    }

    public static func run() -> Never {
        signal(SIGPIPE, SIG_IGN)
        let browser = NSRunningApplication(processIdentifier: getppid())?.bundleIdentifier ?? ""
        let hello = try! JSONEncoder().encode(BrowserMessages.Hello(browser: browser))
        let application = OSAllocatedUnfairLock<Int32?>(initialState: nil)

        Thread.detachNewThread {
            while true {
                if let descriptor = BrowserMessages.connect(), BrowserMessages.write(hello, to: descriptor) {
                    application.withLock { $0 = descriptor }
                    tellExtension(isOpen: true)
                    while let message = BrowserMessages.read(from: descriptor) {
                        BrowserMessages.write(message, to: STDOUT_FILENO)
                    }
                    application.withLock { $0 = nil }
                    close(descriptor)
                    // The extension puts every tab back, also when the app crashed.
                    tellExtension(isOpen: false)
                }
                Thread.sleep(forTimeInterval: 1)
            }
        }
        while let message = BrowserMessages.read(from: STDIN_FILENO) {
            application.withLock { if let descriptor = $0 { BrowserMessages.write(message, to: descriptor) } }
        }
        exit(0)
    }

    private static func tellExtension(isOpen: Bool) {
        let status = try! JSONEncoder().encode(BrowserMessages.Status(isOpen: isOpen))
        BrowserMessages.write(status, to: STDOUT_FILENO)
    }
}
