import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Share extension entry point: saves shared images and videos into the App Group inbox and closes itself.
/// Only the glass square shows; the app that shared the images stays visible around it.
final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
        presentOverTheApp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        presentOverTheApp()
    }

    private func presentOverTheApp() {
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.tintColor = .libraryAccent

        let card = ShareCardView(model: model) { [weak self] in self?.close() }
        let host = UIHostingController(rootView: card.tint(.libraryAccent))
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        host.didMove(toParent: self)

        let attachments = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        let media = attachments.filter { MediaFile.type(from: $0) != nil }
        // A page shared from Safari arrives as what SharePreprocessor.js found on it.
        let page = attachments.first { $0.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier) }
        model.onFinished = { [weak self] in self?.close() }
        model.run(media, page: media.isEmpty ? page : nil)
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        clearContainers()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        clearContainers()
    }

    /// iOS 26 puts the extension's view in containers with an opaque background (black in dark mode,
    /// white in light) that covered the whole app that shared the images; they are made clear.
    private func clearContainers() {
        var container = view.superview
        while let current = container {
            if current.backgroundColor != .clear { current.backgroundColor = .clear }
            current.isOpaque = false
            container = current.superview
        }
    }

    private func close() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}

@MainActor
@Observable
final class ShareModel {
    enum Phase: Equatable {
        case saving(done: Int, total: Int)
        case finished(saved: Int, failed: Int)
        case failed(String)
    }

    private(set) var phase: Phase = .saving(done: 0, total: 0) {
        didSet { lastProgress = .now }
    }
    @ObservationIgnored var onFinished: (() -> Void)?
    @ObservationIgnored private var lastProgress = Date.now

    /// Not while saving, unless nothing has come for a while: the app that shared the image may
    /// never hand it over, and the clear view would keep covering it.
    var canClose: Bool {
        if case .saving = phase { return Date.now.timeIntervalSince(lastProgress) > 10 }
        return true
    }

    func run(_ providers: [NSItemProvider], page: NSItemProvider?) {
        if providers.isEmpty, let page {
            runPage(page)
            return
        }
        guard !providers.isEmpty else {
            phase = .failed(String(localized: "共有された項目に画像や動画がありませんでした。", bundle: AppLanguage.bundle))
            return
        }
        phase = .saving(done: 0, total: providers.count)
        Task {
            var saved = 0
            var failed = 0
            var lastError: Error?
            for provider in providers {
                do {
                    try await ShareSaver.save(provider)
                    saved += 1
                } catch {
                    failed += 1
                    lastError = error
                }
                phase = .saving(done: saved + failed, total: providers.count)
            }
            guard saved > 0 else {
                phase = .failed(lastError?.localizedDescription ?? String(localized: "保存できませんでした。", bundle: AppLanguage.bundle))
                return
            }
            finish(saved: saved, failed: failed)
        }
    }

    /// A page shared from Safari: the picture it shows when it is a picture opened on its own.
    private func runPage(_ page: NSItemProvider) {
        phase = .saving(done: 0, total: 1)
        Task {
            do {
                try await ShareSaver.savePicture(of: page)
                finish(saved: 1, failed: 0)
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func finish(saved: Int, failed: Int) {
        phase = .finished(saved: saved, failed: failed)
        guard failed == 0 else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(900))
            onFinished?()
        }
    }
}

/// Copies one shared image or video into the inbox, preferring the original file over a re-encoded image.
enum ShareSaver {
    enum PageError: LocalizedError {
        case noPicture

        var errorDescription: String? {
            String(localized: "このページから保存できる画像が見つかりませんでした。画像だけを開いたページで共有してください。",
                   bundle: AppLanguage.bundle)
        }
    }

    /// Saves the picture SharePreprocessor.js read from the page Safari shared.
    static func savePicture(of page: NSItemProvider) async throws {
        let item: NSSecureCoding? = try await withCheckedThrowingContinuation { continuation in
            page.loadItem(forTypeIdentifier: UTType.propertyList.identifier, options: nil) { item, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: item)
                }
            }
        }
        let results = (item as? NSDictionary)?[NSExtensionJavaScriptPreprocessingResultsKey] as? NSDictionary
        guard let dataURL = results?["picture"] as? NSString, let data = decode(dataURL: dataURL) else {
            throw PageError.noPicture
        }
        try await SharedInbox.keep(SharedInbox.copy(data))
    }

    /// The bytes of a base64 data URL ("data:image/png;base64,…"), decoded a piece at a time: a large
    /// picture is tens of megabytes of text, and a share extension has little memory to hold it twice.
    static func decode(dataURL: NSString) -> Data? {
        let comma = dataURL.range(of: ",")
        guard comma.location != NSNotFound, dataURL.substring(to: comma.location).hasSuffix(";base64") else { return nil }
        let start = comma.location + 1
        let piece = 1 << 22 // 4 MB of text; a multiple of 4, so each piece decodes on its own
        var data = Data()
        data.reserveCapacity((dataURL.length - start) / 4 * 3)
        var location = start
        while location < dataURL.length {
            let length = min(piece, dataURL.length - location)
            let decoded: Data? = autoreleasepool {
                Data(base64Encoded: dataURL.substring(with: NSRange(location: location, length: length)))
            }
            guard let decoded else { return nil }
            data.append(decoded)
            location += length
        }
        return data.isEmpty ? nil : data
    }

    static func save(_ provider: NSItemProvider) async throws {
        let type = MediaFile.type(from: provider) ?? UTType.image.identifier
        do {
            try await SharedInbox.keep(copyOfFile(of: provider, type: type))
        } catch let error as SharedInbox.StoreError where error != .unreadable {
            throw error
        } catch {
            try await saveLoadedItem(of: provider, type: type)
        }
    }

    /// The file is only there until the closure returns, so it is copied inside it.
    private static func copyOfFile(of provider: NSItemProvider, type: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                continuation.resume(with: Result<URL, any Error> {
                    guard let url else { throw error ?? SharedInbox.StoreError.unreadable }
                    return try SharedInbox.copy(url)
                })
            }
        }
    }

    private static func saveLoadedItem(of provider: NSItemProvider, type: String) async throws {
        let item: NSSecureCoding? = try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type, options: nil) { item, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: item)
                }
            }
        }
        switch item {
        case let url as URL where url.isFileURL:
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            try await SharedInbox.keep(SharedInbox.copy(url))
        case let data as Data:
            try await SharedInbox.keep(SharedInbox.copy(data))
        case let image as UIImage:
            guard let data = image.heicData() ?? image.jpegData(compressionQuality: 0.92) else {
                throw SharedInbox.StoreError.unreadable
            }
            try await SharedInbox.keep(SharedInbox.copy(data))
        default:
            throw SharedInbox.StoreError.unreadable
        }
    }
}
