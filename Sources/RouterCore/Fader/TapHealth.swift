/// Notices a tap that no longer passes its app's sound on.
///
/// On macOS 26 a tap can start to deliver zeros while its app plays on, usually after the Mac was busy
/// for a moment: at first in short gaps or with a trickle of sound left, then for good, and with every
/// callback on time. Nothing reports it, and only a new tap brings the sound back
/// (https://developer.apple.com/forums/thread/825780). macOS 15 and 27 did not in the same tests.
///
/// An app that really is silent looks the same, so each replacement in a row waits twice as long as the
/// last. A needless one is not heard: it either happens in silence or crossfades.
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

        /// A tap that recovers by itself loses less than a tenth of a second.
        var isBroken: Bool { silentFrames * 10 >= frames || gaps > 2 }
    }

    static let isNeeded = if #available(macOS 27, *) { false } else if #available(macOS 26, *) { true } else { false }

    static let interval = 0.25
    static let firstWait = 0.75
    static let longestWait = 6.0
    /// This much sound without a gap, and the tap counts as healthy again.
    static let recovery = 5.0

    private var wait = firstWait
    private var brokenFor = 0.0
    private var cleanFor = 0.0

    /// Call every `interval` with what arrived since the last call. True means replace the tap now.
    mutating func needsReplacement(after count: Count) -> Bool {
        guard count.frames > 0 else { return false }
        guard count.isBroken else {
            cleanFor += Self.interval
            if cleanFor >= Self.recovery { self = TapHealth() }
            return false
        }
        cleanFor = 0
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
