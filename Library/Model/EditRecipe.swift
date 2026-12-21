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

/// A non-destructive edit: geometry first (rotation, then mirroring), then crop, then colour.
/// The crop rectangle is normalised (0...1, origin top-left) in the rotated and mirrored image.
struct EditRecipe: Codable, Equatable, Sendable {
    var quarterTurns = 0
    var flipped = false
    var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    var aspect: CropAspect = .free
    var brightness = 0.0
    var contrast = 1.0
    var saturation = 1.0

    static let fullCrop = CGRect(x: 0, y: 0, width: 1, height: 1)

    var hasCrop: Bool {
        abs(crop.minX) > 0.0005 || abs(crop.minY) > 0.0005
            || abs(crop.width - 1) > 0.0005 || abs(crop.height - 1) > 0.0005
    }

    var hasColorChange: Bool {
        abs(brightness) > 0.0005 || abs(contrast - 1) > 0.0005 || abs(saturation - 1) > 0.0005
    }

    var isIdentity: Bool {
        ((quarterTurns % 4) + 4) % 4 == 0 && !flipped && !hasCrop && !hasColorChange
    }

    /// Rotates the displayed image 90° counter-clockwise, keeping the crop on the same content.
    mutating func rotateCounterclockwise() {
        crop = CGRect(x: crop.minY, y: 1 - crop.maxX, width: crop.height, height: crop.width)
        quarterTurns = flipped ? (quarterTurns + 1) % 4 : (quarterTurns + 3) % 4
        aspect = aspect.rotated
    }

    /// Mirrors the displayed image left to right, keeping the crop on the same content.
    mutating func flipHorizontally() {
        crop = CGRect(x: 1 - crop.maxX, y: crop.minY, width: crop.width, height: crop.height)
        flipped.toggle()
    }

    /// Pixel size of the image after rotation (before cropping).
    func orientedSize(of size: CGSize) -> CGSize {
        quarterTurns % 2 == 0 ? size : CGSize(width: size.height, height: size.width)
    }
}

/// Pure crop-rectangle maths used by the crop overlay (normalised coordinates).
enum CropMath {
    static let minimumSide: CGFloat = 0.08

    enum Corner: CaseIterable, Identifiable {
        case topLeft, topRight, bottomLeft, bottomRight
        var id: Self { self }
        var isLeft: Bool { self == .topLeft || self == .bottomLeft }
        var isTop: Bool { self == .topLeft || self == .topRight }

        func point(in rect: CGRect) -> CGPoint {
            CGPoint(x: isLeft ? rect.minX : rect.maxX, y: isTop ? rect.minY : rect.maxY)
        }

        var opposite: Corner {
            switch self {
            case .topLeft: return .bottomRight
            case .topRight: return .bottomLeft
            case .bottomLeft: return .topRight
            case .bottomRight: return .topLeft
            }
        }
    }

    /// Normalised width / height for a pixel aspect ratio.
    static func normalizedRatio(_ pixelRatio: CGFloat, imageSize: CGSize) -> CGFloat {
        guard imageSize.width > 0 else { return pixelRatio }
        return pixelRatio * imageSize.height / imageSize.width
    }

    /// Moves `corner` of `start` by (dx, dy), keeping the opposite corner fixed.
    static func resize(_ start: CGRect, corner: Corner, dx: CGFloat, dy: CGFloat,
                       ratio: CGFloat?, imageSize: CGSize) -> CGRect {
        let anchor = corner.opposite.point(in: start)
        var moving = corner.point(in: start)
        moving.x += dx
        moving.y += dy
        moving.x = corner.isLeft ? min(max(moving.x, 0), anchor.x - minimumSide)
                                 : max(min(moving.x, 1), anchor.x + minimumSide)
        moving.y = corner.isTop ? min(max(moving.y, 0), anchor.y - minimumSide)
                                : max(min(moving.y, 1), anchor.y + minimumSide)
        var width = abs(moving.x - anchor.x)
        var height = abs(moving.y - anchor.y)
        let maxWidth = corner.isLeft ? anchor.x : 1 - anchor.x
        let maxHeight = corner.isTop ? anchor.y : 1 - anchor.y
        if let ratio {
            let r = normalizedRatio(ratio, imageSize: imageSize)
            if width / max(height, 0.0001) > r { width = height * r } else { height = width / r }
            if width > maxWidth { width = maxWidth; height = width / r }
            if height > maxHeight { height = maxHeight; width = height * r }
            if width < minimumSide { width = min(minimumSide, maxWidth); height = width / r }
            if height < minimumSide { height = min(minimumSide, maxHeight); width = height * r }
        } else {
            width = min(max(width, minimumSide), maxWidth)
            height = min(max(height, minimumSide), maxHeight)
        }
        let x = corner.isLeft ? anchor.x - width : anchor.x
        let y = corner.isTop ? anchor.y - height : anchor.y
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// Moves the whole rectangle, keeping it inside the image.
    static func move(_ start: CGRect, dx: CGFloat, dy: CGFloat) -> CGRect {
        var rect = start
        rect.origin.x = min(max(start.minX + dx, 0), 1 - start.width)
        rect.origin.y = min(max(start.minY + dy, 0), 1 - start.height)
        return rect
    }

    /// The largest rectangle with `ratio` centred on `current`'s centre, inside the image.
    static func fit(ratio: CGFloat?, imageSize: CGSize, around current: CGRect) -> CGRect {
        guard let ratio else { return current }
        let r = normalizedRatio(ratio, imageSize: imageSize)
        var width: CGFloat = 1
        var height: CGFloat = 1
        if r > 1 { height = 1 / r } else { width = r }
        let x = min(max(current.midX - width / 2, 0), 1 - width)
        let y = min(max(current.midY - height / 2, 0), 1 - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
