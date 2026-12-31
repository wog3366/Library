import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Frame boundaries for animations (including the end), seconds for movies.
struct MotionTimeline: Sendable {
    let duration: Double
    var boundaries: [Double] = []

    var isMovie: Bool { boundaries.isEmpty }

    func range(_ recipe: EditRecipe) -> Range<Double> {
        let end = recipe.trimEnd > 0 ? min(recipe.trimEnd, duration) : duration
        let start = min(max(0, recipe.trimStart), end)
        if isMovie { return start < end ? start..<end : 0..<duration }
        let frames = frameRange(start: start, end: end)
        return boundaries[frames.lowerBound]..<boundaries[frames.upperBound]
    }

    /// Keep at least two frames so saving an animation never makes it a still.
    func frameRange(start: Double, end: Double) -> Range<Int> {
        let first = min(index(at: start), boundaries.count - 3)
        let last = min(max(index(at: end), first + 2), boundaries.count - 1)
        return first..<last
    }

    func index(at seconds: Double) -> Int {
        var low = 0
        var high = boundaries.count
        while low + 1 < high {
            let mid = (low + high) / 2
            if boundaries[mid] <= seconds { low = mid } else { high = mid }
        }
        return low
    }

    func outputSize(_ original: CGSize, recipe: EditRecipe) -> CGSize {
        let canvas = recipe.cropSpace(for: original).canvasSize
        func pixels(_ length: CGFloat) -> CGFloat {
            let unit: CGFloat = isMovie ? 2 : 1
            return max(isMovie ? 16 : 1, (length * recipe.outputScale / unit).rounded() * unit)
        }
        return CGSize(width: pixels(canvas.width * recipe.crop.width), height: pixels(canvas.height * recipe.crop.height))
    }
}

