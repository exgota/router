import Foundation

/// Lets quiet sound be boosted without loud sound crackling. It looks 2 ms ahead, and when a peak
/// would go over full scale it turns down just before the peak and slowly back up after it.
///
/// Real-time safe: all memory is allocated up front, so the owner has to call `deallocate`.
struct PeakLimiter {
    private static let maximumChannels = 32

    private let lookahead: Int
    private let delay: UnsafeMutablePointer<Float>
    private let attack: Float
    private let release: Float
    private var channels = 0
    private var position = 0
    /// The gain that keeps every peak in the delay under full scale, and for how long it is needed.
    private var needed: Float = 1
    private var hold = 0
    private var gain: Float = 1

    init(sampleRate: Double) {
        lookahead = max(1, Int(sampleRate * 0.002))
        delay = .allocate(capacity: lookahead * Self.maximumChannels)
        delay.initialize(repeating: 0, count: lookahead * Self.maximumChannels)
        // Five time constants within the lookahead: 99% of the way down when the peak comes out.
        attack = 1 - exp(-5 / Float(lookahead))
        release = 1 - exp(-1 / Float(sampleRate * 0.2))
    }

    func deallocate() { delay.deallocate() }

    mutating func process(_ samples: UnsafeMutablePointer<Float>, channels: Int, count: Int) {
        guard channels > 0, channels <= Self.maximumChannels else {
            for index in 0 ..< count { samples[index] = max(-1, min(1, samples[index])) }
            return
        }
        // A headset that switches to call quality changes its channels while playing.
        if channels != self.channels {
            self.channels = channels
            position = 0
            delay.update(repeating: 0, count: lookahead * Self.maximumChannels)
        }
        for frame in 0 ..< count / channels {
            let incoming = samples + frame * channels
            var peak: Float = 0
            for channel in 0 ..< channels { peak = max(peak, abs(incoming[channel])) }
            let limit = peak > 1 ? 1 / peak : 1
            if limit <= needed {
                (needed, hold) = (limit, lookahead)
            } else if hold > 0 {
                hold -= 1
            } else {
                needed += (limit - needed) * release
            }
            gain += (needed - gain) * attack
            let delayed = delay + position * channels
            for channel in 0 ..< channels {
                let sample = delayed[channel] * gain
                delayed[channel] = incoming[channel]
                incoming[channel] = max(-1, min(1, sample))
            }
            position = (position + 1) % lookahead
        }
    }
}
