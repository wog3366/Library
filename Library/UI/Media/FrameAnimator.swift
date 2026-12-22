import ImageIO
import UIKit

/// The frames of a GIF (or an APNG, or an animated WebP), decoded one at a time as they are asked for,
/// so a long one needs no more memory than a short one.
actor AnimatedFrames {
    struct Frame: Sendable {
        let image: UIImage
        /// How long it is shown, in seconds.
        let duration: Double
    }

    nonisolated let count: Int
    private let source: CGImageSource
    private let maxPixel: Int

    /// Nil when the file cannot be read or holds a single picture.
    init?(url: URL, maxPixel: Int) {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 1 else { return nil }
        self.source = source
        self.count = count
        self.maxPixel = max(1, maxPixel)
    }

    func frame(at index: Int) -> Frame? {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
        let longSide = [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight]
            .compactMap { (properties[$0] as? NSNumber)?.intValue }.max() ?? 0
        let image: CGImage?
        if longSide <= maxPixel {
            image = CGImageSourceCreateImageAtIndex(source, index, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        } else {
            image = CGImageSourceCreateThumbnailAtIndex(source, index, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel
            ] as CFDictionary)
        }
        guard let image else { return nil }
        return Frame(image: UIImage(cgImage: image), duration: Self.duration(from: properties))
    }

    /// As browsers do: a frame said to last less than a hundredth of a second is shown for a tenth.
    static func duration(from properties: [CFString: Any]) -> Double {
        let formats: [(CFString, CFString, CFString)] = [
            (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
            (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
            (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime),
            (kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSUnclampedDelayTime, kCGImagePropertyHEICSDelayTime)
        ]
        for (format, unclamped, clamped) in formats {
            guard let values = properties[format] as? [CFString: Any],
                  let seconds = (values[unclamped] as? NSNumber ?? values[clamped] as? NSNumber)?.doubleValue else { continue }
            return seconds.isFinite && seconds >= 0.011 ? min(seconds, 60) : 0.1
        }
        return 0.1
    }
}

/// Shows the frames of a GIF one after the other, over and over, until it is stopped.
@MainActor
final class FrameAnimator {
    private var task: Task<Void, Never>?

    var isRunning: Bool { task != nil }

    deinit {
        task?.cancel()
    }

    /// `show` gets each frame when its time has come. A GIF of an online folder is read first.
    func start(_ ref: PhotoRef, maxPixel: Int, show: @escaping @MainActor (UIImage) -> Void) {
        stop()
        task = Task {
            let file = ref.online == nil ? ref.fileURL : try? await OnlineMedia.shared.file(for: ref)
            guard let file, !Task.isCancelled else { return }
            let opening = Task.detached(priority: .userInitiated) { AnimatedFrames(url: file, maxPixel: maxPixel) }
            guard let frames = await opening.value else { return }
            let clock = ContinuousClock()
            var due = clock.now
            var index = 0
            while !Task.isCancelled {
                guard let frame = await frames.frame(at: index) else {
                    // The file is damaged from here on: over again with the frames before.
                    guard index > 0 else { return }
                    index = 0
                    continue
                }
                try? await Task.sleep(until: due, clock: clock)
                guard !Task.isCancelled else { return }
                show(frame.image)
                // Behind time (a large GIF), it goes on from now instead of hurrying after.
                due = max(due, clock.now - .milliseconds(8)) + .seconds(frame.duration)
                index = (index + 1) % frames.count
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}
