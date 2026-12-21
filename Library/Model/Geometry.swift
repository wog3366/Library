import CoreGraphics

/// Layout of the square photo grid: equal columns separated by a fixed spacing.
struct GridMetrics: Equatable {
    var columns: Int
    var spacing: CGFloat
    var width: CGFloat

    var itemSide: CGFloat {
        guard columns > 0 else { return 0 }
        return max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
    }

    /// Frame of the item at `index`, with the grid's top-leading corner at `origin`.
    func frame(at index: Int, origin: CGPoint) -> CGRect {
        guard columns > 0, index >= 0 else { return .zero }
        let step = itemSide + spacing
        let row = index / columns
        let column = index % columns
        return CGRect(x: origin.x + CGFloat(column) * step,
                      y: origin.y + CGFloat(row) * step,
                      width: itemSide,
                      height: itemSide)
    }

    func index(at point: CGPoint, origin: CGPoint, count: Int) -> Int? {
        let step = itemSide + spacing
        guard columns > 0, step > 0 else { return nil }
        let x = point.x - origin.x
        let y = point.y - origin.y
        guard x >= 0, y >= 0 else { return nil }
        let column = min(Int(x / step), columns - 1)
        let row = Int(y / step)
        let index = row * columns + column
        return index < count ? index : nil
    }

    /// Like `index(at:)`, but a point between or beyond the items gives the closest one
    /// (used while dragging across the grid to select).
    func nearestIndex(at point: CGPoint, origin: CGPoint, count: Int) -> Int? {
        let step = itemSide + spacing
        guard columns > 0, step > 0, count > 0 else { return nil }
        let column = min(max(Int(floor((point.x - origin.x) / step)), 0), columns - 1)
        let row = max(Int(floor((point.y - origin.y) / step)), 0)
        return min(row * columns + column, count - 1)
    }
}

enum ViewerGeometry {
    /// The largest rectangle with the given aspect ratio (width / height) centred in `bounds`.
    static func fitRect(aspect: CGFloat, in bounds: CGRect) -> CGRect {
        guard aspect > 0, bounds.width > 0, bounds.height > 0 else { return bounds }
        if aspect > bounds.width / bounds.height {
            let height = bounds.width / aspect
            return CGRect(x: bounds.minX, y: bounds.midY - height / 2, width: bounds.width, height: height)
        } else {
            let width = bounds.height * aspect
            return CGRect(x: bounds.midX - width / 2, y: bounds.minY, width: width, height: bounds.height)
        }
    }

    /// Long side in pixels used for full-screen images, rounded up so the viewer and the
    /// slideshow share cache entries. Capped to keep memory reasonable.
    static func displayPixelSize(for size: CGSize, scale: CGFloat) -> Int {
        let longSide = max(size.width, size.height) * max(scale, 1)
        let rounded = Int((longSide / 256).rounded(.up)) * 256
        return min(max(rounded, 1024), 4096)
    }
}
