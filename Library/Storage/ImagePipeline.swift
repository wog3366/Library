import AVFoundation
import ImageIO
import os
import UIKit
import UniformTypeIdentifiers

/// Decodes downsampled images off the main thread and caches them. A video is shown by its first frame.
/// Grid thumbnails up to 640 px are also written to Caches so scrolling stays smooth after launch.
/// The photos of online folders are first read as pictures of the size needed (`OnlineMedia`).
final class ImagePipeline: @unchecked Sendable {
    static let shared = ImagePipeline()

    static let thumbnailBuckets = [128, 256, 400, 640, 960, 1440]
    static let diskBucketLimit = 640

    private let thumbnails = NSCache<NSString, UIImage>()
    private let large = NSCache<NSString, UIImage>()
    private let thumbnailQueue = OperationQueue()
    private let largeQueue = OperationQueue()
    /// Photos of so many pixels that decoding two at once could run out of memory (some formats are
    /// expanded whole even for a small image) are decoded one at a time.
    private let hugeQueue = OperationQueue()
    private static let hugePixelCount = 40_000_000.0
    /// Largest full-screen size decoded per photo revision, to find the best cached image quickly.
    private let largestDecoded = OSAllocatedUnfairLock(initialState: [String: Int]())
    /// Prefetches still waiting or decoding, by image key, so the pager can drop the ones it passed.
    private let prefetches = OSAllocatedUnfairLock(initialState: [String: (token: UUID, task: Task<Void, Never>)]())
    /// Every decoded image by its cache key, held weakly: while a grid cell or the viewer still shows
    /// one, it is found here after the caches above have let it go. NSCache empties itself when
    /// Library goes to the background, and the long-press preview and the opening zoom then had no
    /// image (an empty dark square) although the cells still showed theirs.
    private let shown = NSMapTable<NSString, UIImage>(keyOptions: .copyIn, valueOptions: .weakMemory)
    private let shownLock = NSLock()

    private init() {
        thumbnails.totalCostLimit = 80 * 1024 * 1024
        large.totalCostLimit = 160 * 1024 * 1024
        large.countLimit = 8
        thumbnailQueue.maxConcurrentOperationCount = 4
        thumbnailQueue.qualityOfService = .userInitiated
        largeQueue.maxConcurrentOperationCount = 2
        largeQueue.qualityOfService = .userInitiated
        hugeQueue.maxConcurrentOperationCount = 1
        hugeQueue.qualityOfService = .userInitiated
    }

    static func bucket(forPixelSide side: Int) -> Int {
        thumbnailBuckets.first { $0 >= side } ?? thumbnailBuckets[thumbnailBuckets.count - 1]
    }

    /// `queue`, or the one for huge photos.
    private func decodeQueue(for ref: PhotoRef, _ queue: OperationQueue) -> OperationQueue {
        Double(ref.pixelWidth) * Double(ref.pixelHeight) > Self.hugePixelCount ? hugeQueue : queue
    }

    private static func thumbnailKey(_ ref: PhotoRef, _ bucket: Int) -> String {
        "\(ref.cacheKey)-t\(bucket)"
    }

    private static func largeKey(_ ref: PhotoRef, _ maxPixel: Int) -> String {
        "\(ref.cacheKey)-l\(maxPixel)"
    }

    // MARK: - Memory lookups (synchronous)

    func cachedThumbnail(for ref: PhotoRef, pixelSide: Int) -> UIImage? {
        thumbnail(forKey: Self.thumbnailKey(ref, Self.bucket(forPixelSide: pixelSide)))
    }

    /// The sharpest image of this photo already in memory, for an instant first frame.
    func bestCachedImage(for ref: PhotoRef) -> UIImage? {
        if let maxPixel = largestDecoded.withLock({ $0[ref.cacheKey] }) {
            let key = Self.largeKey(ref, maxPixel)
            if let image = large.object(forKey: key as NSString) ?? shownImage(forKey: key) { return image }
        }
        for bucket in Self.thumbnailBuckets.reversed() {
            if let image = thumbnail(forKey: Self.thumbnailKey(ref, bucket)) { return image }
        }
        return nil
    }

    /// A thumbnail from the cache, or one still on screen (which then goes back into the cache).
    private func thumbnail(forKey key: String) -> UIImage? {
        if let image = thumbnails.object(forKey: key as NSString) { return image }
        guard let image = shownImage(forKey: key) else { return nil }
        thumbnails.setObject(image, forKey: key as NSString, cost: image.memoryCost)
        return image
    }

    private func shownImage(forKey key: String) -> UIImage? {
        shownLock.withLock { shown.object(forKey: key as NSString) }
    }

