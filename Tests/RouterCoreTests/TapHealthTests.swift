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

    /// How many half seconds pass before each replacement.
    private func replacements(_ health: inout TapHealth, _ count: TapHealth.Count, looks: Int) -> [Int] {
        (1 ... looks).filter { _ in health.isBroken(after: count) }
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

    func testReplacesASilentTapAfterASecondAndThenLessAndLessOften() {
        var health = TapHealth()
        let silent = TapHealth.Count(frames: 24000, silentFrames: 24000)
        XCTAssertEqual(replacements(&health, silent, looks: 14), [2, 6, 14])
        XCTAssertEqual(replacements(&health, silent, looks: 1200).count, 2 + (1200 - 16 - 32) / 64)
    }

    func testReplacesATapWithGapsAndLeavesAFewAlone() {
        var health = TapHealth()
        XCTAssertEqual(replacements(&health, .init(frames: 24000, silentFrames: 9000, gaps: 18), looks: 3), [2])
        health = TapHealth()
        XCTAssertEqual(replacements(&health, .init(frames: 24000, silentFrames: 1000, gaps: 2), looks: 50), [])
    }

    func testSoundMakesItQuickAgainAndAnIdleAppIsLeftAlone() {
        var health = TapHealth()
        let silent = TapHealth.Count(frames: 24000, silentFrames: 24000)
        _ = replacements(&health, silent, looks: 100)
        XCTAssertEqual(replacements(&health, .init(), looks: 100), [])
        _ = health.isBroken(after: .init(frames: 24000, silentFrames: 12000))
        XCTAssertEqual(replacements(&health, silent, looks: 3), [2])
    }
}
