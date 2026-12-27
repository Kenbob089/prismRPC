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
        // Clear of the outer rim, where store artwork often has a baked highlight.
        let inset = max(1, width / 24)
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

        let count = width * height
        var source = [Color]()
        source.reserveCapacity(count)
        for y in 0..<height {
            for x in 0..<width { source.append(color(x, y)) }
        }
        let radius = max(2, width / 170)

        // A white symbol on a colourful background, gradients included, swaps:
        // the background turns dark and the symbol takes on its colours.
        var white = [Bool](repeating: false, count: count)
        var whites = 0, vivid = 0, blacks = 0
        for i in 0..<count {
            let pixel = source[i]
            if luminance(pixel) > 0.8 && saturation(pixel) < 0.2 {
                white[i] = true
                whites += 1
            } else if luminance(pixel) < 0.15 {
                blacks += 1
            } else if saturation(pixel) > 0.4 {
                vivid += 1
            }
        }
        let share = Double(whites) / Double(count)
        // A white rim means the white is the background, not a symbol.
        var paleRim = 0
        for step in 0..<32 {
            let x = inset + step * (width - 2 * inset - 1) / 31
            let y = inset + step * (height - 2 * inset - 1) / 31
            for (px, py) in [(x, inset), (x, height - inset - 1), (inset, y), (width - inset - 1, y)]
            where white[py * width + px] {
                paleRim += 1
            }
        }
        let swaps = paleRim < 32 && share > 0.02 && share < 0.55 && Double(blacks) / Double(count) < 0.03
            && Double(vivid) / Double(max(1, count - whites)) > 0.75

        var result = source
        // A round coloured emblem on white, such as Safari's compass, is kept whole
        // and only its surroundings turn dark, so no shadow or white edge is left.
        if plain, luminance(average) > 0.8, let disc = solidDisc(source, width: width, height: height) {
            for y in 0..<height {
                let dark = backdrop(y, height)
                for x in 0..<width {
                    let dx = Double(x) - disc.x, dy = Double(y) - disc.y
                    let inside = min(max(disc.radius - (dx * dx + dy * dy).squareRoot() + 0.5, 0), 1)
                    result[y * width + x] = mix(dark, source[y * width + x], inside)
                }
            }
        } else if swaps {
            // Cream and lightly shaded parts of a symbol count as the symbol too,
            // or they would be read as background and leave dark streaks.
            let pale = source.map { min($0.r, $0.g, $0.b) > 140 }
            let field = colourField(source, white: pale, width: width, height: height, gap: radius * 2)
            // Symbols don't reach the rim, where artwork often has a highlight.
            let margin = width / 16
            var amounts = [Double](repeating: 0, count: count)
            for y in margin..<(height - margin) {
                for x in margin..<(width - margin) {
                    let i = y * width + x
                    let back = field(x, y)
                    let pixel = source[i]
                    // How far from the background towards white, going by the
                    // weakest channel, which shading and tints hardly change.
                    let low: Double = min(back.r, back.g, back.b)
                    var part = projection(pixel, from: back, to: (255, 255, 255))
                    if low < 190 { part = max(part, (min(pixel.r, pixel.g, pixel.b) - low) / (235 - low)) }
                    amounts[i] = smooth((part - 0.2) / 0.5)
                }
            }
            let palette = instagramColours(amounts, field: field, width: width, height: height)
            for y in 0..<height {
                let dark = backdrop(y, height)
                for x in 0..<width {
                    let i = y * width + x
                    let colour = palette?(x, y) ?? brightened(field(x, y))
                    result[i] = mix(dark, colour, amounts[i])
                }
            }
        } else if plain {
            var like = [Bool](repeating: false, count: count)
            for y in 0..<height {
                for x in 0..<width {
                    like[y * width + x] = distance(source[y * width + x], background(x, y)) < 18
                }
            }
            let clear = openBackground(source, like: like, width: width, height: height)
            // The outermost ring is never part of the symbol.
            let rimWidth = Double(width) / 30
            let corner = Double(width) * 0.225
            for y in 0..<height {
                let dark = backdrop(y, height)
                for x in 0..<width {
                    let i = y * width + x
                    let back = background(x, y)
                    var pixel = source[i]
                    var amount = 1.0
                    if depth(x, y, width: width, height: height, corner: corner) < rimWidth {
                        result[i] = dark
                        continue
                    }
                    // Background-coloured parts shut inside the symbol, such as a
                    // compass needle, stay as they are.
                    if like[i] && !clear[i] {
                        result[i] = pixel
                        continue
                    }
                    // On the rim of a shape, a pixel is part symbol and part
                    // background. Separate the two, or a pale fringe is left.
                    var rim = false
                    var solid = pixel
                    var far = distance(pixel, back)
                    for ny in max(0, y - radius)...min(height - 1, y + radius) {
                        for nx in max(0, x - radius)...min(width - 1, x + radius) {
                            let n = ny * width + nx
                            if clear[n] { rim = true }
                            let away = distance(source[n], back)
                            if away > far {
                                far = away
                                solid = source[n]
                            }
                        }
                    }
                    if rim {
                        if far < 18 {
                            amount = 0
                        } else {
                            let part = projection(pixel, from: back, to: solid)
                            // A different colour altogether isn't a blend.
                            if distance(pixel, mix(back, solid, part)) < 40 {
                                amount = smooth((part - 0.08) / 0.86)
                                pixel = solid
                            }
                        }
                    }
                    // A black symbol turns light.
                    if luminance(pixel) < 0.25 && max(pixel.r, pixel.g, pixel.b) - min(pixel.r, pixel.g, pixel.b) < 45 { pixel = (232, 232, 235) }
                    result[i] = mix(dark, pixel, amount)
                }
            }
        } else {
            // Pictures have no background to separate, so they are dimmed.
            result = source.map { ($0.r * 0.68, $0.g * 0.68, $0.b * 0.68) }
        }

        for i in 0..<count {
            pixels[i * 4] = byte(result[i].r)
            pixels[i * 4 + 1] = byte(result[i].g)
            pixels[i * 4 + 2] = byte(result[i].b)
        }
    }

    /// Instagram's dark icon, its colours measured from the real one. A pale
    /// symbol on a sunset gradient is taken to be it. Rows go top to bottom.
    private static let instagram: [[Color]] = [
        [(95, 70, 242), (135, 55, 235), (160, 42, 230), (185, 38, 222), (196, 40, 215)],
        [(150, 45, 205), (180, 40, 200), (198, 40, 205), (190, 38, 212), (178, 38, 220)],
        [(215, 42, 110), (220, 45, 135), (215, 45, 150), (205, 42, 165), (195, 38, 180)],
        [(242, 112, 42), (240, 85, 55), (232, 58, 90), (225, 48, 110), (225, 45, 110)],
        [(250, 160, 50), (253, 205, 70), (248, 190, 65), (240, 105, 55), (236, 60, 60)]
    ]

    private static func instagramColours(_ amounts: [Double], field: (Int, Int) -> Color,
                                         width: Int, height: Int) -> ((Int, Int) -> Color)? {
        var left = width, right = 0, top = height, bottom = 0
        // Measured well inside the rim, so a stray speck can't stretch the gradient.
        let inset = width / 9
        for y in inset..<(height - inset) {
            for x in inset..<(width - inset) where amounts[y * width + x] > 0.5 {
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = max(bottom, y)
            }
        }
        guard right - left > width / 3, bottom - top > height / 3 else { return nil }
        // Orange at the bottom left, purple at the top right.
        let warm = field(left, bottom)
        let cool = field(right, top)
        guard warm.r > 190, warm.g > 80, warm.b < 140, cool.b > 140, cool.g < 110 else { return nil }
        return { x, y in
            let u = min(max(Double(x - left) / Double(right - left), 0), 1) * 4
            let v = min(max(Double(y - top) / Double(bottom - top), 0), 1) * 4
            let i = min(Int(u), 3), j = min(Int(v), 3)
            let upper = mix(instagram[j][i], instagram[j][i + 1], u - Double(i))
            let lower = mix(instagram[j + 1][i], instagram[j + 1][i + 1], u - Double(i))
            return mix(upper, lower, v - Double(j))
        }
    }

    /// The centred disc filled with colour that makes up the whole symbol, if there is one.
    private static func solidDisc(_ source: [Color], width: Int, height: Int)
        -> (x: Double, y: Double, radius: Double)? {
        func coloured(_ c: Color) -> Bool { saturation(c) > 0.3 && luminance(c) > 0.1 }
        let inset = max(1, width / 24)
        var left = width, right = 0, top = height, bottom = 0
        for y in inset..<(height - inset) {
            for x in inset..<(width - inset) where coloured(source[y * width + x]) {
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = max(bottom, y)
            }
        }
        let across = right - left, down = bottom - top
        guard across > width / 2, across < width * 19 / 20, abs(across - down) <= width / 32,
              abs(left + right - width + 1) <= width / 16,
              abs(top + bottom - height + 1) <= height / 16 else { return nil }
        let cx = Double(left + right) / 2, cy = Double(top + bottom) / 2
        let radius = Double(across + down) / 4

        // Colour all the way round, just inside the edge.
        var ring = 0
        for step in 0..<90 {
            let angle = Double(step) / 90 * 2 * Double.pi
            let x = Int((cx + cos(angle) * radius * 0.96).rounded())
            let y = Int((cy + sin(angle) * radius * 0.96).rounded())
            if coloured(source[y * width + x]) { ring += 1 }
        }
        guard ring >= 84 else { return nil }
        // And filled: a ring-shaped logo is mostly white in the middle.
        var total = 0, filled = 0
        for y in top...bottom {
            for x in left...right {
                let dx = Double(x) - cx, dy = Double(y) - cy
                guard dx * dx + dy * dy < radius * radius * 0.9 else { continue }
                total += 1
                if coloured(source[y * width + x]) { filled += 1 }
            }
        }
        guard filled * 100 > total * 75 else { return nil }
        return (cx, cy, radius - 0.5)
    }

    /// How far a point is inside the icon's rounded outline.
    private static func depth(_ x: Int, _ y: Int, width: Int, height: Int, corner: Double) -> Double {
        let dx = Double(min(x, width - 1 - x))
        let dy = Double(min(y, height - 1 - y))
        if dx >= corner || dy >= corner { return min(dx, dy) }
        let cx = corner - dx, cy = corner - dy
        return corner - (cx * cx + cy * cy).squareRoot()
    }

    /// Which background-coloured pixels are background: those joined to the edge,
    /// and holes ringed by black or grey, like the inside of a letter. A patch
    /// ringed by colour belongs to the symbol, as in Apple's own dark icons.
    private static func openBackground(_ source: [Color], like: [Bool], width: Int, height: Int) -> [Bool] {
        var open = [Bool](repeating: false, count: like.count)
        var seen = open
        let edge = width / 12
        for start in 0..<like.count where like[start] && !seen[start] {
            var region = [start]
            seen[start] = true
            var next = 0
            var outer = false
            var coloured = 0, plainBorder = 0
            while next < region.count {
                let i = region[next]
                next += 1
                let x = i % width, y = i / width
                if x < edge || y < edge || x >= width - edge || y >= height - edge { outer = true }
                for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]
                where nx >= 0 && ny >= 0 && nx < width && ny < height {
                    let n = ny * width + nx
                    if like[n] {
                        if !seen[n] {
                            seen[n] = true
                            region.append(n)
                        }
                    } else {
                        // Look a little past the blurred boundary.
                        let farX = min(max(x + (nx - x) * 4, 0), width - 1)
                        let farY = min(max(y + (ny - y) * 4, 0), height - 1)
                        if saturation(source[farY * width + farX]) > 0.35 && luminance(source[farY * width + farX]) > 0.12 {
                            coloured += 1
                        } else {
                            plainBorder += 1
                        }
                    }
                }
            }
            if outer || coloured <= plainBorder {
                for i in region { open[i] = true }
            }
        }
        return open
    }

    private static func backdrop(_ y: Int, _ height: Int) -> Color {
        mix((44, 44, 46), (19, 19, 21), Double(y) / Double(height - 1))
    }

    /// The background colour anywhere, including underneath a white symbol,
    /// filled in from the colour around it.
    private static func colourField(_ source: [Color], white: [Bool], width: Int, height: Int,
                                    gap: Int) -> (Int, Int) -> Color {
        let cells = 24
        var sums = [Color](repeating: (0, 0, 0), count: cells * cells)
        var counts = [Int](repeating: 0, count: cells * cells)
        for y in 0..<height {
            for x in 0..<width where !white[y * width + x] {
                // Keep clear of the symbol's blurred edge.
                let i: Int = y * width + x
                var near = false
                if x >= gap && white[i - gap] { near = true }
                if x + gap < width && white[i + gap] { near = true }
                if y >= gap && white[i - gap * width] { near = true }
                if y + gap < height && white[i + gap * width] { near = true }
                if near { continue }
                let cell = (y * cells / height) * cells + x * cells / width
                let pixel = source[y * width + x]
                sums[cell] = (sums[cell].r + pixel.r, sums[cell].g + pixel.g, sums[cell].b + pixel.b)
                counts[cell] += 1
            }
        }
        var grid = [Color?](repeating: nil, count: cells * cells)
        for i in 0..<grid.count where counts[i] > 0 {
            let n = Double(counts[i])
            let red: Double = sums[i].r / n
            let green: Double = sums[i].g / n
            let blue: Double = sums[i].b / n
            grid[i] = (red, green, blue)
        }
        for _ in 0..<cells where grid.contains(where: { $0 == nil }) {
            let old = grid
            for y in 0..<cells {
                for x in 0..<cells where old[y * cells + x] == nil {
                    var sum: Color = (0, 0, 0)
                    var n = 0.0
                    for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]
                    where nx >= 0 && ny >= 0 && nx < cells && ny < cells {
                        if let c = old[ny * cells + nx] {
                            sum = (sum.r + c.r, sum.g + c.g, sum.b + c.b)
                            n += 1
                        }
                    }
                    if n > 0 { grid[y * cells + x] = (sum.r / n, sum.g / n, sum.b / n) }
                }
            }
        }
        let filled = grid.map { $0 ?? (128, 128, 128) }
        return { x, y in
            let u = min(max(Double(x) * Double(cells) / Double(width) - 0.5, 0), Double(cells - 1))
            let v = min(max(Double(y) * Double(cells) / Double(height) - 0.5, 0), Double(cells - 1))
            let left = Int(u), top = Int(v)
            let right = min(left + 1, cells - 1), bottom = min(top + 1, cells - 1)
            return mix(mix(filled[top * cells + left], filled[top * cells + right], u - Double(left)),
                       mix(filled[bottom * cells + left], filled[bottom * cells + right], u - Double(left)),
                       v - Double(top))
        }
    }

    /// Where `p` falls on the line between two colours, from 0 to 1.
    private static func projection(_ p: Color, from a: Color, to b: Color) -> Double {
        let d: Color = (b.r - a.r, b.g - a.g, b.b - a.b)
        let length = d.r * d.r + d.g * d.g + d.b * d.b
        guard length > 1 else { return 0 }
        let dot = (p.r - a.r) * d.r + (p.g - a.g) * d.g + (p.b - a.b) * d.b
        return min(max(dot / length, 0), 1)
    }

    private static func smooth(_ t: Double) -> Double {
        let x = min(max(t, 0), 1)
        return x * x * (3 - 2 * x)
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
