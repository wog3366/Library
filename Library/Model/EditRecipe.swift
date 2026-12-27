import CoreGraphics
import Foundation

/// Aspect ratio choices for cropping.
enum CropAspect: String, Codable, CaseIterable, Identifiable, Sendable {
    case original
    case free
    case square
    case ratio4x3
    case ratio3x4
    case ratio16x9
    case ratio9x16

    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: return String(localized: "オリジナル")
        case .free: return String(localized: "自由")
        case .square: return String(localized: "正方形")
        case .ratio4x3: return "4:3"
        case .ratio3x4: return "3:4"
        case .ratio16x9: return "16:9"
        case .ratio9x16: return "9:16"
        }
    }

    /// Width / height in pixels, or nil when the crop is unconstrained.
    func ratio(imageSize: CGSize) -> CGFloat? {
        switch self {
        case .original: return imageSize.height > 0 ? imageSize.width / imageSize.height : nil
        case .free: return nil
        case .square: return 1
        case .ratio4x3: return 4.0 / 3.0
        case .ratio3x4: return 3.0 / 4.0
        case .ratio16x9: return 16.0 / 9.0
        case .ratio9x16: return 9.0 / 16.0
        }
    }

    var rotated: CropAspect {
        switch self {
        case .ratio4x3: return .ratio3x4
        case .ratio3x4: return .ratio4x3
        case .ratio16x9: return .ratio9x16
        case .ratio9x16: return .ratio16x9
        default: return self
        }
    }
}

/// A non-destructive edit: geometry first (quarter turns, mirroring, then straightening), then the
/// crop, then colour. The crop rectangle is normalised (0...1, origin top-left) in the canvas: the
/// rotated and mirrored image turned by `angle`, inside its bounding box (`CropSpace`). Without
/// straightening the canvas is the image itself, as in recipes saved before 1.0.6.
struct EditRecipe: Codable, Equatable, Sendable {
    var quarterTurns = 0
    var flipped = false
    /// Straightening in degrees, clockwise on screen (−45…45). Added in 1.0.6.
    var angle = 0.0
    var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    var aspect: CropAspect = .free
    // Colour. Brightness (−0.4…0.4), contrast (0.6…1.4) and saturation (0…2) keep their first ranges;
    // the others, added in 1.0.6, are −1…1 (sharpness 0…1), 0 being no change.
    var exposure = 0.0
    var highlights = 0.0
    var shadows = 0.0
    var brightness = 0.0
    var contrast = 1.0
    var blackPoint = 0.0
    var saturation = 1.0
    var vibrance = 0.0
    var warmth = 0.0
    var tint = 0.0
    var sharpness = 0.0
    var vignette = 0.0

    // Seconds in the untouched original. Zero end means through the last frame.
    var trimStart = 0.0
    var trimEnd = 0.0
    // Preserve the resolution of edits made with the size control in 1.3.2.
    var outputScale = 1.0

    enum CodingKeys: String, CodingKey {
        case quarterTurns, flipped, angle, crop, aspect
        case exposure, highlights, shadows, brightness, contrast, blackPoint, saturation, vibrance, warmth, tint
        case sharpness, vignette, trimStart, trimEnd, outputScale
    }

    static let fullCrop = CGRect(x: 0, y: 0, width: 1, height: 1)
    static let angleRange: ClosedRange<Double> = -45...45

    var hasCrop: Bool {
        abs(crop.minX) > 0.0005 || abs(crop.minY) > 0.0005
            || abs(crop.width - 1) > 0.0005 || abs(crop.height - 1) > 0.0005
    }

    var hasStraightening: Bool { abs(angle) > 0.001 }

    /// Every colour value: what the colour preview depends on.
    var colorValues: [Double] {
        [exposure, highlights, shadows, brightness, contrast, blackPoint, saturation, vibrance, warmth, tint,
         sharpness, vignette]
    }

    var hasColorChange: Bool {
        zip(colorValues, EditRecipe().colorValues).contains { abs($0 - $1) > 0.0005 }
    }

    var isIdentity: Bool {
        ((quarterTurns % 4) + 4) % 4 == 0 && !flipped && !hasStraightening && !hasCrop && !hasColorChange
            && trimStart == 0 && trimEnd == 0 && outputScale == 1
    }

