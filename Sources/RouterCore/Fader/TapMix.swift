import Foundation

/// The pure math of ProcessTap's render: ramped gain plus channel-layout
/// adaptation, split from the tap so it is unit-testable without a HAL.
/// Called from the real-time IO callback — no allocation, no locks.
enum TapMix {
    /// One output stream of a device and the 0-based stereo pair inside it.
    struct StereoStream: Equatable, Sendable {
        let index: Int
        let channels: Int
        let left: Int
        let right: Int

        /// Resolves a device's 1-based preferred stereo channels (from Core Audio's
        /// `kAudioDevicePropertyPreferredChannelsForStereo`) onto one output stream.
        static func resolve(streamChannelCounts: [Int], preferredChannels: (UInt32, UInt32)?) -> StereoStream {
            guard !streamChannelCounts.isEmpty else {
                return StereoStream(index: 0, channels: 2, left: 0, right: 1)
            }
            if let (left1, right1) = preferredChannels, left1 >= 1, right1 >= 1 {
                var offset = 0
                for (index, count) in streamChannelCounts.enumerated() where count > 0 {
                    let left = Int(left1) - 1 - offset
                    let right = Int(right1) - 1 - offset
                    if left >= 0, left < count, right >= 0, right < count {
                        return StereoStream(index: index, channels: count, left: left, right: right)
                    }
                    offset += count
                }
            }
            let firstCount = max(1, streamChannelCounts[0])
            return StereoStream(index: 0, channels: firstCount, left: 0, right: min(1, firstCount - 1))
        }
    }

    /// One interleaved buffer's shape: channel count, total sample count, and
    /// the 0-based stereo channel indices used when adapting between layouts.
    struct Layout {
        let channels: Int
        let count: Int
        let left: Int
        let right: Int

        init(channels: Int, count: Int, left: Int = 0, right: Int = 1) {
            let safeChannels = max(1, channels)
            self.channels = safeChannels
            self.count = count
            self.left = min(max(0, left), safeChannels - 1)
            self.right = min(max(0, right), safeChannels - 1)
        }
    }

    /// The gain ramp state: where it is, where it heads, how fast per frame.
    struct Gain {
        let current: Float
        let target: Float
        let ramp: Float
    }

    /// Applies the ramped gain while adapting the tap's channel layout to the
    /// output stream's. Equal layouts copy 1:1. A multi-channel stream tap
    /// (from a >2-channel interface) extracts its stereo pair at unity gain
    /// for stereo or mono outputs instead of attenuating across silent channels.
    /// A mono or stereo tap going to a wider interface places audio on the
    /// output's stereo pair and keeps the other channels silent. Returns the
    /// gain after the final frame.
    static func mix(input: UnsafePointer<Float>, inputLayout: Layout,
                    output: UnsafeMutablePointer<Float>, outputLayout: Layout,
                    gain: Gain) -> Float {
        let inChannels = inputLayout.channels
        let outChannels = outputLayout.channels
        let inLeft = inputLayout.left
        let inRight = inputLayout.right
        let outLeft = outputLayout.left
        let outRight = outputLayout.right
        let frames = min(inputLayout.count / inChannels, outputLayout.count / outChannels)
        let targetGain = gain.target
        let ramp = gain.ramp
        var frameGain = gain.current

        for frame in 0 ..< frames {
            frameGain += (targetGain - frameGain) * ramp
            let inBase = frame * inChannels
            let outBase = frame * outChannels
            if inChannels == outChannels {
                for channel in 0 ..< outChannels {
                    output[outBase + channel] = input[inBase + channel] * frameGain
                }
            } else if outChannels == 1 {
                if inChannels == 1 || inLeft == inRight {
                    output[outBase] = input[inBase + inLeft] * frameGain
                } else {
                    output[outBase] = (input[inBase + inLeft] + input[inBase + inRight]) * 0.5 * frameGain
                }
            } else if outChannels == 2 {
                output[outBase] = input[inBase + inLeft] * frameGain
                output[outBase + 1] = input[inBase + inRight] * frameGain
            } else {
                for channel in 0 ..< outChannels {
                    output[outBase + channel] = 0
                }
                if inChannels <= 2 {
                    output[outBase + outLeft] = input[inBase + inLeft] * frameGain
                    if outRight != outLeft {
                        output[outBase + outRight] = input[inBase + inRight] * frameGain
                    }
                } else {
                    let copyChannels = min(inChannels, outChannels)
                    for channel in 0 ..< copyChannels {
                        output[outBase + channel] = input[inBase + channel] * frameGain
                    }
                }
            }
        }
        // Snap once converged: stops the asymptotic tail (denormal-prone
        // when ramping to 0 on non-Apple-silicon FPUs).
        if abs(frameGain - targetGain) < 1e-6 {
            frameGain = targetGain
        }
        let written = frames * outChannels
        if written < outputLayout.count {
            output.advanced(by: written).update(repeating: 0, count: outputLayout.count - written)
        }
        return frameGain
    }
}
