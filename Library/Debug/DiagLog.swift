import UIKit

/// Not for main: what happened when, in Documents/diag.log. Times are those of CACurrentMediaTime.
@MainActor
final class DiagLog: NSObject {
    static let shared = DiagLog()
    private var lines: [String] = []
    private var link: CADisplayLink?
    private weak var scroll: UIScrollView?
    private var wokeAt: CFTimeInterval = 0
    private let queue = DispatchQueue(label: "diag")
    private let file = URL.documentsDirectory.appending(path: "diag.log")

    private override init() {
        super.init()
        lines.append("ZERO \(Date().timeIntervalSince1970 - CACurrentMediaTime())")
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
        let wake = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue, true, -1_000_000_000) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.wokeAt = CACurrentMediaTime() }
        }
        let sleep = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 1_000_000_000) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.sleeps() }
        }
        NotificationCenter.default.addObserver(forName: nil, object: nil, queue: nil) { note in
            let name = note.name.rawValue
            guard name.contains("Scene") || name.contains("Application") || name.contains("eactivat") || name.contains("Switcher") else { return }
            let info = (note.userInfo ?? [:]).map { "\($0.key)=\(String(describing: $0.value).prefix(60))" }.joined(separator: ",")
            let time = CACurrentMediaTime()
            DispatchQueue.main.async { DiagLog.shared.lines.append(String(format: "A %.4f ", time) + name + " " + info.replacingOccurrences(of: "\n", with: " ")) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), wake, .commonModes)
        CFRunLoopAddObserver(CFRunLoopGetMain(), sleep, .commonModes)
    }

    func note(_ text: String) {
        lines.append(String(format: "N %.4f ", CACurrentMediaTime()) + text)
    }

    /// Every frame of `view`, and for how long the main thread was busy at a time.
    func follow(_ view: UIScrollView?) {
        scroll = view
        link?.invalidate()
        link = nil
        guard view != nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let scroll else { return }
        let state = scroll.isTracking ? "drag" : scroll.isDecelerating ? "slow" : "-"
        lines.append(String(format: "F %.4f %.4f %.2f %.1f ", link.timestamp, CACurrentMediaTime(), scroll.contentOffset.y, scroll.contentInset.top) + state)
    }

    private func sleeps() {
        let now = CACurrentMediaTime()
        if link != nil, wokeAt > 0, now - wokeAt > 0.002 { lines.append(String(format: "B %.4f %.1f", wokeAt, (now - wokeAt) * 1000)) }
    }

    func flush() {
        guard !lines.isEmpty else { return }
        let data = Data((lines.joined(separator: "\n") + "\n").utf8)
        lines = []
        queue.async { [file] in
            if let handle = try? FileHandle(forWritingTo: file) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
                try? handle.close()
            } else {
                try? data.write(to: file)
            }
        }
    }
}
