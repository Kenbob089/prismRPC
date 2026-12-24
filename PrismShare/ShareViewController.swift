import UIKit
import UniformTypeIdentifiers

/// Takes a YouTube link from the share sheet and hands it to Prism, which holds
/// the Discord sign-in and does the sending.
final class ShareViewController: UIViewController {
    private var started = false

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started else { return }
        started = true
        Task { @MainActor in await forward() }
    }

    private func forward() async {
        guard let found = YouTube.link(in: await sharedText()) else {
            finish(saying: "Prism can only share YouTube videos.")
            return
        }
        var link = URLComponents()
        link.scheme = "prism"
        link.host = "youtube"
        let time = found.start > 0 ? "&t=\(found.start)" : ""
        link.queryItems = [URLQueryItem(name: "url", value: "https://www.youtube.com/watch?v=\(found.id)\(time)")]
        guard let url = link.url, open(url) else {
            finish(saying: "Couldn't open Prism. Open it yourself and try again.")
            return
        }
        try? await Task.sleep(for: .milliseconds(300))
        done()
    }

    // Kept synchronous: from async code Swift would pick the async variant.
    private func done() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }

    private func sharedText() async -> String {
        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        var found: [String] = []
        for provider in items.flatMap({ $0.attachments ?? [] }) {
            for type in [UTType.url, UTType.plainText] where provider.hasItemConformingToTypeIdentifier(type.identifier) {
                guard let value = try? await provider.loadItem(forTypeIdentifier: type.identifier) else { continue }
                if let url = value as? URL {
                    found.append(url.absoluteString)
                } else if let text = value as? String {
                    found.append(text)
                }
            }
        }
        return found.joined(separator: " ")
    }

    /// Share extensions have no official way to open their app, and Xcode blocks
    /// the direct call. So find the application object and message it at runtime.
    private func open(_ url: URL) -> Bool {
        typealias Open = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        var responder: UIResponder? = self
        while let current = responder {
            if current.responds(to: selector), let method = current.method(for: selector) {
                unsafeBitCast(method, to: Open.self)(current, selector, url as NSURL, NSDictionary(), nil)
                return true
            }
            responder = current.next
        }
        return false
    }

    private func finish(saying message: String) {
        let alert = UIAlertController(title: "Prism", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in
            self?.done()
        })
        present(alert, animated: true)
    }
}
