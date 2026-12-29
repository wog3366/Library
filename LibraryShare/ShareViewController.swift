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

        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        model.onFinished = { [weak self] in self?.close() }
        model.run(ShareSaver.jobs(for: items.flatMap { $0.attachments ?? [] },
                                  text: items.compactMap { $0.attributedContentText?.string }.joined(separator: " ")))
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

    /// Some apps put a post link and a preview in separate providers. Keep real files first.
    static func jobs(for attachments: [NSItemProvider], text: String) -> [Job] {
        let media = attachments.filter { !MediaFile.shareTypes(from: $0).isEmpty }
        let files = media.isEmpty ? attachments.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) } : media
        let links = attachments.filter {
            $0.registeredTypeIdentifiers.contains(UTType.url.identifier) ||
                ($0.canLoadObject(ofClass: URL.self) && !$0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier))
        }
        let caption = text.isEmpty ? nil : XPost.link(in: text)
        let plain = attachments.first { $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) }
        if files.isEmpty, links.count > 1 {
            return links.map { link in { try await download(address(from: link)) } }
        }
        func sharedLink() async throws -> URL {
            if links.count == 1, let link = links.first, let url = try? await address(from: link),
               PagePicture.isWebAddress(url) { return url }
            if let caption { return caption }
            if let plain { return try await postAddress(from: plain) }
            throw SharedInbox.StoreError.unreadable
        }
        if files.isEmpty {
            guard !links.isEmpty || caption != nil || plain != nil else { return [] }
            return [{ try await download(sharedLink()) }]
        }
        return files.map { provider in
            {
                // An X video or GIF can arrive as just a poster and a post URL.
                if files.count == 1, let type = MediaFile.shareTypes(from: provider).first.flatMap({ UTType($0) }),
                   type.conforms(to: .image), !type.conforms(to: .gif),
                   let url = try? await sharedLink(), let post = XPost(url) {
                    let urls = try await post.candidates()
                    if post.wantsVideo || urls.first?.host == "video.twimg.com" { return try await downloadFirst(urls) }
                }
                do {
                    try await SharedInbox.save(provider)
                } catch SharedInbox.StoreError.unreadable {
                    if files.count == 1 { return try await download(sharedLink()) }
                    guard provider.canLoadObject(ofClass: URL.self) else { throw SharedInbox.StoreError.unreadable }
                    try await download(address(from: provider))
                }
            }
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

    private static func postAddress(from provider: NSItemProvider) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, error in
                let text = item as? String ?? (item as? Data).flatMap { String(data: $0, encoding: .utf8) }
                if let text, let link = XPost.link(in: text) {
                    continuation.resume(returning: link)
                } else {
                    continuation.resume(throwing: error ?? PageError.noPicture)
                }
            }
        }
    }

    private static func downloadFirst(_ candidates: [URL]) async throws {
        for candidate in candidates {
            do {
                return try await download(candidate, mayBePage: false)
            } catch let error as SharedInbox.StoreError where error != .unreadable {
                throw error
            } catch let error as CocoaError where error.code == .fileWriteOutOfSpace {
                throw error
            } catch {
                try Task.checkCancellation()
            }
        }
        throw PageError.noPicture
    }

    /// Follow a shared page only once, preferring a movie or GIF to its still poster.
    private static func download(_ address: URL, mayBePage: Bool = true) async throws {
        guard PagePicture.isWebAddress(address) else { throw SharedInbox.StoreError.unreadable }
        if mayBePage, let post = XPost(address) { return try await downloadFirst(post.candidates()) }
        let (file, response) = try await session.download(from: address)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let response = response as? HTTPURLResponse, 200..<300 ~= response.statusCode,
              let finalURL = response.url, PagePicture.isWebAddress(finalURL) else {
            throw SharedInbox.StoreError.unreadable
        }
        let type = response.mimeType.flatMap { UTType(mimeType: $0) }
        if type?.conforms(to: .html) == true {
            guard mayBePage else { throw PageError.noPicture }
            if let post = XPost(finalURL) { return try await downloadFirst(post.candidates()) }
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            let beginning = try handle.read(upToCount: 1 << 21) ?? Data()
            try await downloadFirst(PagePicture.candidates(in: String(decoding: beginning, as: UTF8.self), of: finalURL))
            return
        }
        if type?.conforms(to: .image) == true,
           let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes > SharedInbox.maxFileSize {
            throw SharedInbox.StoreError.tooLarge
        }
        let ext = type?.preferredFilenameExtension ?? finalURL.pathExtension
        let movie = address.host == "video.twimg.com" && address.pathExtension.lowercased() == "mp4"
        try await SharedInbox.keep(SharedInbox.copy(file, extension: movie ? "mp4" : ext), requested: movie ? .mpeg4Movie : nil)
    }
}
