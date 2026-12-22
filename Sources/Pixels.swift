import CoreGraphics

/// The whole palette.
enum Ink: UInt8, CaseIterable {
    case clear, outline, edge, fur, light, dark, black, earPink, yellow, paleYellow, amber, white, nose, line, mouth, tongue, whisker, heart, blue, paleBlue, brown, tan, pine, green, leaf, snow, shadow

    var rgba: (UInt8, UInt8, UInt8, UInt8) {
        func hex(_ v: Int) -> (UInt8, UInt8, UInt8, UInt8) { (UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255), 255) }
        switch self {
        case .clear: return (0, 0, 0, 0)
        case .outline: return hex(0x4b4b63)   // light enough to show the cat on dark wallpaper
        case .edge: return hex(0x0a0a10)
        case .fur: return hex(0x1a1a23)
        case .light: return hex(0x313142)
        case .dark: return hex(0x111118)
        case .black: return hex(0x050508)
        case .earPink: return hex(0x7a4656)
        case .yellow: return hex(0xffd21f)
        case .paleYellow: return hex(0xfff08a)
        case .amber: return hex(0xf09c00)
        case .white: return hex(0xffffff)
        case .nose: return hex(0xc27585)
        case .line: return hex(0x9a9ab4)
        case .mouth: return hex(0x5a1022)
        case .tongue: return hex(0xf58a9c)
        case .whisker: return hex(0xb4b4cc)
        case .heart: return hex(0xff5470)
        case .blue: return hex(0x2f7fc4)
        case .paleBlue: return hex(0x8fd0f5)
        case .brown: return hex(0xb5651d)
        case .tan: return hex(0xe8a65a)
        case .pine: return hex(0x0f4a32)
        case .green: return hex(0x1b7045)
        case .leaf: return hex(0x3a9a55)
        case .snow: return hex(0xdcebf7)
        case .shadow: return (0, 0, 0, 70)
        }
    }
}

struct PixelCanvas {
    static let width = 65, height = 62
    typealias Mask = (Int, Int) -> Bool

    let width: Int, height: Int
    private var cells: [Ink]
    init(width: Int = Self.width, height: Int = Self.height) {
        self.width = width
        self.height = height
        cells = [Ink](repeating: .clear, count: width * height)
    }
    var offsetY = 0
    /// Slides columns up or down around `origin`, which reads as a tilt.
    var shear: (origin: Int, slope: CGFloat)?

    mutating func set(_ x: Int, _ y: Int, _ ink: Ink) {
        var y = y + offsetY
        if let shear { y += Int((CGFloat(x - shear.origin) * shear.slope).rounded()) }
        guard (0..<width).contains(x), (0..<height).contains(y) else { return }
        cells[y * width + x] = ink
    }
    private func get(_ x: Int, _ y: Int) -> Ink {
        (0..<width).contains(x) && (0..<height).contains(y) ? cells[y * width + x] : .clear
    }

    /// Stable pseudo-random value in 0..<1, so the fur does not flicker.
    static func noise(_ i: Int, _ seed: Int) -> CGFloat {
        let x = sin(CGFloat(i) * 12.9898 + CGFloat(seed) * 78.233) * 43758.5453
        return x - x.rounded(.down)
    }

    // MARK: Shapes