enum MotionRenderer {
    static func source(at url: URL) async throws -> (EditSource, MotionTimeline) {
        guard let info = await MediaFile.inspect(url) else { throw EditRenderer.RenderError.unreadable }
        let size = CGSize(width: info.pixelWidth, height: info.pixelHeight)
        if info.kind == .video, info.duration > 0 {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: EditRenderer.previewMaxPixel, height: EditRenderer.previewMaxPixel)
            let frame = try await generator.image(at: .zero).image
            return (EditSource(preview: frame, fullSize: size), MotionTimeline(duration: info.duration))
        }
        guard info.kind == .animation, let source = EditRenderer.loadSource(from: url),
              let frames = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw EditRenderer.RenderError.unreadable }
        var times = [0.0]
        var due = 0.0
        for index in 0..<CGImageSourceGetCount(frames) {
            let values = CGImageSourceCopyPropertiesAtIndex(frames, index, nil) as? [CFString: Any] ?? [:]
            due += AnimatedFrames.duration(from: values)
            times.append(due)
        }
        guard times.count >= 3 else { throw EditRenderer.RenderError.unreadable }
        return (source, MotionTimeline(duration: due, boundaries: times))
    }

    /// Validate the completed copy before changing the library or retiring the previous edit.
    static func render(_ photo: PhotoRef, recipe: EditRecipe, timeline: MotionTimeline,
                       originalSize: CGSize) async throws -> (String, ImageFileInfo) {
        let ext = timeline.isMovie ? "mov" : "gif"
        let name = "\(photo.id.uuidString)-r\(photo.revision + 1)-\(UUID().uuidString.prefix(8)).\(ext)"
        let destination = PhotoFiles.editedURL(name)
        do {
            let size = timeline.outputSize(originalSize, recipe: recipe)
            let range = timeline.range(recipe)
            if timeline.isMovie {
                try await movie(photo.originalURL, to: destination, recipe: recipe, size: size, range: range)
            } else {
                let frames = timeline.frameRange(start: range.lowerBound, end: range.upperBound)
                try animation(photo.originalURL, to: destination, recipe: recipe, size: size, frames: frames)
            }
            PhotoFiles.protect(destination)
            guard let info = await MediaFile.inspect(destination), info.kind == photo.kind,
                  !info.isTooLarge, info.kind != .video || info.duration > 0 else { throw EditRenderer.RenderError.emptyResult }
            return (name, info)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    private static func movie(_ url: URL, to output: URL, recipe: EditRecipe, size: CGSize,
                              range: Range<Double>) async throws {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await asset.loadTracks(withMediaType: .video).first,
              let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw EditRenderer.RenderError.unreadable
        }
        let duration = try await asset.load(.duration)
        let (natural, orientation) = try await track.load(.naturalSize, .preferredTransform)
        var layer = AVVideoCompositionLayerInstruction.Configuration(assetTrack: track)
        layer.setTransform(transform(from: natural, orientation: orientation, recipe: recipe, to: size), at: .zero)
        let instruction = AVVideoCompositionInstruction.Configuration(
            layerInstructions: [AVVideoCompositionLayerInstruction(configuration: layer)],
            timeRange: CMTimeRange(start: .zero, duration: duration))
        var video = try await AVVideoComposition.Configuration(for: asset)
        video.instructions = [AVVideoCompositionInstruction(configuration: instruction)]
        video.renderSize = size
        video.sourceTrackIDForFrameTiming = track.trackID
        export.videoComposition = AVVideoComposition(configuration: video)
        let start = CMTime(seconds: range.lowerBound, preferredTimescale: 60000)
        let end = recipe.trimEnd == 0 ? duration : CMTimeMinimum(duration, CMTime(seconds: range.upperBound, preferredTimescale: 60000))
        export.timeRange = CMTimeRange(start: start, end: end)
        try await export.export(to: output, as: .mov)
    }

    /// Work about the upright image centre in top-left coordinates, as in the crop preview.
    static func transform(from natural: CGSize, orientation: CGAffineTransform, recipe: EditRecipe,
                          to size: CGSize) -> CGAffineTransform {
        let shown = CGRect(origin: .zero, size: natural).applying(orientation).standardized
        let canvas = recipe.cropSpace(for: shown.size).canvasSize
        let crop = recipe.crop
        var region = crop.applying(CGAffineTransform(scaleX: canvas.width, y: canvas.height))
        // Align the crop to whole pixels. Scaling a fractional crop to even dimensions
        // would interpolate the entire frame, including pixels well away from the edges.
        if recipe.angle == 0, recipe.outputScale == 1,
           size.width <= canvas.width, size.height <= canvas.height {
            let x = min(canvas.width - size.width, max(0, (region.midX - size.width / 2).rounded()))
            let y = min(canvas.height - size.height, max(0, (region.midY - size.height / 2).rounded()))
            region = CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
        return orientation
            .concatenating(CGAffineTransform(translationX: -shown.midX, y: -shown.midY))
            .concatenating(CGAffineTransform(rotationAngle: CGFloat(recipe.quarterTurns) * .pi / 2))
            .concatenating(CGAffineTransform(scaleX: recipe.flipped ? -1 : 1, y: 1))
            .concatenating(CGAffineTransform(rotationAngle: recipe.angle * .pi / 180))
            .concatenating(CGAffineTransform(translationX: canvas.width / 2 - region.minX,
                                             y: canvas.height / 2 - region.minY))
            .concatenating(CGAffineTransform(scaleX: size.width / region.width, y: size.height / region.height))
    }

    private static func animation(_ url: URL, to output: URL, recipe: EditRecipe, size: CGSize,
                                  frames: Range<Int>) throws {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.gif.identifier as CFString,
                                                                frames.count, nil) else { throw EditRenderer.RenderError.unreadable }
        let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let loop = gif?[kCGImagePropertyGIFLoopCount] as? Int ?? 0
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: loop]] as CFDictionary)
        let context = CIContext(options: [.cacheIntermediates: false])
        for index in frames {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let frame = CGImageSourceCreateImageAtIndex(source, index, options) else { throw EditRenderer.RenderError.unreadable }
                let values = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
                let orientation = (values[kCGImagePropertyOrientation] as? NSNumber)?.int32Value ?? 1
                let image = EditRenderer.apply(recipe, to: CIImage(cgImage: frame).oriented(forExifOrientation: orientation))
                let scaled = image.transformed(by: CGAffineTransform(scaleX: size.width / image.extent.width,
                                                                      y: size.height / image.extent.height))
                guard let result = context.createCGImage(scaled, from: CGRect(origin: .zero, size: size)) else {
                    throw EditRenderer.RenderError.emptyResult
                }
                let delay = AnimatedFrames.duration(from: values)
                CGImageDestinationAddImage(destination, result, [kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay
                ]] as CFDictionary)
            }
        }
        guard CGImageDestinationFinalize(destination) else { throw EditRenderer.RenderError.emptyResult }
    }
}
