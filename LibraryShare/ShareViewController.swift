import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Share extension entry point: saves shared images into the App Group inbox and closes itself.
final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
        modalPresentationStyle = .overFullScreen
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        modalPresentationStyle = .overFullScreen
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

        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }
            .filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
        model.onFinished = { [weak self] in self?.close() }
        model.run(providers)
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

    private(set) var phase: Phase = .saving(done: 0, total: 0)
    @ObservationIgnored var onFinished: (() -> Void)?

    var canClose: Bool {
        if case .saving = phase { return false }
        return true
    }

    func run(_ providers: [NSItemProvider]) {
        guard !providers.isEmpty else {
            phase = .failed("共有された項目に画像がありませんでした。")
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
                phase = .failed(lastError?.localizedDescription ?? "保存できませんでした。")
                return
            }
            phase = .finished(saved: saved, failed: failed)
            if failed == 0 {
                try? await Task.sleep(for: .milliseconds(900))
                onFinished?()
            }
        }
    }
}

/// Copies one shared item into the inbox, preferring the original file over a re-encoded image.
enum ShareSaver {
    static func save(_ provider: NSItemProvider) async throws {
        let type = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .image) == true }
            ?? UTType.image.identifier
        do {
            try await saveFileRepresentation(of: provider, type: type)
        } catch let error as SharedInbox.StoreError where error != .notAnImage {
            throw error
        } catch {
            try await saveLoadedItem(of: provider, type: type)
        }
    }

    private static func saveFileRepresentation(of provider: NSItemProvider, type: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                guard let url else {
                    continuation.resume(throwing: error ?? SharedInbox.StoreError.notAnImage)
                    return
                }
                do {
                    try SharedInbox.store(copyOf: url)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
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
            try SharedInbox.store(copyOf: url)
        case let data as Data:
            try SharedInbox.store(data: data)
        case let image as UIImage:
            guard let data = image.heicData() ?? image.jpegData(compressionQuality: 0.92) else {
                throw SharedInbox.StoreError.notAnImage
            }
            try SharedInbox.store(data: data)
        default:
            throw SharedInbox.StoreError.notAnImage
        }
    }
}
