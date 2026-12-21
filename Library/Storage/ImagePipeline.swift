import ImageIO
import os
import UIKit
import UniformTypeIdentifiers

/// Decodes downsampled images off the main thread and caches them.
/// Grid thumbnails up to 640 px are also written to Caches so scrolling stays smooth after launch.
final class ImagePipeline: @unchecked Sendable {
    static let shared = ImagePipeline()

    static let thumbnailBuckets = [128, 256, 400, 640, 960, 1440]
    static let diskBucketLimit = 640

    private let thumbnails = NSCache<NSString, UIImage>()
    private let large = NSCache<NSString, UIImage>()
    private let thumbnailQueue = OperationQueue()
    private let largeQueue = OperationQueue()
    /// Largest full-screen size decoded per photo revision, to find the best cached image quickly.
    private let largestDecoded = OSAllocatedUnfairLock(initialState: [String: Int]())

    private init() {
        thumbnails.totalCostLimit = 80 * 1024 * 1024
        large.totalCostLimit = 160 * 1024 * 1024
        large.countLimit = 8
        thumbnailQueue.maxConcurrentOperationCount = 4
        thumbnailQueue.qualityOfService = .userInitiated
        largeQueue.maxConcurrentOperationCount = 2
        largeQueue.qualityOfService = .userInitiated
    }

    static func bucket(forPixelSide side: Int) -> Int {
        thumbnailBuckets.first { $0 >= side } ?? thumbnailBuckets[thumbnailBuckets.count - 1]
    }

    private static func thumbnailKey(_ ref: PhotoRef, _ bucket: Int) -> String {
        "\(ref.cacheKey)-t\(bucket)"
    }

    private static func largeKey(_ ref: PhotoRef, _ maxPixel: Int) -> String {
        "\(ref.cacheKey)-l\(maxPixel)"
    }

    // MARK: - Memory lookups (synchronous)

    func cachedThumbnail(for ref: PhotoRef, pixelSide: Int) -> UIImage? {
        thumbnails.object(forKey: Self.thumbnailKey(ref, Self.bucket(forPixelSide: pixelSide)) as NSString)
    }

    /// The sharpest image of this photo already in memory, for an instant first frame.
    func bestCachedImage(for ref: PhotoRef) -> UIImage? {
        if let maxPixel = largestDecoded.withLock({ $0[ref.cacheKey] }),
           let image = large.object(forKey: Self.largeKey(ref, maxPixel) as NSString) {
            return image
        }
        for bucket in Self.thumbnailBuckets.reversed() {
            if let image = thumbnails.object(forKey: Self.thumbnailKey(ref, bucket) as NSString) { return image }
        }
        return nil
    }

    // MARK: - Asynchronous loading

    /// A square-cell thumbnail whose short side is at least `pixelSide` (rounded up to a bucket).
    func thumbnail(for ref: PhotoRef, pixelSide: Int) async -> UIImage? {
        let bucket = Self.bucket(forPixelSide: pixelSide)
        let key = Self.thumbnailKey(ref, bucket)
        if let image = thumbnails.object(forKey: key as NSString) { return image }
        return await run(on: thumbnailQueue) { [self] in
            if let image = thumbnails.object(forKey: key as NSString) { return image }
            guard let image = loadThumbnail(ref, bucket: bucket) else { return nil }
            thumbnails.setObject(image, forKey: key as NSString, cost: image.memoryCost)
            return image
        }
    }

    /// A full-screen image whose long side is at most `maxPixel`.
    func displayImage(for ref: PhotoRef, maxPixel: Int) async -> UIImage? {
        let key = Self.largeKey(ref, maxPixel)
        if let image = large.object(forKey: key as NSString) { return image }
        return await run(on: largeQueue) { [self] in
            if let image = large.object(forKey: key as NSString) { return image }
            guard let cgImage = Self.downsample(ref.fileURL, maxPixel: maxPixel) else { return nil }
            let image = UIImage(cgImage: cgImage)
            large.setObject(image, forKey: key as NSString, cost: image.memoryCost)
            largestDecoded.withLock { table in
                if (table[ref.cacheKey] ?? 0) < maxPixel { table[ref.cacheKey] = maxPixel }
            }
            return image
        }
    }

    func prefetchDisplayImage(for ref: PhotoRef, maxPixel: Int) {
        Task.detached(priority: .utility) { [self] in
            _ = await displayImage(for: ref, maxPixel: maxPixel)
        }
    }

    /// Runs `work` on `queue`; if the calling task is cancelled before it starts, it is skipped.
    private func run(on queue: OperationQueue, _ work: @escaping @Sendable () -> UIImage?) async -> UIImage? {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<UIImage?, Never>) in
                queue.addOperation {
                    if cancelled.withLock({ $0 }) {
                        continuation.resume(returning: nil)
                    } else {
                        continuation.resume(returning: work())
                    }
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    // MARK: - Decoding

    private func loadThumbnail(_ ref: PhotoRef, bucket: Int) -> UIImage? {
        let diskURL = bucket <= Self.diskBucketLimit ? thumbnailURL(for: ref.id, revision: ref.revision, bucket: bucket) : nil
        if let diskURL, let data = try? Data(contentsOf: diskURL), let image = UIImage(data: data)?.preparingForDisplay() {
            return image
        }
        let shortSide = max(1, min(ref.pixelWidth, ref.pixelHeight))
        let longSide = max(1, ref.pixelWidth, ref.pixelHeight)
        let maxPixel = min(Int((Double(bucket) * Double(longSide) / Double(shortSide)).rounded(.up)), bucket * 3)
        guard let cgImage = Self.downsample(ref.fileURL, maxPixel: maxPixel) else { return nil }
        if let diskURL { write(cgImage, to: diskURL) }
        return UIImage(cgImage: cgImage)
    }

    static func downsample(_ url: URL, maxPixel: Int) -> CGImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixel)
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private func write(_ image: CGImage, to url: URL) {
        let hasAlpha: Bool
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: hasAlpha = false
        default: hasAlpha = true
        }
        let type = (hasAlpha ? UTType.png : UTType.jpeg).identifier as CFString
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? (data as Data).write(to: url, options: [.atomic, .completeFileProtection])
    }

    private func thumbnailURL(for id: UUID, revision: Int, bucket: Int) -> URL {
        LibraryPaths.thumbnails
            .appendingPathComponent(String(bucket), isDirectory: true)
            .appendingPathComponent("\(id.uuidString)-r\(revision).thumb", isDirectory: false)
    }

    func removeDiskThumbnails(for id: UUID, upToRevision revision: Int) {
        for bucket in Self.thumbnailBuckets where bucket <= Self.diskBucketLimit {
            for oldRevision in 0...max(revision, 0) {
                try? FileManager.default.removeItem(at: thumbnailURL(for: id, revision: oldRevision, bucket: bucket))
            }
        }
    }
}

extension UIImage {
    var memoryCost: Int {
        if let cgImage { return cgImage.bytesPerRow * cgImage.height }
        return Int(size.width * size.height * scale * scale * 4)
    }
}