    private func remember(_ image: UIImage, forKey key: String) {
        shownLock.withLock { shown.setObject(image, forKey: key as NSString) }
    }

    /// A thumbnail for a preview that has to appear now (a long press): from memory, or else read
    /// from the thumbnail file in Caches. Nil when neither has it.
    func thumbnailNow(for ref: PhotoRef, pixelSide: Int) -> UIImage? {
        if let image = cachedThumbnail(for: ref, pixelSide: pixelSide) ?? bestCachedImage(for: ref) { return image }
        for bucket in Self.thumbnailBuckets.reversed() where bucket <= Self.diskBucketLimit {
            let url = thumbnailURL(for: ref.id, revision: ref.revision, bucket: bucket)
            if let data = try? Data(contentsOf: url), let image = UIImage(data: data) { return image }
        }
        return nil
    }

    // MARK: - Asynchronous loading

    /// A square-cell thumbnail whose short side is at least `pixelSide` (rounded up to a bucket).
    func thumbnail(for ref: PhotoRef, pixelSide: Int) async -> UIImage? {
        let bucket = Self.bucket(forPixelSide: pixelSide)
        let key = Self.thumbnailKey(ref, bucket)
        if let image = thumbnail(forKey: key) { return image }
        if ref.isOnDevice { return await deviceThumbnail(for: ref, side: bucket, key: key) }
        var read: URL?
        if ref.online != nil, !hasDiskThumbnail(for: ref, bucket: bucket) {
            read = await OnlineMedia.shared.picture(for: ref, size: Self.longSide(of: ref, forShortSide: bucket))
            guard read != nil, !Task.isCancelled else { return nil }
        }
        let source = read ?? ref.fileURL
        return await run(on: read == nil ? decodeQueue(for: ref, thumbnailQueue) : thumbnailQueue) { [self] in
            if let image = thumbnail(forKey: key) { return image }
            guard let image = loadThumbnail(ref, from: source, bucket: bucket) else { return nil }
            keepThumbnail(image, forKey: key)
            return image
        }
    }

    /// Of a photo in the Photos app, which keeps small pictures itself: these are only kept in memory.
    private func deviceThumbnail(for ref: PhotoRef, side: Int, key: String) async -> UIImage? {
        let local = await run(on: thumbnailQueue) { [self] in
            if let image = thumbnail(forKey: key) { return image }
            guard let image = DeviceMedia.shared.localThumbnail(of: ref, side: side) else { return nil }
            keepThumbnail(image, forKey: key)
            return image
        }
        if let local { return local }
        guard !Task.isCancelled, let read = await DeviceMedia.shared.thumbnail(of: ref, side: side) else { return nil }
        if !read.isRough { keepThumbnail(read.image, forKey: key) }
        return read.image
    }

    private func keepThumbnail(_ image: UIImage, forKey key: String) {
        thumbnails.setObject(image, forKey: key as NSString, cost: image.memoryCost)
        remember(image, forKey: key)
    }

    /// A full-screen image whose long side is at most `maxPixel`. A prefetch waits behind the
    /// images asked for on screen.
    func displayImage(for ref: PhotoRef, maxPixel: Int, prefetch: Bool = false) async -> UIImage? {
        let key = Self.largeKey(ref, maxPixel)
        if let image = large.object(forKey: key as NSString) ?? shownImage(forKey: key) { return image }
        if ref.isOnDevice {
            guard let image = await DeviceMedia.shared.picture(of: ref, longSide: maxPixel) else { return nil }
            keepLarge(image, of: ref, maxPixel: maxPixel)
            return image
        }
        var read: URL?
        if ref.online != nil {
            read = await OnlineMedia.shared.picture(for: ref, size: maxPixel)
            guard read != nil, !Task.isCancelled else { return nil }
        }
        let source = read ?? ref.fileURL
        return await run(on: read == nil ? decodeQueue(for: ref, largeQueue) : largeQueue,
                         priority: prefetch ? .low : .normal) { [self] in
            if let image = large.object(forKey: key as NSString) ?? shownImage(forKey: key) { return image }
            guard let cgImage = Self.still(source, maxPixel: maxPixel) else { return nil }
            let image = UIImage(cgImage: cgImage)
            keepLarge(image, of: ref, maxPixel: maxPixel)
            return image
        }
    }

    private func keepLarge(_ image: UIImage, of ref: PhotoRef, maxPixel: Int) {
        let key = Self.largeKey(ref, maxPixel)
        large.setObject(image, forKey: key as NSString, cost: image.memoryCost)
        remember(image, forKey: key)
        largestDecoded.withLock { table in
            if (table[ref.cacheKey] ?? 0) < maxPixel { table[ref.cacheKey] = maxPixel }
        }
    }