    static func ellipse(_ c: CGPoint, _ rx: CGFloat, _ ry: CGFloat, taper: CGFloat = 0, ragged: CGFloat = 0) -> Mask {
        { x, y in
            let dy = (CGFloat(y) - c.y) / ry
            let dx = (CGFloat(x) - c.x) / (rx * (1 - taper * max(0, -dy)))
            var limit: CGFloat = 1
            if ragged > 0 { limit += (noise(Int((atan2(dy, dx) + 4) * 7), 3) - 0.4) * ragged }
            return dx * dx + dy * dy <= limit
        }
    }
    static func box(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> Mask {
        { x, y in x >= x0 && x <= x1 && y >= y0 && y <= y1 }
    }
    /// A thick line through the points.
    static func stroke(_ points: [CGPoint], radius: CGFloat) -> Mask {
        { x, y in
            for (a, b) in zip(points, points.dropFirst()) {
                let vx = b.x - a.x, vy = b.y - a.y, px = CGFloat(x) - a.x, py = CGFloat(y) - a.y
                let t = min(max((px * vx + py * vy) / max(vx * vx + vy * vy, 0.0001), 0), 1)
                let dx = px - vx * t, dy = py - vy * t
                if dx * dx + dy * dy <= radius * radius { return true }
            }
            return false
        }
    }

    /// Fills a shape with fur: a dark edge, light tufts near the top and darker tufts near the bottom.
    mutating func fur(_ mask: Mask, seed: Int, dark: Bool = false) {
        var inside = [Bool](repeating: false, count: width * height)
        var minX = width, top = height, bottom = 0
        for y in 0..<height { for x in 0..<width where mask(x, y) {
            inside[y * width + x] = true
            minX = min(minX, x); top = min(top, y); bottom = max(bottom, y)
        } }
        func has(_ x: Int, _ y: Int) -> Bool {
            (0..<width).contains(x) && (0..<height).contains(y) && inside[y * width + x]
        }
        guard top <= bottom else { return }
        for y in top...bottom { for x in minX..<width where has(x, y) {
            if !has(x - 1, y) || !has(x + 1, y) || !has(x, y - 1) || !has(x, y + 1) { set(x, y, .edge); continue }
            let depth = CGFloat(y - top) / CGFloat(max(bottom - top, 1))
            // Tufts are two pixels tall, so they read as strands.
            let n = Self.noise((x - minX) * 31 + (y - top + (x - minX) % 2) / 2, seed)
            set(x, y, dark ? .dark : n < 0.24 * (1 - depth) ? .light : n > 1 - 0.3 * depth ? .dark : .fur)
        } }
    }

    mutating func paw(_ x: Int, _ y: Int, width: Int, dark: Bool = false) {
        for dy in 0..<3 { for dx in 0..<width {
            let corner = (dx == 0 || dx == width - 1) && dy != 1
            if !corner { set(x + dx, y + dy, dark ? .fur : .light) }
        } }
        if !dark { set(x + width / 3, y + 2, .edge); set(x + width - 1 - width / 3, y + 2, .edge) }
    }

    // MARK: Sprites

    /// `mirrored` adds the right half of a sprite that stores only its left half and middle column.
    mutating func stamp(_ sprite: [String], at x: Int, _ y: Int, mirrored: Bool = false, flipped: Bool = false) {
        for (row, text) in sprite.enumerated() {
            let count = text.count
            for (column, mark) in text.enumerated() {
                guard let ink = Sprites.inks[mark] else { continue }
                set(x + (flipped ? count - 1 - column : column), y + row, ink)
                if mirrored { set(x + 2 * (count - 1) - column, y + row, ink) }
            }
        }
    }

    /// A small floating sprite with a black outline.
    mutating func badge(_ sprite: [String], at x: Int, _ y: Int) {
        for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
            for (row, text) in sprite.enumerated() {
                for (column, mark) in text.enumerated() where Sprites.inks[mark] != nil { set(x + column + dx, y + row + dy, .edge) }
            }
        }
        stamp(sprite, at: x, y)
    }

    // MARK: Finishing

    /// Surrounds everything drawn so far with a one-pixel outline.
    mutating func outline() {
        let before = self
        for y in 0..<height { for x in 0..<width where before.get(x, y) == .clear {
            if before.get(x - 1, y) != .clear || before.get(x + 1, y) != .clear || before.get(x, y - 1) != .clear || before.get(x, y + 1) != .clear {
                cells[y * width + x] = .outline
            }
        } }
    }
    mutating func mirror() {
        for y in 0..<height { cells[y * width..<(y + 1) * width].reverse() }
    }
    mutating func shadow(from x0: Int, to x1: Int) {
        for x in x0...x1 {
            if get(x, 59) == .clear { set(x, 59, .shadow) }
            if x > x0 + 2, x < x1 - 2, get(x, 60) == .clear { set(x, 60, .shadow) }
        }
    }

    func image() -> CGImage? {
        var bytes = [UInt8]()
        bytes.reserveCapacity(cells.count * 4)
        for cell in cells {
            let c = cell.rgba
            bytes += [c.0, c.1, c.2, c.3]   // the only see-through ink is black, so this is already premultiplied
        }
        guard let data = CFDataCreate(nil, bytes, bytes.count), let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

enum Sprites {
    static let inks: [Character: Ink] = ["e": .edge, "f": .fur, "h": .light, "d": .dark, "p": .earPink, "y": .yellow, "r": .heart, "w": .white,
                                            "b": .blue, "B": .paleBlue, "k": .black, "o": .brown, "O": .tan, "l": .line]

    /// Left half and middle column.
    static let head = [
        ".......eeeeee",
        ".....eehhfhhf",
        "....efhhfhffh",
        "...efhffffhff",
        "..efhffffffff",
        ".efffffffffff",
        "effffffffffff",
        "effffffffffff",
        "effffffffffff",
        "effffffffffff",
        "effffffffffff",
        "effffffffffff",
        "edfffffffffff",
        "eedffffffffff",
        ".eedfffffffff",
        "...eedfffffff",
        ".....eeeddfdd",
        "........eeeee"]
    static let ear = [
        "..e....",
        ".efe...",
        ".effe..",
        ".efpfe.",
        ".efppfe",
        ".efppff",
        ".efpfff",
        "..fffff"]
    static let smallZ = ["yyyy", "..y.", ".y..", "yyyy"]
    static let bigZ = ["yyyyy", "...y.", "..y..", ".y...", "yyyyy"]
    static let heart = [".r.r.", "rwrrr", "rrrrr", ".rrr.", "..r.."]
    static let dots = [["yy", "yy"], [".y.", "yyy", ".y."], [".yy.", "yyyy", "yyyy", ".yy."]]
}