    /// Rotates the displayed image 90° counter-clockwise, keeping the crop on the same content. The
    /// straightening turns with the photo and stays as it is.
    mutating func rotateCounterclockwise() {
        crop = CGRect(x: crop.minY, y: 1 - crop.maxX, width: crop.height, height: crop.width)
        quarterTurns = flipped ? (quarterTurns + 1) % 4 : (quarterTurns + 3) % 4
        aspect = aspect.rotated
    }

    /// Mirrors the displayed image left to right, keeping the crop on the same content; mirrored, the
    /// straightening turns the other way.
    mutating func flipHorizontally() {
        crop = CGRect(x: 1 - crop.maxX, y: crop.minY, width: crop.width, height: crop.height)
        flipped.toggle()
        angle = -angle
    }

    /// Pixel size of the image after the quarter turns (before straightening and cropping).
    func orientedSize(of size: CGSize) -> CGSize {
        quarterTurns % 2 == 0 ? size : CGSize(width: size.height, height: size.width)
    }

    /// Where the crop lives, for a photo of this (upright) pixel size.
    func cropSpace(for size: CGSize) -> CropSpace {
        CropSpace(imageSize: orientedSize(of: size), angle: angle)
    }
}

extension EditRecipe {
    /// Recipes saved before 1.0.6 have only some of the values: the others mean no change. Values out
    /// of range, which only a damaged or made-up backup has, are brought back into it.
    init(from decoder: any Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ current: T) throws -> T {
            try values.decodeIfPresent(T.self, forKey: key) ?? current
        }
        func read(_ key: CodingKeys, _ current: Double, in range: ClosedRange<Double>) throws -> Double {
            let value: Double = try read(key, current)
            return min(max(value, range.lowerBound), range.upperBound)
        }
        quarterTurns = try read(.quarterTurns, quarterTurns) % 4
        flipped = try read(.flipped, flipped)
        angle = try read(.angle, angle, in: Self.angleRange)
        crop = try read(.crop, crop)
        let bounds = Self.fullCrop.insetBy(dx: -0.01, dy: -0.01)
        if !bounds.contains(crop) || crop.width < 0.000_1 || crop.height < 0.000_1 { crop = Self.fullCrop }
        aspect = try read(.aspect, aspect)
        exposure = try read(.exposure, exposure, in: -1...1)
        highlights = try read(.highlights, highlights, in: -1...1)
        shadows = try read(.shadows, shadows, in: -1...1)
        brightness = try read(.brightness, brightness, in: -0.4...0.4)
        contrast = try read(.contrast, contrast, in: 0.6...1.4)
        blackPoint = try read(.blackPoint, blackPoint, in: -1...1)
        saturation = try read(.saturation, saturation, in: 0...2)
        vibrance = try read(.vibrance, vibrance, in: -1...1)
        warmth = try read(.warmth, warmth, in: -1...1)
        tint = try read(.tint, tint, in: -1...1)
        sharpness = try read(.sharpness, sharpness, in: 0...1)
        vignette = try read(.vignette, vignette, in: -1...1)
        trimStart = max(0, try read(.trimStart, trimStart))
        trimEnd = max(0, try read(.trimEnd, trimEnd))
        outputScale = try read(.outputScale, outputScale, in: 0.1...1)
    }
}

/// A side or corner of the crop frame, dragged to resize it.
enum CropHandle: CaseIterable, Identifiable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    var id: Self { self }
    var movesLeft: Bool { self == .topLeft || self == .left || self == .bottomLeft }
    var movesRight: Bool { self == .topRight || self == .right || self == .bottomRight }
    var movesTop: Bool { self == .topLeft || self == .top || self == .topRight }
    var movesBottom: Bool { self == .bottomLeft || self == .bottom || self == .bottomRight }
    var isCorner: Bool { (movesLeft || movesRight) && (movesTop || movesBottom) }

    /// Where the handle sits on the frame.
    func point(in rect: CGRect) -> CGPoint {
        CGPoint(x: movesLeft ? rect.minX : (movesRight ? rect.maxX : rect.midX),
                y: movesTop ? rect.minY : (movesBottom ? rect.maxY : rect.midY))
    }
}