    func prefetchDisplayImage(for ref: PhotoRef, maxPixel: Int) {
        let key = Self.largeKey(ref, maxPixel)
        guard large.object(forKey: key as NSString) == nil else { return }
        let token = UUID()
        let task = Task.detached(priority: .utility) { [self] in
            _ = await displayImage(for: ref, maxPixel: maxPixel, prefetch: true)
            prefetches.withLock { table in
                if table[key]?.token == token { table[key] = nil }
            }
        }
        let replaced = prefetches.withLock { table in
            defer { table[key] = (token, task) }
            return table[key]?.task
        }
        replaced?.cancel()
    }

    /// Drops a prefetch that has not been decoded yet (the pager moved past the photo).
    func cancelPrefetch(for ref: PhotoRef, maxPixel: Int) {
        let key = Self.largeKey(ref, maxPixel)
        prefetches.withLock { $0.removeValue(forKey: key) }?.task.cancel()
    }

    /// Runs `work` on `queue`; if the calling task is cancelled before it starts, it is skipped.
    private func run(on queue: OperationQueue, priority: Operation.QueuePriority = .normal,
                     _ work: @escaping @Sendable () -> UIImage?) async -> UIImage? {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<UIImage?, Never>) in
                let operation = BlockOperation {
                    if cancelled.withLock({ $0 }) {
                        continuation.resume(returning: nil)
                    } else {
                        continuation.resume(returning: work())
                    }
                }
                operation.queuePriority = priority
                queue.addOperation(operation)
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    // MARK: - Decoding

    private func hasDiskThumbnail(for ref: PhotoRef, bucket: Int) -> Bool {
        Self.thumbnailBuckets.contains { candidate in
            candidate >= bucket && candidate <= Self.diskBucketLimit && FileManager.default.fileExists(
                atPath: thumbnailURL(for: ref.id, revision: ref.revision, bucket: candidate).path)
        }
    }

    /// How long a thumbnail has to be for its short side to fill a cell of `side` pixels. Long panoramas
    /// get at most 3 times that. Worked out in Double, so no recorded size can overflow the conversion
    /// back to Int.
    private static func longSide(of ref: PhotoRef, forShortSide side: Int) -> Int {
        let shortSide = Double(max(1, min(ref.pixelWidth, ref.pixelHeight)))
        let longSide = Double(max(1, ref.pixelWidth, ref.pixelHeight))
        return Int(min((Double(side) * longSide / shortSide).rounded(.up), Double(side * 3)))
    }

    /// `source` is the photo's file, or the picture read of an online photo.
    private func loadThumbnail(_ ref: PhotoRef, from source: URL, bucket: Int) -> UIImage? {
        let diskURL = bucket <= Self.diskBucketLimit ? thumbnailURL(for: ref.id, revision: ref.revision, bucket: bucket) : nil
        if let diskURL, let data = try? Data(contentsOf: diskURL), let image = UIImage(data: data)?.preparingForDisplay() {
            return image
        }
        let maxPixel = Self.longSide(of: ref, forShortSide: bucket)
        // From a larger thumbnail in Caches when there is one: much less work than the photo itself
        // (pinching to more columns asks for a screenful of smaller ones at once).
        let larger = Self.thumbnailBuckets.lazy
            .filter { $0 > bucket && $0 <= Self.diskBucketLimit }
            .map { self.thumbnailURL(for: ref.id, revision: ref.revision, bucket: $0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
        guard let cgImage = larger.flatMap({ Self.downsample($0, maxPixel: maxPixel) })
            ?? Self.still(source, maxPixel: maxPixel) else { return nil }
        if let diskURL { write(cgImage, to: diskURL) }
        return UIImage(cgImage: cgImage)
    }

    /// The picture in a photo's file, or the first frame of a video, at most `maxPixel` long.
    static func still(_ url: URL, maxPixel: Int) -> CGImage? {
        MediaFile.movieExtensions.contains(url.pathExtension.lowercased())
            ? firstFrame(of: url, maxPixel: maxPixel) : downsample(url, maxPixel: maxPixel)
    }

    /// Waits for AVFoundation, so only on this class's own queues.
    private static func firstFrame(of url: URL, maxPixel: Int) -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: max(1, maxPixel), height: max(1, maxPixel))
        let done = DispatchSemaphore(value: 0)
        let frame = OSAllocatedUnfairLock<CGImage?>(uncheckedState: nil)
        generator.generateCGImageAsynchronously(for: .zero) { image, _, _ in
            frame.withLockUnchecked { $0 = image }
            done.signal()
        }
        done.wait()
        return frame.withLockUnchecked { $0 }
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
