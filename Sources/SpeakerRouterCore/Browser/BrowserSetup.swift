import AppKit

/// Puts what Chrome needs in place: the extension's folder, and a file that lets the extension
/// start this app's relay. Only the person can add the extension itself.
public enum BrowserSetup {
    private static let relayName = "com.exgota.speaker_router"
    /// Fixed by the key in the extension's manifest.
    private static let extensionID = "bppinpfiachgiipndkollpcmpoefigml"
    private static let settingsFolders = [
        "com.google.Chrome": "Google/Chrome",
        "com.google.chrome.for.testing": "Google/ChromeForTesting",
    ]

    public static let extensionFolder = BrowserMessages.folder.appending(path: "Chrome Extension")

    public static func supports(_ browser: BoardApp.ID) -> Bool { settingsFolders[browser] != nil }

    public static func install(for browser: BoardApp.ID) throws {
        guard let settings = settingsFolders[browser] else { return }
        try installRelay(in: URL.applicationSupportDirectory.appending(path: settings))
        try copyExtension()
    }

    /// The app may have been moved or updated since the setup.
    public static func refresh() {
        for settings in settingsFolders.values {
            let folder = URL.applicationSupportDirectory.appending(path: settings)
            if FileManager.default.fileExists(atPath: relayFile(in: folder).path) { try? installRelay(in: folder) }
        }
        if FileManager.default.fileExists(atPath: extensionFolder.path) { try? copyExtension() }
    }

    private static func relayFile(in settings: URL) -> URL {
        settings.appending(path: "NativeMessagingHosts/\(relayName).json")
    }

    private static func installRelay(in settings: URL) throws {
        let file = relayFile(in: settings)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let content: [String: Any] = [
            "name": relayName, "description": "Speaker Router", "type": "stdio",
            "path": Bundle.main.executablePath ?? "", "allowed_origins": ["chrome-extension://\(extensionID)/"],
        ]
        try JSONSerialization.data(withJSONObject: content, options: [.prettyPrinted, .withoutEscapingSlashes])
            .write(to: file, options: .atomic)
    }

    /// File by file, because Chrome keeps using this folder.
    private static func copyExtension() throws {
        guard let source = Bundle.main.url(forResource: "Chrome Extension", withExtension: nil) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let manager = FileManager.default
        try manager.createDirectory(at: extensionFolder, withIntermediateDirectories: true)
        for file in try manager.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) {
            try Data(contentsOf: file).write(to: extensionFolder.appending(path: file.lastPathComponent), options: .atomic)
        }
    }
}
