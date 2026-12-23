import Observation
import Sparkle

/// Looks for a new version once a day and downloads it. It is installed when the app quits, or when
/// someone presses Restart in the panel.
@MainActor
@Observable
final class Updates: NSObject, SPUUpdaterDelegate {
    private(set) var readyVersion: String?
    @ObservationIgnored private var install: (() -> Void)?
    @ObservationIgnored private lazy var controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self,
                                                                                   userDriverDelegate: nil)

    func start() { controller.startUpdater() }

    func check() { controller.checkForUpdates(nil) }

    func restart() { install?() }

    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                             immediateInstallationBlock install: @escaping () -> Void) -> Bool {
        let version = item.displayVersionString
        nonisolated(unsafe) let install = install
        MainActor.assumeIsolated {
            self.install = install
            readyVersion = version
        }
        return true
    }
}
