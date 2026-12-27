import Foundation

/// Safari requires a native side for a web extension. Everything happens in its
/// scripts, so this only closes any request.
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        context.completeRequest(returningItems: nil)
    }
}