/// Where a crop lives: the photo (pixel size after the quarter turns) turned by `angle` degrees
/// (clockwise on screen) inside its bounding box, the canvas. A crop is normalised to the canvas and
/// has to lie inside the turned photo. All the frame's moves of the editor are worked out here.
struct CropSpace: Equatable {
    var imageSize: CGSize
    var angle: Double

    private var radians: CGFloat { CGFloat(angle * .pi / 180) }

    /// The turned photo's bounding box, in pixels.
    var canvasSize: CGSize {
        let c = abs(cos(radians))
        let s = abs(sin(radians))
        return CGSize(width: imageSize.width * c + imageSize.height * s,
                      height: imageSize.width * s + imageSize.height * c)
    }

    /// The smallest crop: 6% of the photo's shorter side each way.
    var minimumSize: CGSize {
        let side = max(1, min(imageSize.width, imageSize.height) * 0.06)
        let canvas = canvasSize
        return CGSize(width: side / max(canvas.width, 1), height: side / max(canvas.height, 1))
    }

    /// Width / height of a crop in pixels.
    func pixelRatio(of crop: CGRect) -> CGFloat {
        let canvas = canvasSize
        return crop.width * canvas.width / max(crop.height * canvas.height, 0.000_001)
    }

    /// Turns a point (pixels from the canvas centre, y down) clockwise by `degrees`.
    private static func turned(_ point: CGPoint, by degrees: Double) -> CGPoint {
        let r = CGFloat(degrees * .pi / 180)
        return CGPoint(x: point.x * cos(r) - point.y * sin(r), y: point.x * sin(r) + point.y * cos(r))
    }

    /// Whether every corner of the crop is on the photo (half a pixel of slack).
    func isValid(_ crop: CGRect) -> Bool {
        let canvas = canvasSize
        guard canvas.width > 0, canvas.height > 0, crop.width > 0, crop.height > 0 else { return false }
        let halfWidth = imageSize.width / 2 + 0.5
        let halfHeight = imageSize.height / 2 + 0.5
        for x in [crop.minX, crop.maxX] {
            for y in [crop.minY, crop.maxY] {
                let onPhoto = Self.turned(CGPoint(x: (x - 0.5) * canvas.width, y: (y - 0.5) * canvas.height), by: -angle)
                if abs(onPhoto.x) > halfWidth || abs(onPhoto.y) > halfHeight { return false }
            }
        }
        return true
    }

    /// The largest crop with this pixel ratio (width / height), centred.
    func largestSize(ratio: CGFloat) -> CGSize {
        let canvas = canvasSize
        guard ratio > 0, canvas.width > 0, canvas.height > 0 else { return .zero }
        let c = abs(cos(radians))
        let s = abs(sin(radians))
        let width = min(imageSize.width / (c + s / ratio), imageSize.height / (s + c / ratio))
        return CGSize(width: width / canvas.width, height: width / ratio / canvas.height)
    }

    /// A crop of this size as close to `center` as it can be. Coming from `previous` (a centre where
    /// a crop of this size was on the photo), it slides along the photo's edge; otherwise it moves
    /// toward the middle.
    func placed(size: CGSize, center: CGPoint, from previous: CGPoint? = nil) -> CGRect {
        func rect(_ c: CGPoint) -> CGRect {
            CGRect(x: c.x - size.width / 2, y: c.y - size.height / 2, width: size.width, height: size.height)
        }
        if isValid(rect(center)) { return rect(center) }
        if let previous, isValid(rect(previous)) {
            let x = Self.furthest(from: previous.x, to: center.x) { isValid(rect(CGPoint(x: $0, y: previous.y))) }
            let y = Self.furthest(from: previous.y, to: center.y) { isValid(rect(CGPoint(x: x, y: $0))) }
            return rect(CGPoint(x: x, y: y))
        }
        let middle = CGPoint(x: 0.5, y: 0.5)
        guard isValid(rect(middle)) else { return rect(middle) }
        // The shortest way toward the middle that puts it on the photo.
        var outside: CGFloat = 0
        var inside: CGFloat = 1
        for _ in 0..<24 {
            let step = (outside + inside) / 2
            let point = CGPoint(x: center.x + (middle.x - center.x) * step, y: center.y + (middle.y - center.y) * step)
            if isValid(rect(point)) { inside = step } else { outside = step }
        }
        return rect(CGPoint(x: center.x + (middle.x - center.x) * inside, y: center.y + (middle.y - center.y) * inside))
    }

