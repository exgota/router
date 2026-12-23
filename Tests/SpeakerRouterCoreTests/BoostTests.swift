@testable import SpeakerRouterCore
import XCTest

final class BoostTests: XCTestCase {
    private let sampleRate = 48000.0

    /// A stereo tone after the volume at `position` and the limiter, in buffers as Core Audio hands them over.
    private func play(hertz: Double, amplitude: Float, position: Float, seconds: Double = 1) -> [Float] {
        let gain = VolumeTaper.gain(position: position)
        var samples = (0 ..< Int(sampleRate * seconds)).flatMap { frame in
            let value = Float(sin(2 * .pi * hertz * Double(frame) / sampleRate)) * amplitude * gain
            return [value, value]
        }
        var limiter = PeakLimiter(sampleRate: sampleRate)
        defer { limiter.deallocate() }
        samples.withUnsafeMutableBufferPointer { buffer in
            for start in stride(from: 0, to: buffer.count, by: 1024) {
                limiter.process(buffer.baseAddress! + start, channels: 2, count: min(1024, buffer.count - start))
            }
        }
        return samples
    }

    /// How much of the sound is something else than the tone: 0 is clean.
    private func distortion(_ samples: [Float], hertz: Double) -> Double {
        let left = stride(from: samples.count / 2, to: samples.count, by: 2).map { Double(samples[$0]) }
        var sine = 0.0, cosine = 0.0, power = 0.0
        for (index, value) in left.enumerated() {
            let angle = 2 * .pi * hertz * Double(index) / sampleRate
            sine += value * sin(angle)
            cosine += value * cos(angle)
            power += value * value
        }
        let tone = 2 * (sine * sine + cosine * cosine) / Double(left.count)
        return (max(0, power - tone) / power).squareRoot()
    }

    func testVolumeRunsFromSilenceThroughUnchangedToTenDecibelsMore() {
        XCTAssertEqual(VolumeTaper.gain(position: 0), 0)
        XCTAssertEqual(VolumeTaper.gain(position: 1), 1)
        XCTAssertEqual(20 * log10(VolumeTaper.gain(position: 2)), 10, accuracy: 0.1)
        let steps = stride(from: Float(0), through: 2, by: 0.05).map(VolumeTaper.gain)
        XCTAssertTrue(zip(steps, steps.dropFirst()).allSatisfy { $0 < $1 })
    }

    func testQuietSoundIsBoostedInFull() {
        let peak = play(hertz: 440, amplitude: 0.1, position: 2).suffix(48000).max()!
        XCTAssertEqual(peak, 0.1 * VolumeTaper.gain(position: 2), accuracy: 0.001)
    }

    func testSoundAt100IsLeftAlone() {
        let samples = play(hertz: 440, amplitude: 1, position: 1)
        let delay = 96 * 2
        for index in stride(from: delay, to: samples.count, by: 997) {
            let frame = (index - delay) / 2
            XCTAssertEqual(samples[index], Float(sin(2 * .pi * 440 * Double(frame) / sampleRate)), accuracy: 0.0001)
        }
    }

    func testLoudSoundIsHeldBelowFullScaleWithoutCrackling() {
        for hertz in [60.0, 440, 5000] {
            let samples = play(hertz: hertz, amplitude: 1, position: 2)
            XCTAssertLessThanOrEqual(samples.map(abs).max()!, 1)
            XCTAssertLessThan(distortion(samples, hertz: hertz), 0.03, "\(hertz) Hz")
        }
        // What cutting the peaks off would do, so the limit above means something.
        let cut = play(hertz: 440, amplitude: 0.1, position: 1).map { max(-1, min(1, $0 * 31.7)) }
        XCTAssertGreaterThan(distortion(cut, hertz: 440), 0.2)
    }
}
