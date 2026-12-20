import XCTest
@testable import Library

final class SlideshowSequenceTests: XCTestCase {
    func testInOrderWrapsBothWays() {
        var sequence = SlideshowSequence(count: 3, shuffle: false, start: 1)
        XCTAssertEqual(sequence.current, 1)
        XCTAssertEqual(sequence.next(), 2)
        XCTAssertEqual(sequence.next(), 0, "the last photo is followed by the first")
        XCTAssertEqual(sequence.previous(), 2, "going back from the first photo reaches the last")
        XCTAssertEqual(sequence.upcoming, 0)
        XCTAssertEqual(sequence.preceding, 1)
    }

    func testShuffleStartsAtRequestedPhoto() {
        let sequence = SlideshowSequence(count: 8, shuffle: true, start: 5)
        XCTAssertEqual(sequence.current, 5)
    }

    func testShuffleVisitsEveryPhotoOncePerPass() {
        var sequence = SlideshowSequence(count: 6, shuffle: true, start: nil)
        var firstPass = [sequence.current]
        for _ in 0..<5 { firstPass.append(sequence.next()) }
        XCTAssertEqual(Set(firstPass), Set(0..<6))

        var secondPass: [Int] = []
        for _ in 0..<6 { secondPass.append(sequence.next()) }
        XCTAssertEqual(Set(secondPass), Set(0..<6), "each new pass is a full reshuffle")
    }

    func testShuffleNeverRepeatsAPhotoBackToBack() {
        for seed in 0..<40 {
            var state = UInt64(seed + 1)
            let random: (Int) -> Int = { upper in
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return Int((state >> 33) % UInt64(upper))
            }
            var sequence = SlideshowSequence(count: 3, shuffle: true, start: nil, random: random)
            var previous = sequence.current
            for _ in 0..<60 {
                let current = sequence.next()
                XCTAssertNotEqual(current, previous, "seed \(seed)")
                previous = current
            }
            for _ in 0..<60 {
                let current = sequence.previous()
                XCTAssertNotEqual(current, previous, "seed \(seed), backwards")
                previous = current
            }
        }
    }

    func testShuffleGoingBackReplaysHistory() {
        var sequence = SlideshowSequence(count: 10, shuffle: true, start: 2)
        var history = [sequence.current]
        for _ in 0..<14 { history.append(sequence.next()) }
        for expected in history.dropLast().reversed() {
            XCTAssertEqual(sequence.previous(), expected)
        }
    }

    func testNeighboursMatchMoves() {
        var sequence = SlideshowSequence(count: 7, shuffle: true, start: 0)
        for _ in 0..<20 {
            sequence.prepareNeighbours()
            let upcoming = sequence.upcoming
            let preceding = sequence.preceding
            var forward = sequence
            XCTAssertEqual(forward.next(), upcoming)
            var backward = sequence
            XCTAssertEqual(backward.previous(), preceding)
            sequence.next()
        }
    }

    func testSinglePhotoAndEmptyAreSafe() {
        var single = SlideshowSequence(count: 1, shuffle: true, start: 0)
        XCTAssertEqual(single.next(), 0)
        XCTAssertEqual(single.previous(), 0)
        let empty = SlideshowSequence(count: 0, shuffle: true, start: nil)
        XCTAssertEqual(empty.current, 0)
    }

    func testIntervalOptions() {
        XCTAssertEqual(SlideshowInterval.options.count, 11)
        XCTAssertEqual(SlideshowInterval.label(at: SlideshowInterval.defaultIndex), "5秒")
        XCTAssertEqual(SlideshowInterval.label(at: 10), "自動遷移なし")
        XCTAssertNil(SlideshowInterval.seconds(at: 10))
        XCTAssertEqual(SlideshowInterval.seconds(at: 9), 180)
        XCTAssertEqual(SlideshowInterval.clamped(-3), 0)
        XCTAssertEqual(SlideshowInterval.clamped(42), 10)
    }
}
