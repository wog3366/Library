import UIKit
import UniformTypeIdentifiers

/// Not for main: says what an app hands over when it shares.
final class ProbeViewController: UIViewController {
    private let label = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        label.numberOfLines = 0
        label.font = .systemFont(ofSize: 11)
        label.textColor = .black
        label.frame = view.bounds.insetBy(dx: 12, dy: 60)
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        label.accessibilityIdentifier = "probe.text"
        label.text = "probe…"
        view.addSubview(label)
        view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(close)))
        Task { await look() }
    }

    private func look() async {
        var lines = ["== \(Date.now)"]
        for case let item as NSExtensionItem in extensionContext?.inputItems ?? [] {
            lines.append("item title: \(item.attributedTitle?.string ?? "-") text: \(item.attributedContentText?.string ?? "-") info: \((item.userInfo ?? [:]).keys)")
            for provider in item.attachments ?? [] {
                lines.append("- types: \(provider.registeredTypeIdentifiers.joined(separator: ", ")) name: \(provider.suggestedName ?? "-")")
                for type in provider.registeredTypeIdentifiers {
                    let value = await Self.value(of: provider, type: type)
                    lines.append("    \(type) = \(value)")
                }
            }
        }
        let text = lines.joined(separator: "\n")
        label.text = text
        if let folder = AppGroup.containerURL {
            let file = folder.appendingPathComponent("probe.log")
            let before = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            try? (before + text + "\n").write(to: file, atomically: true, encoding: .utf8)
        }
    }

    private static func value(of provider: NSItemProvider, type: String) async -> String {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type, options: nil) { item, error in
                let text: String
                if let url = item as? URL {
                    text = "URL " + url.absoluteString
                } else if let data = item as? Data {
                    text = "Data \(data.count)"
                } else if let string = item as? String {
                    text = "String " + string
                } else if let image = item as? UIImage {
                    text = "UIImage \(image.size)"
                } else if let item {
                    text = "\(Swift.type(of: item)) \(item)"
                } else {
                    text = "nil " + (error.map { "\($0)" } ?? "")
                }
                continuation.resume(returning: String(text.prefix(400)))
            }
        }
    }

    @objc private func close() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}