    /// The value from `start` (valid) toward `end` that goes furthest while `valid` holds.
    private static func furthest(from start: CGFloat, to end: CGFloat, _ valid: (CGFloat) -> Bool) -> CGFloat {
        if valid(end) { return end }
        var low: CGFloat = 0
        var high: CGFloat = 1
        for _ in 0..<24 {
            let middle = (low + high) / 2
            if valid(start + (end - start) * middle) { low = middle } else { high = middle }
        }
        return start + (end - start) * low
    }

    /// `crop` put on the photo: no larger than fits with its shape, as close to where it was as it can be.
    func fitted(_ crop: CGRect) -> CGRect {
        let largest = largestSize(ratio: pixelRatio(of: crop))
        var size = crop.size
        if size.width > largest.width || size.height > largest.height { size = largest }
        let minimum = minimumSize
        size.width = max(size.width, min(minimum.width, largest.width))
        size.height = max(size.height, min(minimum.height, largest.height))
        return placed(size: size, center: CGPoint(x: crop.midX, y: crop.midY))
    }

    /// The largest crop with this pixel ratio, as close to `crop`'s middle as it can be.
    func largest(ratio: CGFloat, around crop: CGRect) -> CGRect {
        placed(size: largestSize(ratio: ratio), center: CGPoint(x: crop.midX, y: crop.midY))
    }

    /// Pinching and moving the photo under the frame: `base` (the crop when the fingers came down)
    /// made `scale` times smaller about `anchor` (a point of the crop, 0…1 of its size), and moved by
    /// `offset` (canvas units at the start). It stays between the smallest crop and the largest that
    /// fits, on the photo.
    func zoomed(_ base: CGRect, scale: CGFloat, anchor: CGPoint, offset: CGSize, previous: CGRect) -> CGRect {
        guard base.width > 0, base.height > 0 else { return previous }
        let largest = largestSize(ratio: pixelRatio(of: base))
        let minimum = minimumSize
        let most = min(largest.width / base.width, largest.height / base.height)
        let least = min(max(minimum.width / base.width, minimum.height / base.height), most)
        let factor = min(max(1 / max(scale, 0.000_1), least), most)
        let size = CGSize(width: base.width * factor, height: base.height * factor)
        let held = CGPoint(x: base.minX + anchor.x * base.width, y: base.minY + anchor.y * base.height)
        let center = CGPoint(x: held.x + (0.5 - anchor.x) * size.width - offset.width * factor,
                             y: held.y + (0.5 - anchor.y) * size.height - offset.height * factor)
        let sameSize = abs(size.width - previous.width) < 1e-9 && abs(size.height - previous.height) < 1e-9
        return placed(size: size, center: center, from: sameSize ? CGPoint(x: previous.midX, y: previous.midY) : nil)
    }

