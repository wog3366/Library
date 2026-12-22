import CoreGraphics

/// Where the photos of the vertical scroll lie: one under the other and a little apart, each as wide as
/// the screen and as tall as its shape asks for. Zooming scales all of it, so this is the normal size.
struct ReaderLayout: Equatable {
    static let gap: CGFloat = 8

    let width: CGFloat
    /// The top of each photo, and at the end where one more would begin.
    private let tops: [CGFloat]

    /// `shapes` are the photos' widths divided by their heights.
    init(shapes: [CGFloat], width: CGFloat) {
        self.width = max(width, 0)
        var tops: [CGFloat] = [0]
        tops.reserveCapacity(shapes.count + 1)
        var top: CGFloat = 0
        for shape in shapes {
            let height = shape.isFinite && shape > 0 ? (self.width / shape).rounded() : self.width
            top += max(height, 1) + Self.gap
            tops.append(top)
        }
        self.tops = tops
    }

    var count: Int { tops.count - 1 }

    var height: CGFloat { max(tops[count] - Self.gap, 0) }

    func frame(at index: Int) -> CGRect {
        CGRect(x: 0, y: tops[index], width: width, height: tops[index + 1] - tops[index] - Self.gap)
    }

    /// The photo at `y` (the gap below a photo counts as part of it), or the nearest one. Nil without photos.
    func index(at y: CGFloat) -> Int? {
        guard count > 0 else { return nil }
        var low = 0
        var high = count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if tops[middle] <= y { low = middle } else { high = middle - 1 }
        }
        return low
    }

    /// The photos that show between two heights.
    func indexes(from top: CGFloat, to bottom: CGFloat) -> Range<Int> {
        guard bottom > top, let first = index(at: top), let last = index(at: bottom) else { return 0..<0 }
        return first..<(last + 1)
    }
}

/// How large the pictures of the vertical scroll are read.
enum ReaderPicture {
    private static let steps: [CGFloat] = [640, 1024, 1536, 2048, 3072, 4096, 6144, 8192, 12_288]
    /// More than an iPhone photo has at its largest size on screen; a very long picture is read smaller.
    static let mostPixels: CGFloat = 24_000_000

    /// The long side, in pixels, of a picture that looks sharp `width` pixels wide, in steps so that a
    /// little zooming does not read it anew. `available` is the photo's own long side (0: not known).
    /// What counts is the width: a tall picture needs a long side many times that.
    static func longSide(shape: CGFloat, width: CGFloat, available: Int) -> Int {
        let shape = shape.isFinite && shape > 0 ? shape : 1
        let needed = shape >= 1 ? width : width / shape
        let step = steps.first { $0 >= needed } ?? steps[steps.count - 1]
        let mostForMemory = (mostPixels * max(shape, 1 / shape)).squareRoot()
        let long = min(step, mostForMemory, steps[steps.count - 1])
        return Int(max(1, available > 0 ? min(long, CGFloat(available)) : long))
    }
}
