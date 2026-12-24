@testable import RouterCore
import XCTest

final class TapMixTests: XCTestCase {
    private let unity = TapMix.Gain(current: 1, target: 1, ramp: 1)

    func testMultiChannelStreamToStereoKeepsFullLoudness() {
        // 8-channel audio interface playing stereo on channels 1-2 (0-based 0, 1) with channels 3-8 silent.
        let input: [Float] = [
            0.5, -0.25, 0, 0, 0, 0, 0, 0,
            -0.75, 0.4, 0, 0, 0, 0, 0, 0,
        ]
        var output = [Float](repeating: 99, count: 4)
        _ = TapMix.mix(
            input: input,
            inputLayout: .init(channels: 8, count: input.count, left: 0, right: 1),
            output: &output,
            outputLayout: .init(channels: 2, count: output.count),
            gain: unity
        )
        XCTAssertEqual(output, [0.5, -0.25, -0.75, 0.4])
    }

    func testMultiChannelStreamHonorsPreferredStereoPair() {
        // Stereo configured on outputs 3 & 4 (0-based 2, 3) of an 8-channel interface.
        let input: [Float] = [0, 0, 0.6, -0.3, 0, 0, 0, 0]
        var output = [Float](repeating: 0, count: 2)
        _ = TapMix.mix(
            input: input,
            inputLayout: .init(channels: 8, count: input.count, left: 2, right: 3),
            output: &output,
            outputLayout: .init(channels: 2, count: output.count),
            gain: unity
        )
        XCTAssertEqual(output, [0.6, -0.3])
    }

    func testMultiChannelStreamToMonoAveragesOnlyStereoPair() {
        // Moving an 8-channel interface's stereo signal to a mono Bluetooth HFP headset must not divide by 8.
        let input: [Float] = [0.8, 0.4, 0, 0, 0, 0, 0, 0]
        var output = [Float](repeating: 0, count: 1)
        _ = TapMix.mix(
            input: input,
            inputLayout: .init(channels: 8, count: input.count, left: 0, right: 1),
            output: &output,
            outputLayout: .init(channels: 1, count: output.count),
            gain: unity
        )
        XCTAssertEqual(output[0], 0.6, accuracy: 1e-6)
    }

    func testStereoToMultiChannelWritesOnlyPreferredStereoPair() {
        let input: [Float] = [0.5, -0.5]
        var output = [Float](repeating: 1, count: 6)
        _ = TapMix.mix(
            input: input,
            inputLayout: .init(channels: 2, count: input.count),
            output: &output,
            outputLayout: .init(channels: 6, count: output.count, left: 2, right: 3),
            gain: unity
        )
        XCTAssertEqual(output, [0, 0, 0.5, -0.5, 0, 0])
    }

    func testNormalStereoAndMonoConversionsUnchanged() {
        let stereo: [Float] = [0.25, -0.5, 0.75, 0.1]
        var outStereo = [Float](repeating: 0, count: 4)
        _ = TapMix.mix(input: stereo, inputLayout: .init(channels: 2, count: 4),
                       output: &outStereo, outputLayout: .init(channels: 2, count: 4), gain: unity)
        XCTAssertEqual(outStereo, stereo)

        var outMono = [Float](repeating: 0, count: 2)
        _ = TapMix.mix(input: stereo, inputLayout: .init(channels: 2, count: 4),
                       output: &outMono, outputLayout: .init(channels: 1, count: 2), gain: unity)
        XCTAssertEqual(outMono[0], -0.125, accuracy: 1e-6)
        XCTAssertEqual(outMono[1], 0.425, accuracy: 1e-6)

        let mono: [Float] = [0.4, -0.2]
        var outFromMono = [Float](repeating: 0, count: 4)
        _ = TapMix.mix(input: mono, inputLayout: .init(channels: 1, count: 2),
                       output: &outFromMono, outputLayout: .init(channels: 2, count: 4), gain: unity)
        XCTAssertEqual(outFromMono, [0.4, 0.4, -0.2, -0.2])
    }

    func testStereoStreamResolutionMapsAcrossSingleAndMultiStreamDevices() {
        XCTAssertEqual(TapMix.StereoStream.resolve(streamChannelCounts: [8], preferredChannels: (1, 2)),
                       .init(index: 0, channels: 8, left: 0, right: 1))
        XCTAssertEqual(TapMix.StereoStream.resolve(streamChannelCounts: [8], preferredChannels: (3, 4)),
                       .init(index: 0, channels: 8, left: 2, right: 3))
        XCTAssertEqual(TapMix.StereoStream.resolve(streamChannelCounts: [2, 2], preferredChannels: (3, 4)),
                       .init(index: 1, channels: 2, left: 0, right: 1))
        XCTAssertEqual(TapMix.StereoStream.resolve(streamChannelCounts: [16], preferredChannels: nil),
                       .init(index: 0, channels: 16, left: 0, right: 1))
        XCTAssertEqual(TapMix.StereoStream.resolve(streamChannelCounts: [8], preferredChannels: (99, 100)),
                       .init(index: 0, channels: 8, left: 0, right: 1))
        XCTAssertEqual(TapMix.StereoStream.resolve(streamChannelCounts: [1], preferredChannels: nil),
                       .init(index: 0, channels: 1, left: 0, right: 0))
    }
}
