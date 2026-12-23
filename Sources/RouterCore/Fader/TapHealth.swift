/// Notices a tap that no longer passes its app's sound on.
///
/// On macOS 26 a tap can start to deliver zeros while its app plays on, first in short gaps and then
/// for good, with every callback still on time. Nothing reports it, and only a new tap brings the
/// sound back (https://developer.apple.com/forums/thread/825780). An app that really is silent looks
/// the same, so each replacement in a row waits twice as long as the last. A needless one is not
/// heard: it either happens in silence or crossfades.
struct TapHealth {
    /// What a tap delivered, counted on the real-time thread.
    struct Count: Equatable {
        var frames = 0
        var silentFrames = 0
        /// Short runs of zeros in the middle of sound.
        var gaps = 0

        static func - (new: Count, old: Count) -> Count {
            Count(frames: new.frames - old.frames, silentFrames: new.silentFrames - old.silentFrames,
                  gaps: new.gaps - old.gaps)
        }
    }

    static let interval = 0.5
    static let longestWait = 32.0
    /// Music has none of these, and a broken tap has dozens a second.
    static let gapsAllowed = 2

    private var wait = 1.0
    private var brokenFor = 0.0

    /// Call every `interval` with what arrived since the last call. True means replace the tap now.
    mutating func isBroken(after count: Count) -> Bool {
        guard count.frames > 0 else { return false }
        guard count.silentFrames == count.frames || count.gaps > Self.gapsAllowed else {
            self = TapHealth()
            return false
        }
        brokenFor += Self.interval
        guard brokenFor >= wait else { return false }
        brokenFor = 0
        wait = min(wait * 2, Self.longestWait)
        return true
    }
}

/// Counts zeros in what a tap delivers. Called from the real-time IO callback: no allocation, no locks.
struct ZeroCounter {
    /// Shorter runs are the zero crossings of quiet sound, longer ones are pauses.
    static let gap = 32 ... 4800

    private(set) var count = TapHealth.Count()
    private var run = 0
    private var hasHeardSound = false

    mutating func read(_ samples: UnsafePointer<Float>, layout: TapMix.Layout) {
        let channels = max(1, layout.channels)
        let frames = layout.count / channels
        var silent = 0
        for frame in 0 ..< frames {
            var isSilent = true
            for channel in 0 ..< channels where samples[frame * channels + channel] != 0 { isSilent = false }
            if isSilent {
                silent += 1
                run += 1
            } else {
                if hasHeardSound, Self.gap.contains(run) { count.gaps += 1 }
                hasHeardSound = true
                run = 0
            }
        }
        count.frames += frames
        count.silentFrames += silent
    }
}
