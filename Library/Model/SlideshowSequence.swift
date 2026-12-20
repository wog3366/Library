import Foundation

/// The order in which a slideshow visits photos, endless in both directions.
///
/// In order: the photo after the last is the first again.
/// Shuffled: each pass is a new random order containing every photo once, and the same photo
/// never appears twice in a row across the boundary between two passes. Going back replays history.
struct SlideshowSequence {
    let count: Int
    let shuffle: Bool
    /// Shuffled mode: every photo index visited so far plus the prepared neighbours.
    private(set) var order: [Int]
    /// Shuffled mode: position in `order`. In-order mode: the photo index itself.
    private(set) var position: Int
    private let random: (Int) -> Int

    /// - Parameter random: returns a value in `0..<upperBound`; injectable for tests.
    init(count: Int, shuffle: Bool, start: Int?, random: @escaping (Int) -> Int = { Int.random(in: 0..<$0) }) {
        self.count = max(count, 0)
        self.shuffle = shuffle
        self.random = random
        let first = min(max(start ?? 0, 0), max(count - 1, 0))
        if shuffle && count > 0 {
            if start != nil {
                order = [first] + Self.shuffled(Array(0..<count).filter { $0 != first }, random: random)
            } else {
                order = Self.shuffled(Array(0..<count), random: random)
            }
            position = 0
        } else {
            order = []
            position = first
        }
    }

    var current: Int {
        guard count > 0 else { return 0 }
        return shuffle ? order[position] : position
    }

    @discardableResult
    mutating func next() -> Int {
        guard count > 1 else { return current }
        if shuffle {
            if position + 1 >= order.count {
                order.append(contentsOf: makeCycle(notStartingWith: order.last))
            }
            position += 1
        } else {
            position = (position + 1) % count
        }
        return current
    }

    @discardableResult
    mutating func previous() -> Int {
        guard count > 1 else { return current }
        if shuffle {
            if position == 0 {
                let cycle = makeCycle(notEndingWith: order.first)
                order.insert(contentsOf: cycle, at: 0)
                position = cycle.count
            }
            position -= 1
        } else {
            position = (position - 1 + count) % count
        }
        return current
    }

    /// Makes sure both neighbours exist so `upcoming` and `preceding` are stable.
    mutating func prepareNeighbours() {
        guard shuffle, count > 1 else { return }
        if position + 1 >= order.count {
            order.append(contentsOf: makeCycle(notStartingWith: order.last))
        }
        if position == 0 {
            let cycle = makeCycle(notEndingWith: order.first)
            order.insert(contentsOf: cycle, at: 0)
            position = cycle.count
        }
    }

    /// The photo `next()` would show. Call `prepareNeighbours()` first in shuffled mode.
    var upcoming: Int {
        guard count > 1 else { return current }
        if shuffle { return position + 1 < order.count ? order[position + 1] : current }
        return (position + 1) % count
    }

    /// The photo `previous()` would show. Call `prepareNeighbours()` first in shuffled mode.
    var preceding: Int {
        guard count > 1 else { return current }
        if shuffle { return position > 0 ? order[position - 1] : current }
        return (position - 1 + count) % count
    }

    private func makeCycle(notStartingWith previous: Int?) -> [Int] {
        var cycle = Self.shuffled(Array(0..<count), random: random)
        if let previous, count > 1, cycle.first == previous {
            cycle.swapAt(0, 1 + random(count - 1))
        }
        return cycle
    }

    private func makeCycle(notEndingWith following: Int?) -> [Int] {
        var cycle = Self.shuffled(Array(0..<count), random: random)
        if let following, count > 1, cycle.last == following {
            cycle.swapAt(count - 1, random(count - 1))
        }
        return cycle
    }

    /// Fisher–Yates shuffle.
    private static func shuffled(_ items: [Int], random: (Int) -> Int) -> [Int] {
        var result = items
        guard result.count > 1 else { return result }
        for index in stride(from: result.count - 1, to: 0, by: -1) {
            result.swapAt(index, random(index + 1))
        }
        return result
    }
}
