import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Imports photos and videos picked from the Photos app into a folder, then optionally deletes the originals.
@MainActor
enum PhotoImport {
    private static let concurrentLoads = 4

    static func run(_ results: [PHPickerResult], into folderID: UUID, library: LibraryStore, deleteOriginals: Bool) async {
        guard !results.isEmpty else { return }
        let start = Date()
        let providers = results.map(\.itemProvider)
        var stored = [PhotoFiles.Stored?](repeating: nil, count: results.count)
        library.beginProgress(results.count)
        library.coming += results.count
        // A long video, or one that is in iCloud, takes minutes; once the iPhone locks, nothing can be stored.
        let awake = KeepAwake()
        defer { awake.end() }

        await withTaskGroup(of: (Int, PhotoFiles.Stored?).self) { group in
            var nextIndex = 0
            while nextIndex < min(concurrentLoads, providers.count) {
                let index = nextIndex
                let provider = providers[index]
                group.addTask { (index, try? await load(provider)) }
                nextIndex += 1
            }
            while let result = await group.next() {
                stored[result.0] = result.1
                library.advanceProgress()
                if nextIndex < providers.count {
                    let index = nextIndex
                    let provider = providers[index]
                    group.addTask { (index, try? await load(provider)) }
                    nextIndex += 1
                }
            }
        }

        let imported = stored.compactMap { $0 }
        let saved = library.addPhotos(imported, to: folderID, addedAt: start)
        library.coming -= results.count
        library.endProgress(results.count)
        // Never delete originals that Library did not keep.
        guard saved else { return }

        let failures = results.count - imported.count
        if failures > 0 {
            library.alert = AppAlert(title: String(localized: "読み込めなかった写真があります"),
                                     message: String(localized: "\(failures)枚を読み込めませんでした。iCloud 上の写真は、「写真」でダウンロードしてからお試しください。"))
        }
        if deleteOriginals {
            let identifiers = zip(results, stored).compactMap { result, item in item == nil ? nil : result.assetIdentifier }
            if !identifiers.isEmpty {
                await PhotoLibraryCleaner.deleteAssets(identifiers, library: library)
            }
        }
    }

    /// Copies the picked file (in its current format, e.g. HEIC) into the library.
    nonisolated static func load(_ provider: NSItemProvider) async throws -> PhotoFiles.Stored {
        let type = MediaFile.type(from: provider) ?? UTType.image.identifier
        let incoming: URL = try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                guard let url else {
                    continuation.resume(throwing: error ?? LibraryError.unreadableImage)
                    return
                }
                // The file is only there until this returns.
                let file = PhotoFiles.incomingURL(like: url)
                do {
                    do {
                        try FileManager.default.moveItem(at: url, to: file)
                    } catch {
                        try FileManager.default.copyItem(at: url, to: file)
                    }
                    continuation.resume(returning: file)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
        defer { try? FileManager.default.removeItem(at: incoming) }
        return try await PhotoFiles.adoptMedia(incoming, move: true)
    }
}

/// Deletes the picked originals from the Photos app (iOS asks the user to confirm).
@MainActor
enum PhotoLibraryCleaner {
    static func requestAccess() async -> PHAuthorizationStatus {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .notDetermined else { return status }
        return await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    static func deleteAssets(_ identifiers: [String], library: LibraryStore) async {
        let status = await requestAccess()
        guard status == .authorized || status == .limited else {
            library.alert = AppAlert(title: String(localized: "「写真」から削除できませんでした"),
                                     message: String(localized: "写真へのアクセスが許可されていません。設定アプリ › Library › 写真 で「フルアクセス」を選んでください。読み込んだ写真は Library に保存されています。"))
            return
        }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        let missing = identifiers.count - assets.count
        if assets.count > 0 {
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.deleteAssets(assets)
                }
            } catch {
                if let photosError = error as? PHPhotosError, photosError.code == .userCancelled { return }
                library.alert = AppAlert(title: String(localized: "「写真」から削除できませんでした"),
                                         message: error.localizedDescription)
                return
            }
        }
        if missing > 0 {
            library.alert = AppAlert(title: String(localized: "削除できなかった写真があります"),
                                     message: String(localized: "写真へのアクセスが「選択した写真」に限られているため、\(missing)枚を「写真」から削除できませんでした。設定アプリ › Library › 写真 で「フルアクセス」にすると削除できます。"))
        }
    }
}

/// The system photo picker. It runs out of process, so picking needs no photo permission.
struct PhotoPicker: UIViewControllerRepresentable {
    /// How many can be picked; 0 for any number.
    let limit: Int
    let onFinish: ([PHPickerResult]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.filter = .any(of: [.images, .videos])
        configuration.selectionLimit = limit
        // The default selection: "ordered" numbers the photos but turns off swiping across them to select.
        configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {
        context.coordinator.onFinish = onFinish
    }

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        var onFinish: ([PHPickerResult]) -> Void

        init(onFinish: @escaping ([PHPickerResult]) -> Void) {
            self.onFinish = onFinish
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            onFinish(results)
        }
    }
}

extension View {
    /// Presents the photo picker and imports the selection into `folderID`.
    func photoImporter(isPresented: Binding<Bool>, folderID: UUID, library: LibraryStore) -> some View {
        sheet(isPresented: isPresented) {
            PhotoPicker(limit: library.photoLimit == nil ? 0 : library.room) { results in
                isPresented.wrappedValue = false
                guard !results.isEmpty else { return }
                let deleteOriginals = UserDefaults.standard.bool(forKey: SettingsKeys.deleteAfterImport)
                Task { @MainActor in
                    await PhotoImport.run(results, into: folderID, library: library, deleteOriginals: deleteOriginals)
                }
            }
            .ignoresSafeArea()
        }
    }
}
