import AuthenticationServices
import UIKit

/// Shows pages of Google's on top of Library (UI tests answer in place of them).
@MainActor
protocol WebPages: AnyObject {
    /// Shows `url` until it goes to an address with `scheme`, which is returned; nil when the page was
    /// closed, by the person or with `close()`.
    func open(_ url: URL, scheme: String) async throws -> URL?
    func close()
}

/// The system's sign-in sheet. The page in it is Google's, apart from Library, and stays signed in as in
/// Safari, so choosing photos does not ask for the password again.
@MainActor
final class WebSheet: WebPages {
    /// The window the page is shown in.
    private final class Anchor: NSObject, ASWebAuthenticationPresentationContextProviding {
        let window: UIWindow

        init(window: UIWindow) { self.window = window }

        func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { window }
    }

    private var session: ASWebAuthenticationSession?
    private var anchor: Anchor?
    private var answer: CheckedContinuation<Result<URL?, Error>, Never>?
    /// Counts the pages shown: an old one may report its end only after the next has opened.
    private var number = 0

    func open(_ url: URL, scheme: String) async throws -> URL? {
        close()
        guard let screen = UIApplication.shared.topViewController, let window = screen.view.window else { return nil }
        anchor = Anchor(window: window)
        number += 1
        let number = number
        let result: Result<URL?, Error> = await withCheckedContinuation { continuation in
            answer = continuation
            let session = ASWebAuthenticationSession(url: url, callback: .customScheme(scheme)) { [weak self] callback, error in
                Task { @MainActor in
                    guard let self, self.number == number else { return }
                    self.ended(with: callback, error)
                }
            }
            session.presentationContextProvider = anchor
            self.session = session
            if !session.start() { ended(with: nil, OnlineError.refused(OnlineError.message(from: nil))) }
        }
        // While the page is on its way out, no alert can be shown.
        for _ in 0..<20 where UIApplication.shared.topViewController !== screen {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return try result.get()
    }

    func close() {
        session?.cancel()
        ended(with: nil, nil)
    }

    private func ended(with callback: URL?, _ error: Error?) {
        session = nil
        guard let answer else { return }
        self.answer = nil
        if let error, (error as? ASWebAuthenticationSessionError)?.code != .canceledLogin {
            answer.resume(returning: .failure(error))
        } else {
            answer.resume(returning: .success(callback))
        }
    }
}
