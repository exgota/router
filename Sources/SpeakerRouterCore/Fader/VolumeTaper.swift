import Foundation

/// Slider-position → amplitude-gain mapping for the per-app process tap. 1 is the sound as it is.
///
/// A linear position→amplitude map crams every audible step into the bottom
/// of the travel — 0.5 is only −6 dB, still loud, then the last sliver does
/// everything (the "loud, then nothing" complaint). The system volume slider
/// tapers, so the per-app tap must too or the two controls feel nothing alike.
/// Cube law is the standard audio-fader taper: equal slider travel ≈ equal
/// perceived-loudness change. Kept pure and free of HAL imports so it unit-tests
/// in the hostless bundle.
///
/// Above 1 it boosts, up to 10 dB at 2, which is heard as about twice as loud. The cube law would
/// give 18 dB there, and nearly all of that would only end up in the limiter.
enum VolumeTaper {
    static func gain(position: Float) -> Float {
        let p = max(0, min(RoutingBoard.loudest, position))
        return p <= 1 ? p * p * p : pow(p, 5 / 3)
    }
}
