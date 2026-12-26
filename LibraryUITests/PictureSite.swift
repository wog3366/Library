import Foundation
import Network

/// A small web site that the test itself serves on this machine, for Safari to show.
final class PictureSite: @unchecked Sendable {
    private let listener: NWListener
    private let pages: [String: (type: String, content: Data)]

    init(pages: [String: (type: String, content: Data)]) throws {
        self.pages = pages
        listener = try NWListener(using: .tcp, on: .any)
        let isReady = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { isReady.signal() } }
        listener.newConnectionHandler = { [weak self] in self?.answer($0) }
        listener.start(queue: .global())
        guard isReady.wait(timeout: .now() + 10) == .success else { throw CocoaError(.featureUnsupported) }
    }

    func address(of page: String) -> URL { URL(string: "http://localhost:\(listener.port!.rawValue)\(page)")! }

    func close() { listener.cancel() }

    private func answer(_ connection: NWConnection) {
        connection.start(queue: .global())
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [pages] request, _, _, _ in
            // "GET /page HTTP/1.1"
            let words = String(decoding: request ?? Data(), as: UTF8.self).split(separator: " ", maxSplits: 2)
            let page = words.count > 1 ? pages[String(words[1])] : nil
            let head = "HTTP/1.1 \(page == nil ? "404 Not Found" : "200 OK")\r\nContent-Type: \(page?.type ?? "text/plain")\r\n"
                + "Content-Length: \(page?.content.count ?? 0)\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(head.utf8) + (page?.content ?? Data()), contentContext: .finalMessage,
                            completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
