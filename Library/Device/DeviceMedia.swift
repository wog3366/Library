import AVFoundation
import Photos
import UIKit

/// Reads pictures, videos and files from the Photos app, which gets them from iCloud when they are not on
/// this iPhone. Safe from every thread.
final class DeviceMedia: @unchecked Sendable {
    static let shared = DeviceMedia()

    private let manager = PHImageManager.default()
    struct Picture {
        let image: UIImage
        /// Only a small one could be had: worth asking for again.
        let isRough: Bool
    }

    /// Looking one up takes about as long as reading a thumbnail.
    private let assets: NSCache<NSString, PHAsset> = {
        let assets = NSCache<NSString, PHAsset>()
        assets.countLimit = 2000
        return assets
    }()

    private func asset(of ref: PhotoRef) -> PHAsset? {
        guard let origin = ref.device else { return nil }
        // A `PHAsset` stays as it was when the photo is edited, so the revision is part of the key.
        let key = "\(origin.key)-\(ref.revision)" as NSString
        if let known = assets.object(forKey: key) { return known }
        let identifier = DevicePhoto.identifier(in: origin.key)
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else { return nil }
        assets.setObject(asset, forKey: key)
        return asset
    }

    // MARK: - Pictures

    /// A square picture at least `side` pixels large, cut from the middle if PhotoKit likes. Nil when it is not on
    /// this iPhone. Waits for it, so never on the main thread.
    func localThumbnail(of ref: PhotoRef, side: Int) -> UIImage? {
        guard let asset = asset(of: ref) else { return nil }
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        var picture: UIImage?
        manager.requestImage(for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill,
                             options: options) { image, info in
            if info?[PHImageResultIsDegradedKey] as? Bool != true { picture = image }
        }
        return picture.map { $0.preparingForDisplay() ?? $0 }
    }

    /// `localThumbnail`, also from iCloud. Without a connection it may only be the small picture the Photos app
    /// has here.
    func thumbnail(of ref: PhotoRef, side: Int) async -> Picture? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        return await picture(of: ref, side: side, mode: .aspectFill, options: options)
    }

    /// The whole picture, about `longSide` pixels long or as large as it is; the first moment of a GIF or video.
    func picture(of ref: PhotoRef, longSide: Int) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .exact
        // A small photo would be enlarged to be exactly as long.
        let side = min(longSide, max(ref.pixelWidth, ref.pixelHeight, 1))
        return await picture(of: ref, side: side, mode: .aspectFit, options: options)?.image
    }

    private func picture(of ref: PhotoRef, side: Int, mode: PHImageContentMode,
                         options: PHImageRequestOptions) async -> Picture? {
        guard let asset = asset(of: ref) else { return nil }
        options.isNetworkAccessAllowed = true
        let manager = self.manager
        let answer = Answer<Picture>()
        let read = await answer.wait {
            // It comes several times when a rough picture is there first.
            var rough: UIImage?
            let request = manager.requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                               contentMode: mode, options: options) { image, info in
                if info?[PHImageResultIsDegradedKey] as? Bool == true {
                    rough = image ?? rough
                } else if let image {
                    answer.give(Picture(image: image, isRough: false))
                } else {
                    answer.give(rough.map { Picture(image: $0, isRough: true) })
                }
            }
            return { manager.cancelImageRequest(request) }
        }
        guard let read else { return nil }
        return Picture(image: await read.image.byPreparingForDisplay() ?? read.image, isRough: read.isRough)
    }

    // MARK: - Videos

    /// For playing it, also while it is still coming from iCloud.
    func video(of ref: PhotoRef) async -> AVAsset? {
        guard let asset = asset(of: ref) else { return nil }
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        let manager = self.manager
        let answer = Answer<AVAsset>()
        return await answer.wait {
            let request = manager.requestAVAsset(forVideo: asset, options: options) { video, _, _ in answer.give(video) }
            return { manager.cancelImageRequest(request) }
        }
    }

    // MARK: - Files

    /// The file of a photo, as it was edited in the Photos app.
    struct File: @unchecked Sendable {
        fileprivate let resource: PHAssetResource
        var pathExtension: String { resource.contentType.preferredFilenameExtension ?? "jpg" }
    }

    func file(of ref: PhotoRef) -> File? {
        guard let asset = asset(of: ref) else { return nil }
        let wanted: [PHAssetResourceType] = asset.mediaType == .video ? [.fullSizeVideo, .video] : [.fullSizePhoto, .photo]
        let resources = PHAssetResource.assetResources(for: asset)
        return wanted.lazy.compactMap { type in resources.first { $0.type == type } }.first.map { File(resource: $0) }
    }

    /// Copies it to `destination`, where nothing may be yet.
    func write(_ file: File, to destination: URL) async throws {
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        do {
            try await PHAssetResourceManager.default().writeData(for: file.resource, toFile: destination, options: options)
        } catch {
            // It may have been written in part.
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }
}

/// Waits for a callback that may come late, or never once the request was cancelled.
private final class Answer<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value?, Never>?
    private var cancelRequest: (() -> Void)?
    private var isOver = false

    /// `start` makes the request, which ends in `give`, and returns how to cancel it.
    func wait(_ start: () -> () -> Void) async -> Value? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Value?, Never>) in
                let isLate = lock.withLock {
                    if !isOver { self.continuation = continuation }
                    return isOver
                }
                guard !isLate else { return continuation.resume(returning: nil) }
                let cancel = start()
                let isCancelled = lock.withLock {
                    if !isOver { cancelRequest = cancel }
                    return isOver
                }
                // Answered already, or cancelled while it was being made.
                if isCancelled { cancel() }
            }
        } onCancel: {
            let cancel = lock.withLock { cancelRequest }
            give(nil)
            cancel?()
        }
    }

    /// Only the first answer counts.
    func give(_ value: Value?) {
        let waiting = lock.withLock {
            isOver = true
            cancelRequest = nil
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(returning: value)
    }
}
