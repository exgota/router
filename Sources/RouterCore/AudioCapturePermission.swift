import CoreGraphics
import Foundation

/// The "System Audio Recording" permission. macOS has no public way to read it: without it a tap is
/// created normally and delivers silence, which would mute the app it was meant to move. So the
/// state is read from the TCC framework before any tap is made.
enum AudioCapturePermission {
    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
    /// The answer comes after the prompt, long after the call returned. Without `@escaping` Swift
    /// stops the app as soon as macOS keeps the block, so exactly when there is a prompt.
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) @Sendable (Bool) -> Void) -> Void

    private static var service: CFString { "kTCCServiceAudioCapture" as CFString }

    private static func function<T>(_ name: String, as type: T.Type) -> T? {
        guard let framework = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW),
              let symbol = dlsym(framework, name) else { return nil }
        return unsafeBitCast(symbol, to: type)
    }

    static var current: CapturePermission {
        // Screen recording permission covers system audio as well.
        if CGPreflightScreenCaptureAccess() { return .granted }
        guard let preflight = function("TCCAccessPreflight", as: Preflight.self) else { return .granted }
        return switch preflight(service, nil) {
        case 0: .granted
        case 1: .denied
        default: .undetermined
        }
    }

    static func request(_ completion: @escaping @Sendable (Bool) -> Void) {
        guard let request = function("TCCAccessRequest", as: Request.self) else { return completion(true) }
        request(service, nil, completion)
    }
}

/// Once macOS has told a running app no, the app keeps hearing no, also after it was switched on in
/// System Settings. A second copy of this executable hears the truth, so that one asks.
public enum PermissionCheck {
    private static let argument = "--check-permission"

    public static func isWanted(_ arguments: [String]) -> Bool { arguments.dropFirst().first == argument }

    public static func run() -> Never { exit(AudioCapturePermission.current == .granted ? 0 : 1) }

    static func isGranted() async -> Bool {
        guard let program = Bundle.main.executableURL else { return false }
        return await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = program
            process.arguments = [argument]
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus == 0) }
            do { try process.run() } catch { continuation.resume(returning: false) }
        }
    }
}
