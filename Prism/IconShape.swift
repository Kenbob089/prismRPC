import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Discord only rounds images slightly, so iOS-style corners have to be in the
/// picture itself. The Prism server cuts them for App Store icons.
enum IconShape {
    /// Discord ignores image links longer than this.
    private static let longestLink = 300

    static func isAppIcon(_ raw: String) -> Bool {
        roundedURL(raw) != nil
    }

    static func roundedURL(_ raw: String) -> URL? {
        guard let parts = URLComponents(string: raw.trimmed), parts.scheme?.lowercased() == "https",
              let host = parts.host?.lowercased(), host.hasSuffix(".mzstatic.com"),
              parts.query == nil else { return nil }
        let link = "\(StayOnline.server)/icon/\(host.dropLast(".mzstatic.com".count))\(parts.percentEncodedPath)"
        return link.count <= longestLink ? URL(string: link) : nil
    }

    /// The rounded link if the server can actually make it, otherwise the original.
    static func rounded(_ raw: String) async -> String {
        guard let url = roundedURL(raw) else { return raw }
        let key = "prism.round." + url.absoluteString
        if UserDefaults.standard.bool(forKey: key) { return url.absoluteString }
        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("image/png") == true else { return raw }
        UserDefaults.standard.set(true, forKey: key)
        return url.absoluteString
    }
}