    /// Where dragging `handle` by `delta` (canvas units) from `start` would put the frame, keeping
    /// `ratio` (pixel width / height) when there is one. `resized` then keeps it on the photo.
    func dragged(_ start: CGRect, handle: CropHandle, by delta: CGSize, ratio: CGFloat?) -> CGRect {
        var minX = start.minX
        var maxX = start.maxX
        var minY = start.minY
        var maxY = start.maxY
        if handle.movesLeft { minX += delta.width }
        if handle.movesRight { maxX += delta.width }
        if handle.movesTop { minY += delta.height }
        if handle.movesBottom { maxY += delta.height }
        let minimum = minimumSize
        if maxX - minX < minimum.width {
            if handle.movesLeft { minX = maxX - minimum.width } else if handle.movesRight { maxX = minX + minimum.width }
        }
        if maxY - minY < minimum.height {
            if handle.movesTop { minY = maxY - minimum.height } else if handle.movesBottom { maxY = minY + minimum.height }
        }
        guard let ratio, ratio > 0 else { return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY) }
        let canvas = canvasSize
        let shape = ratio * canvas.height / max(canvas.width, 1)
        var width = maxX - minX
        var height = maxY - minY
        let sideways = handle.movesLeft || handle.movesRight
        let upDown = handle.movesTop || handle.movesBottom
        if sideways && upDown {
            if width / max(height, 1e-9) > shape { width = height * shape } else { height = width / shape }
        } else if sideways {
            height = width / shape
        } else {
            width = height * shape
        }
        if width < minimum.width {
            width = minimum.width
            height = width / shape
        }
        if height < minimum.height {
            height = minimum.height
            width = height * shape
        }
        // The sides that are not dragged stay; a dragged side keeps the frame's middle the other way.
        let x = handle.movesLeft ? start.maxX - width : (handle.movesRight ? start.minX : start.midX - width / 2)
        let y = handle.movesTop ? start.maxY - height : (handle.movesBottom ? start.minY : start.midY - height / 2)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// `desired` kept on the photo (and inside `limit`, the part of the canvas on screen), coming from
    /// `previous`: as far as it can go, sideways first and then up or down so that a frame stopped by
    /// one edge still follows the other way.
    func resized(from previous: CGRect, to desired: CGRect, keepingShape: Bool, within limit: CGRect? = nil) -> CGRect {
        let bounds = limit.map { $0.insetBy(dx: -0.000_5, dy: -0.000_5) }
        func fits(_ rect: CGRect) -> Bool { isValid(rect) && (bounds?.contains(rect) ?? true) }
        if fits(desired) { return desired }
        guard fits(previous) else { return isValid(previous) ? previous : fitted(desired) }
        func edges(_ minX: CGFloat, _ maxX: CGFloat, _ minY: CGFloat, _ maxY: CGFloat) -> CGRect {
            CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        }
        func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
        if keepingShape {
            let t = Self.furthest(from: 0, to: 1) { step in
                fits(edges(mix(previous.minX, desired.minX, step), mix(previous.maxX, desired.maxX, step),
                              mix(previous.minY, desired.minY, step), mix(previous.maxY, desired.maxY, step)))
            }
            return edges(mix(previous.minX, desired.minX, t), mix(previous.maxX, desired.maxX, t),
                         mix(previous.minY, desired.minY, t), mix(previous.maxY, desired.maxY, t))
        }
        let tx = Self.furthest(from: 0, to: 1) { step in
            fits(edges(mix(previous.minX, desired.minX, step), mix(previous.maxX, desired.maxX, step), previous.minY, previous.maxY))
        }
        let minX = mix(previous.minX, desired.minX, tx)
        let maxX = mix(previous.maxX, desired.maxX, tx)
        let ty = Self.furthest(from: 0, to: 1) { step in
            fits(edges(minX, maxX, mix(previous.minY, desired.minY, step), mix(previous.maxY, desired.maxY, step)))
        }
        return edges(minX, maxX, mix(previous.minY, desired.minY, ty), mix(previous.maxY, desired.maxY, ty))
    }

    /// The crop after straightening from `old` to this space's angle: its middle turns with the photo
    /// (the photo turns about what is in the frame); it keeps its size in pixels, or stays the largest
    /// if it was, and shrinks when it no longer fits.
    func straightened(_ crop: CGRect, from old: CropSpace) -> CGRect {
        let oldCanvas = old.canvasSize
        let canvas = canvasSize
        guard oldCanvas.width > 0, oldCanvas.height > 0, canvas.width > 0, canvas.height > 0 else { return crop }
        let ratio = old.pixelRatio(of: crop)
        let wasLargest = crop.width >= old.largestSize(ratio: ratio).width * 0.995
        let middle = CGPoint(x: (crop.midX - 0.5) * oldCanvas.width, y: (crop.midY - 0.5) * oldCanvas.height)
        let moved = Self.turned(Self.turned(middle, by: -old.angle), by: angle)
        let size = wasLargest
            ? largestSize(ratio: ratio)
            : CGSize(width: crop.width * oldCanvas.width / canvas.width, height: crop.height * oldCanvas.height / canvas.height)
        let center = CGPoint(x: 0.5 + moved.x / canvas.width, y: 0.5 + moved.y / canvas.height)
        return fitted(CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                             width: size.width, height: size.height))
    }
}
