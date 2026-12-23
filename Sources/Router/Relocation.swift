import AppKit

/// Opened straight from the disk image or the Downloads folder, macOS runs a read-only copy. That
/// one cannot be updated, and Chrome would lose track of it.
@MainActor
enum Relocation {
    static let isNeeded: Bool = {
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app" else { return false }
        let isReadOnly = (try? bundle.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
        return isReadOnly || bundle.pathComponents.contains("AppTranslocation")
    }()

    static func moveToApplications() throws {
        let manager = FileManager.default
        let folder = manager.isWritableFile(atPath: "/Applications") ? URL(filePath: "/Applications")
            : URL.homeDirectory.appending(path: "Applications")
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appending(path: Bundle.main.bundleURL.lastPathComponent)
        let staging = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
        defer { try? manager.removeItem(at: staging) }
        let copy = staging.appending(path: destination.lastPathComponent)
        try manager.copyItem(at: Bundle.main.bundleURL, to: copy)
        // Its owner has already told macOS to open it. Asking again about the same app helps nobody.
        try Process.run(URL(filePath: "/usr/bin/xattr"), arguments: ["-dr", "com.apple.quarantine", copy.path]).waitUntilExit()
        _ = try manager.replaceItemAt(destination, withItemAt: copy)
        restart(from: destination)
    }

    private static let replacing = "--replacing"

    /// Opens a new copy with the panel showing and quits. In the other order macOS sometimes opens
    /// nothing, because it has not noticed yet that the old one is gone.
    static func restart(from application: URL = Bundle.main.bundleURL) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = ["--open", replacing, String(ProcessInfo.processInfo.processIdentifier)]
        NSWorkspace.shared.openApplication(at: application, configuration: configuration) { _, error in
            Task { @MainActor in
                if let error { NSAlert(error: error).runModal() } else { NSApp.terminate(nil) }
            }
        }
    }

    /// In the new copy: returns once the old one has let go of the apps' sound.
    static func waitForOldCopy() async {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: replacing), arguments.indices.contains(index + 1),
              let old = pid_t(arguments[index + 1]) else { return }
        for _ in 0 ..< 100 where kill(old, 0) == 0 { try? await Task.sleep(for: .milliseconds(50)) }
    }
}
