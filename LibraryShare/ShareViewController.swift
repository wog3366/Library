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
        model.onFinished = { [weak self] in self?.close() }
        model.run(ShareSaver.jobs(for: attachments))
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

    func run(_ jobs: [ShareSaver.Job]) {
        guard !jobs.isEmpty else {
            phase = .failed(String(localized: "共有された項目に画像や動画がありませんでした。", bundle: AppLanguage.bundle))
            return
        }
        phase = .saving(done: 0, total: jobs.count)
        Task {
            var saved = 0
            var failed = 0
            var lastError: Error?
            for job in jobs {
                do {
                    try await job()
                    saved += 1
                } catch {
                    failed += 1
                    lastError = error
                }
                phase = .saving(done: saved + failed, total: jobs.count)
            }
            guard saved > 0 else {
                phase = .failed(lastError?.localizedDescription ?? String(localized: "保存できませんでした。", bundle: AppLanguage.bundle))
                return
            }
            finish(saved: saved, failed: failed)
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
    typealias Job = () async throws -> Void

    /// Prefer the files. Some shares include both the original picture and its web address.
    static func jobs(for attachments: [NSItemProvider]) -> [Job] {
        let media = attachments.filter { !MediaFile.shareTypes(from: $0).isEmpty }
        if !media.isEmpty {
            return media.map { provider in
                {
                    do {
                        try await SharedInbox.save(provider)
                    } catch SharedInbox.StoreError.unreadable where provider.canLoadObject(ofClass: URL.self) {
                        try await download(address(from: provider))
                    }
                }
            }
        }
        let files = attachments.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        if !files.isEmpty {
            return files.map { file in { try await SharedInbox.save(file) } }
        }
        return attachments.filter { $0.canLoadObject(ofClass: URL.self) }.map { link in
            { try await download(address(from: link)) }
        }
    }

    enum PageError: LocalizedError {
        case noPicture

        var errorDescription: String? {
            String(localized: "保存できる画像や動画が見つかりませんでした。元のファイルか、ファイルへの直接リンクを共有してください。",
                   bundle: AppLanguage.bundle)
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    private static func address(from link: NSItemProvider) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            _ = link.loadObject(ofClass: URL.self) { url, error in
                continuation.resume(with: Result<URL, any Error> {
                    guard let url else { throw error ?? SharedInbox.StoreError.unreadable }
                    return url
                })
            }
        }
    }

    /// Follow a shared page only once, preferring a movie or GIF to its still poster.
    private static func download(_ address: URL, mayBePage: Bool = true) async throws {
        guard PagePicture.isWebAddress(address) else { throw SharedInbox.StoreError.unreadable }
        let (file, response) = try await session.download(from: address)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let response = response as? HTTPURLResponse, 200..<300 ~= response.statusCode,
              let finalURL = response.url, PagePicture.isWebAddress(finalURL) else {
            throw SharedInbox.StoreError.unreadable
        }
        let type = response.mimeType.flatMap { UTType(mimeType: $0) }
        if type?.conforms(to: .html) == true {
            guard mayBePage else { throw PageError.noPicture }
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            let beginning = try handle.read(upToCount: 1 << 21) ?? Data()
            let candidates = PagePicture.candidates(in: String(decoding: beginning, as: UTF8.self), of: finalURL)
            for candidate in candidates {
                do {
                    return try await download(candidate, mayBePage: false)
                } catch let error as SharedInbox.StoreError where error != .unreadable {
                    throw error
                } catch {
                    try Task.checkCancellation()
                }
            }
            throw PageError.noPicture
        }
        if type?.conforms(to: .image) == true,
           let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes > SharedInbox.maxFileSize {
            throw SharedInbox.StoreError.tooLarge
        }
        let ext = type?.preferredFilenameExtension ?? finalURL.pathExtension
        try await SharedInbox.keep(SharedInbox.copy(file, extension: ext))
    }
}
