import UIKit

/// Loads pictures for the app's own screens. Unlike AsyncImage it keeps them,
/// and tries again, so rows in a scrolling list don't end up blank.
enum ImageLoader {
    private static let cache = NSCache<NSString, UIImage>()

    static func load(_ url: URL, dark: Bool = false) async -> UIImage? {
        let key = "\(url.absoluteString)|\(dark)" as NSString
        if let known = cache.object(forKey: key) { return known }
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(700 * attempt)) }
            if Task.isCancelled { return nil }
            guard let (data, response) = try? await URLSession.shared.data(from: url) else { continue }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            if status == 404 { return nil }
            guard status == 200, var image = UIImage(data: data) else { continue }
            if dark, let changed = IconStyler.darkened(image, side: 256) { image = changed }
            cache.setObject(image, forKey: key)
            return image
        }
        return nil
    }
}

enum IconStyler {
    /// Draws the image into a square of `side` pixels, then applies the dark treatment.
    static func darkened(_ image: UIImage, side: Int) -> UIImage? {
        guard let source = image.cgImage else { return nil }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        let output: CGImage? = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side,
                                          bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: space, bitmapInfo: info) else { return nil }
            context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
            var copy = Array(buffer)
            DarkIcon.apply(&copy, width: side, height: side)
            buffer.copyBytes(from: copy)
            return context.makeImage()
        }
        return output.map { UIImage(cgImage: $0) }
    }

    private static func png(_ image: UIImage, side: CGFloat, rounded: Bool) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = !rounded
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        return UIGraphicsImageRenderer(bounds: bounds, format: format).pngData { _ in
            if rounded { UIBezierPath(roundedRect: bounds, cornerRadius: side * 0.2237).addClip() }
            image.draw(in: bounds)
        }
    }

    /// A link to the dark version of an app icon, or nil to use the normal one.
    static func dark(_ raw: String, rounded: Bool) async -> String? {
        guard IconShape.isAppIcon(raw), let url = URL(string: raw.trimmed) else { return nil }
        let style = PrismStorage.iconStyle
        if style == "light" { return nil }
        if style == "adaptive" {
            let isDark = await MainActor.run { UIScreen.main.traitCollection.userInterfaceStyle == .dark }
            if !isDark { return nil }
        }

        // Reuse the upload if the server still has it.
        let key = "prism.dark.\(rounded)|\(raw)"
        if let saved = UserDefaults.standard.string(forKey: key), let link = URL(string: saved) {
            var check = URLRequest(url: link)
            check.httpMethod = "HEAD"
            check.timeoutInterval = 6
            if let (_, response) = try? await URLSession.shared.data(for: check),
               (response as? HTTPURLResponse)?.statusCode == 200 {
                return saved
            }
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let original = UIImage(data: data),
              let changed = darkened(original, side: 512) else { return nil }
        var output = png(changed, side: 512, rounded: rounded)
        if output.count > 380_000 { output = png(changed, side: 320, rounded: rounded) }
        do {
            let link = try await DiscordAPI.shared.upload(output, type: "image/png", kind: "icon")
            UserDefaults.standard.set(link, forKey: key)
            return link
        } catch {
            PrismStorage.log("Error: dark icon: \(error.localizedDescription)")
            return nil
        }
    }

    /// Centre-crops a chosen photo to a square and shrinks it for uploading.
    static func square(_ data: Data) -> Data? {
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let short = min(image.size.width, image.size.height)
        for (side, quality) in [(1024.0, 0.85), (768.0, 0.75), (512.0, 0.65)] {
            let target = min(CGFloat(side), short * image.scale)
            let ratio = target / short
            let drawn = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let bounds = CGRect(x: 0, y: 0, width: target, height: target)
            let jpeg = UIGraphicsImageRenderer(bounds: bounds, format: format).jpegData(withCompressionQuality: quality) { context in
                UIColor.white.setFill()
                context.fill(bounds)
                image.draw(in: CGRect(x: (target - drawn.width) / 2, y: (target - drawn.height) / 2,
                                      width: drawn.width, height: drawn.height))
            }
            if jpeg.count <= 380_000 { return jpeg }
        }
        return nil
    }
}
