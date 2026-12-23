@testable import RouterCore
import XCTest

final class TapHealthTests: XCTestCase {
    private func count(_ samples: [Float], channels: Int = 1) -> TapHealth.Count {
        var counter = ZeroCounter()
        for start in stride(from: 0, to: samples.count, by: 512 * channels) {
            let part = Array(samples[start ..< min(start + 512 * channels, samples.count)])
            counter.read(part, layout: .init(channels: channels, count: part.count))
        }
        return counter.count
    }

    private func tone(_ frames: Int) -> [Float] { (0 ..< frames).map { Float(sin(Double($0) * 0.0576 + 0.1)) } }
    private func zeros(_ frames: Int) -> [Float] { .init(repeating: 0, count: frames) }

    private let silent = TapHealth.Count(frames: 12000, silentFrames: 12000)
    private let sound = TapHealth.Count(frames: 12000)

    /// After which looks, counted from 1, the tap is replaced.
    private func replacements(_ health: inout TapHealth, _ counts: [TapHealth.Count]) -> [Int] {
        counts.indices.filter { health.needsReplacement(after: counts[$0]) }.map { $0 + 1 }
    }

    func testCountsGapsInSoundButNotPausesOrSingleZeros() {
        XCTAssertEqual(count(tone(4800)), .init(frames: 4800, silentFrames: 0, gaps: 0))
        XCTAssertEqual(count(tone(700) + zeros(512) + tone(700) + zeros(512) + tone(700)).gaps, 2)
        XCTAssertEqual(count(tone(700) + zeros(1) + tone(700)).gaps, 0)
        XCTAssertEqual(count(zeros(900) + tone(700) + zeros(9600) + tone(700)).gaps, 0)
    }

    func testOneSilentChannelIsNotSilence() {
        let left: [Float] = tone(2000).flatMap { [$0, 0] }
        XCTAssertEqual(count(left, channels: 2), .init(frames: 2000, silentFrames: 0, gaps: 0))
    }

    func testReplacesASilentTapQuicklyAndThenLessAndLessOften() {
        var health = TapHealth()
        XCTAssertEqual(replacements(&health, .init(repeating: silent, count: 93)), [3, 9, 21, 45, 69, 93])
    }

    /// What dying taps delivered on macOS 26. The first kept a trickle of sound, the second had short gaps.
    func testReplacesATapThatIsNotEntirelySilent() {
        var health = TapHealth()
        XCTAssertEqual(replacements(&health, [
            .init(frames: 28160, silentFrames: 12547, gaps: 2), .init(frames: 31232, silentFrames: 30050, gaps: 2),
            .init(frames: 25088, silentFrames: 24300, gaps: 1), .init(frames: 29696, silentFrames: 28908, gaps: 0),
        ]), [3])
        health = TapHealth()
        XCTAssertEqual(replacements(&health, .init(repeating: .init(frames: 31744, silentFrames: 1196, gaps: 26), count: 3)), [3])
    }

    func testLeavesATapAloneThatRecoversByItself() {
        var health = TapHealth()
        let blip = TapHealth.Count(frames: 27648, silentFrames: 2484, gaps: 1)
        let longBlip = TapHealth.Count(frames: 28672, silentFrames: 12655, gaps: 0)
        XCTAssertEqual(replacements(&health, .init(repeating: blip, count: 50)), [])
        XCTAssertEqual(replacements(&health, [longBlip, longBlip] + .init(repeating: sound, count: 20) + [longBlip, longBlip]), [])
    }

    func testOnlyLastingSoundMakesItQuickAgain() {
        var health = TapHealth()
        _ = replacements(&health, .init(repeating: silent, count: 93))
        XCTAssertEqual(replacements(&health, .init(repeating: sound, count: 19) + .init(repeating: silent, count: 24)), [43])
        XCTAssertEqual(replacements(&health, .init(repeating: sound, count: 20) + .init(repeating: silent, count: 3)), [23])
    }

    func testAnAppThatPlaysNothingIsLeftAlone() {
        var health = TapHealth()
        XCTAssertEqual(replacements(&health, .init(repeating: .init(), count: 100)), [])
    }
}
