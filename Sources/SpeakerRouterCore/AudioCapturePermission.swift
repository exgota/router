import CoreGraphics
import Foundation

/// The "System Audio Recording" permission. macOS has no public way to read it: without it a tap is
/// created normally and delivers silence, which would mute the app it was meant to move. So the
/// state is read from the TCC framework before any tap is made.
enum AudioCapturePermission {
    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias Request = @convention(c) (CFString, CFDictionary?, @convention(block) @Sendable (Bool) -> Void) -> Void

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
