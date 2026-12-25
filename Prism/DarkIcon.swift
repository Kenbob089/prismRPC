import Foundation

/// Makes a dark version of an app icon. Apple doesn't publish apps' own dark
/// icons, so this follows the usual iOS treatment: the background turns dark
/// and the symbol keeps, or takes on, the colour.
enum DarkIcon {
    typealias Color = (r: Double, g: Double, b: Double)

    /// `pixels` is opaque RGBA, four bytes per pixel.
    static func apply(_ pixels: inout [UInt8], width: Int, height: Int) {
        guard width > 8, height > 8, pixels.count == width * height * 4 else { return }

        func color(_ x: Int, _ y: Int) -> Color {
            let i = (y * width + x) * 4
            return (Double(pixels[i]), Double(pixels[i + 1]), Double(pixels[i + 2]))
        }

        // The background, judged from a small patch inside each corner. Blending
        // between them follows straight gradients too.
        let inset = max(1, width / 32)
        let size = max(1, width / 40)
        func patch(_ left: Int, _ top: Int) -> Color {
            var sum: Color = (0, 0, 0)
            for y in top..<(top + size) {
                for x in left..<(left + size) {
                    let c = color(x, y)
                    sum = (sum.r + c.r, sum.g + c.g, sum.b + c.b)
                }
            }
            let n = Double(size * size)
            return (sum.r / n, sum.g / n, sum.b / n)
        }
        let far = width - inset - size
        let low = height - inset - size
        let corners = [patch(inset, inset), patch(far, inset), patch(inset, low), patch(far, low)]

        func background(_ x: Int, _ y: Int) -> Color {
            let u = Double(x) / Double(width - 1)
            let v = Double(y) / Double(height - 1)
            return mix(mix(corners[0], corners[1], u), mix(corners[2], corners[3], u), v)
        }

        // Does the edge of the icon match that background?
        var edge = 0.0
        var samples = 0
        for step in 0..<32 {
            let x = inset + step * (width - 2 * inset - 1) / 31
            let y = inset + step * (height - 2 * inset - 1) / 31
            for (px, py) in [(x, inset), (x, height - inset - 1), (inset, y), (width - inset - 1, y)] {
                edge += distance(color(px, py), background(px, py))
                samples += 1
            }
        }
        let plain = edge / Double(samples) < 30

        let average = mix(mix(corners[0], corners[1], 0.5), mix(corners[2], corners[3], 0.5), 0.5)
        // Already dark: leave it alone.
        if plain && luminance(average) < 0.22 { return }
        let coloured = saturation(average) > 0.3

        for y in 0..<height {
            let shade = Double(y) / Double(height - 1)
            let dark = mix((46, 46, 48), (20, 20, 22), shade)
            for x in 0..<width {
                var pixel = color(x, y)
                if plain {
                    let back = background(x, y)
                    let amount = min(max((distance(pixel, back) - 14) / 70, 0), 1)
                    if coloured && luminance(pixel) > 0.75 && saturation(pixel) < 0.25 {
                        // A white symbol takes on the old background colour.
                        pixel = brightened(back)
                    } else if luminance(pixel) < 0.25 {
                        // A black symbol turns light.
                        pixel = (232, 232, 235)
                    }
                    pixel = mix(dark, pixel, amount)
                } else {
                    // Pictures have no background to separate, so they are dimmed.
                    pixel = (pixel.r * 0.68, pixel.g * 0.68, pixel.b * 0.68)
                }
                let i = (y * width + x) * 4
                pixels[i] = byte(pixel.r)
                pixels[i + 1] = byte(pixel.g)
                pixels[i + 2] = byte(pixel.b)
            }
        }
    }

    private static func byte(_ value: Double) -> UInt8 { UInt8(min(max(value.rounded(), 0), 255)) }

    private static func mix(_ a: Color, _ b: Color, _ t: Double) -> Color {
        (a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t)
    }

    private static func distance(_ a: Color, _ b: Color) -> Double {
        let r = a.r - b.r, g = a.g - b.g, bl = a.b - b.b
        return (r * r + g * g + bl * bl).squareRoot()
    }

    private static func luminance(_ c: Color) -> Double {
        (0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b) / 255
    }

    private static func saturation(_ c: Color) -> Double {
        let high = max(c.r, c.g, c.b)
        return high == 0 ? 0 : (high - min(c.r, c.g, c.b)) / high
    }

    /// Lifts a colour enough to read on a dark background.
    private static func brightened(_ c: Color) -> Color {
        let amount = max(0, 0.5 - luminance(c))
        return mix(c, (255, 255, 255), amount)
    }
}
