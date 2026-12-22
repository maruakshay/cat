import AppKit

/// The Christmas tree, the falling snow, and the snow on the floor that Maitry walks through.
final class Winter {
    private static let groundRows = 34
    private static let skyHeight: CGFloat = 340
    private static let treeKey = "treePlace"   // 0...1 along the screen

    private let cat: CatView
    private let area: () -> NSRect
    var takesMouse = true
    var onTreeClicked: (() -> Void)?

    // Back to front: tree, flakes, Maitry and her balls, floor snow. Her paws sink in, and flakes never cover the chat.
    private(set) var tree: NSPanel?
    private(set) var sky: NSPanel?
    private(set) var ground: NSPanel?
    private let treeView = TreeView(frame: NSRect(origin: .zero, size: TreeView.size))
    private let groundView = PixelView()
    private var flakes: [Flake] = []
    private var puffs: [Puff] = []
    private var depth: [CGFloat] = []      // floor snow in cat pixels, one value for each column
    private var fullDepth: [CGFloat] = []
    private var laidOut = NSRect.zero

    private var time: CGFloat = 0, frameAge: CGFloat = 0
    private var changed = true
    private var lastPrint: CGFloat = 0
    private var wasInAir = false

    private struct Flake { let layer: CALayer; var x, y: CGFloat; let speed, sway: CGFloat }
    private struct Puff { var x, y, dx, dy: CGFloat }   // in cat pixels, from the bottom left

    init(cat: CatView, area: @escaping () -> NSRect) {
        self.cat = cat
        self.area = area
        treeView.onClick = { [weak self] in self?.onTreeClicked?() }
        treeView.onDragged = { [weak self] in self?.moveTree(to: $0) }
    }

    /// December until Twelfth Night.
    static func isSeason(_ date: Date = Date()) -> Bool {
        let day = Calendar(identifier: .gregorian).dateComponents([.month, .day], from: date)
        return day.month == 12 || (day.month == 1 && day.day! <= 6)
    }

    var isShown: Bool { tree != nil }
    var treeX: CGFloat? { tree?.frame.midX }

    // MARK: Showing and hiding

    func show() {
        guard !isShown else { return }
        func panel(_ view: NSView, level: Int, mouse: Bool) -> NSPanel {
            let panel = NSPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + level)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            if !mouse { panel.ignoresMouseEvents = true }   // left alone otherwise, so clicks pass beside the branches
            panel.contentView = view
            return panel
        }
        let flakeView = NSView()
        flakeView.wantsLayer = true
        tree = panel(treeView, level: -2, mouse: takesMouse)
        sky = panel(flakeView, level: -1, mouse: false)
        ground = panel(groundView, level: 1, mouse: false)
        layOut(area())
        for window in [tree, sky, ground] { window?.orderFrontRegardless() }
    }

    func hide() {
        for window in [tree, sky, ground] { window?.orderOut(nil) }
        tree = nil; sky = nil; ground = nil
        flakes = []
        puffs = []
        laidOut = .zero
    }

    private func layOut(_ area: NSRect) {
        guard area.width > 0, let sky, let ground else { return }
        laidOut = area
        let p = CatView.pixel, columns = Int((area.width / p).rounded(.up))
        ground.setFrame(NSRect(x: area.minX, y: area.minY, width: CGFloat(columns) * p, height: CGFloat(Self.groundRows) * p), display: true)
        sky.setFrame(NSRect(x: area.minX, y: area.minY, width: area.width, height: min(Self.skyHeight, area.height)), display: true)
        fullDepth = (0..<columns).map { let x = CGFloat($0); return 5.5 + 1.2 * sin(x / 23) + 0.9 * sin(x / 9.1 + 2) }
        depth = fullDepth
        placeTree()

        flakes.forEach { $0.layer.removeFromSuperlayer() }
        flakes = []
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let host = sky.contentView?.layer else { return }
        let pictures = [["w"], ["B"], [".B.", "BwB", ".B."]].map { sprite -> (CGImage?, CGFloat) in
            var c = PixelCanvas(width: sprite.count, height: sprite.count)
            c.stamp(sprite, at: 0, 0)
            return (c.image(), CGFloat(sprite.count))
        }
        for i in 0..<min(Int(area.width / 26), 110) {
            let (image, side) = pictures[i % 3], layer = CALayer()
            layer.contents = image
            layer.magnificationFilter = .nearest
            layer.anchorPoint = .zero
            layer.bounds = CGRect(x: 0, y: 0, width: side * p, height: side * p)
            host.addSublayer(layer)
            flakes.append(Flake(layer: layer, x: .random(in: 0...area.width), y: .random(in: 0...sky.frame.height),
                                speed: .random(in: 22...48), sway: .random(in: 0...6)))
        }
    }

    private func placeTree() {
        let place = UserDefaults.standard.object(forKey: Self.treeKey) as? Double ?? 0.2
        let room = max(laidOut.width - TreeView.size.width, 0)
        tree?.setFrameOrigin(NSPoint(x: (laidOut.minX + room * CGFloat(min(max(place, 0), 1))).rounded(), y: laidOut.minY))
    }
    private func moveTree(to x: CGFloat) {
        let room = max(laidOut.width - TreeView.size.width, 1)
        UserDefaults.standard.set(Double(min(max((x - laidOut.minX) / room, 0), 1)), forKey: Self.treeKey)
        placeTree()
    }

    // MARK: Things that happen

    /// Rocks the tree and drops snow from its branches.
    func shake() {
        guard let tree else { return }
        treeView.rock = 1
        for _ in 0..<12 {
            puffs.append(Puff(x: column(tree.frame.midX + .random(in: -50...50)), y: .random(in: 22...33), dx: .random(in: -8...8), dy: 0))
        }
    }

    /// Throws up loose snow at a point on the screen.
    func puff(at point: NSPoint, count: Int) {
        guard isShown else { return }
        let y = max((point.y - laidOut.minY) / CatView.pixel, 5)
        for _ in 0..<count where puffs.count < 160 {
            puffs.append(Puff(x: column(point.x) + .random(in: -4...4), y: y, dx: .random(in: -32...32), dy: .random(in: 14...62)))
        }
    }

    /// Flattens the snow around a point on the screen.
    func press(_ x: CGFloat, halfWidth: Int, to low: CGFloat) {
        guard !depth.isEmpty else { return }
        let middle = Int(column(x))
        for i in max(middle - halfWidth, 0)..<max(min(middle + halfWidth + 1, depth.count), max(middle - halfWidth, 0)) where depth[i] > low {
            depth[i] = low
            changed = true
        }
    }

    func snowDepth(at x: CGFloat) -> CGFloat {
        let i = Int(column(x))
        return depth.indices.contains(i) ? depth[i] : 0
    }
    private func column(_ x: CGFloat) -> CGFloat { ((x - laidOut.minX) / CatView.pixel).rounded(.down) }

    // MARK: Every frame

    func step(_ dt: CGFloat, balls: [NSPoint] = []) {
        guard isShown else { return }
        if area() != laidOut { layOut(area()) }
        time += dt
        followCat()
        for ball in balls where ball.y < laidOut.minY + 4 { press(ball.x, halfWidth: 3, to: 3) }

        for i in puffs.indices {
            puffs[i].dy -= 150 * dt
            puffs[i].x += puffs[i].dx * dt
            puffs[i].y += puffs[i].dy * dt
        }
        if !puffs.isEmpty { changed = true; puffs.removeAll { $0.y < 2 } }

        // Like Maitry herself, everything is redrawn 12 times a second.
        frameAge += dt
        guard frameAge >= 1 / 12 - 0.001 else { return }
        for i in depth.indices where depth[i] < fullDepth[i] {   // footprints fill up within a minute
            let before = Int(depth[i])
            depth[i] = min(depth[i] + 0.1 * frameAge, fullDepth[i])
            if Int(depth[i]) != before { changed = true }
        }
        fall(frameAge)
        treeView.step(frameAge)
        if changed { changed = false; drawGround() }
        frameAge = 0
    }

    private func followCat() {
        guard let frame = cat.window?.frame else { return }
        let x = frame.midX, inAir = frame.minY > laidOut.minY - 2 * CatView.pixel + 0.5
        defer { wasInAir = inAir }
        if inAir { return }
        if wasInAir {
            press(x, halfWidth: 15, to: 2)
            puff(at: NSPoint(x: x, y: laidOut.minY), count: 26)
        }
        if cat.activity.isMoving {   // single paw prints
            guard abs(x - lastPrint) > 9 * CatView.pixel else { return }
            lastPrint = x
            press(x, halfWidth: 2, to: 2)
            if cat.activity.isFast { puff(at: NSPoint(x: x + (cat.facesRight ? -24 : 24), y: laidOut.minY), count: 3) }
        } else {
            press(x, halfWidth: 11, to: 2)
        }
    }

    private func fall(_ dt: CGFloat) {
        guard let size = sky?.frame.size else { return }
        let p = CatView.pixel
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in flakes.indices {
            flakes[i].y -= flakes[i].speed * dt
            if flakes[i].y < 4 { flakes[i].y = size.height; flakes[i].x = .random(in: 0...size.width) }
            let x = flakes[i].x + sin(time * 0.9 + flakes[i].sway) * 9
            flakes[i].layer.position = CGPoint(x: (x / p).rounded() * p, y: (flakes[i].y / p).rounded() * p)
            flakes[i].layer.opacity = Float(min((size.height - flakes[i].y) / 90, 1))   // fades in at the top of the strip
        }
        CATransaction.commit()
    }

    private func drawGround() {
        let rows = Self.groundRows
        var c = PixelCanvas(width: depth.count, height: rows)
        for x in depth.indices {
            let top = Int(depth[x])
            for y in 0..<top {
                // A blue rim keeps the snow visible on white windows.
                let ink: Ink = y == top - 1 ? .paleBlue : y >= top - 3 ? .white : PixelCanvas.noise(x * 7 + y, 11) < 0.12 ? .paleBlue : .snow
                c.set(x, rows - 1 - y, ink)
            }
        }
        for (i, puff) in puffs.enumerated() { c.set(Int(puff.x), rows - 1 - Int(puff.y), i % 3 == 0 ? .paleBlue : .white) }
        groundView.image = c.image()
    }
}

/// Shows a small picture enlarged without smoothing.
class PixelView: NSView {
    var image: CGImage? { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        guard let g = NSGraphicsContext.current?.cgContext, let image else { return }
        g.interpolationQuality = .none
        g.draw(image, in: bounds)
    }
}

final class TreeView: PixelView {
    static let columns = 75, rows = 100
    static let size = NSSize(width: CGFloat(columns) * CatView.pixel, height: CGFloat(rows) * CatView.pixel)

    var onClick: (() -> Void)?
    var onDragged: ((CGFloat) -> Void)?
    /// 1 right after a push, then fades to 0.
    var rock: CGFloat = 0
    private var time: CGFloat = 0
    private var shown: [Int] = []
    private var grab: (mouse: CGFloat, window: CGFloat)?
    private var dragged = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        grab = (NSEvent.mouseLocation.x, window?.frame.minX ?? 0)
        dragged = false
    }
    override func mouseDragged(with event: NSEvent) {
        guard let grab else { return }
        let moved = NSEvent.mouseLocation.x - grab.mouse
        if abs(moved) > 4 { dragged = true }
        if dragged { onDragged?(grab.window + moved) }
    }
    override func mouseUp(with event: NSEvent) {
        if grab != nil && !dragged { onClick?() }
        grab = nil
    }

    func step(_ dt: CGFloat) {
        time += dt
        rock = rock < 0.03 ? 0 : rock * pow(0.2, dt)
        let lean = rock * sin(time * 15) * 5, twinkle = Int(time / 0.7) % 3
        let state = [Int((lean * 4).rounded()), twinkle]
        if state != shown { shown = state; image = Self.picture(lean: lean, twinkle: twinkle) }
    }

    private static let star = ["....y....", "....y....", "...yyy...", "yyyywyyyy", ".yywwwyy.", "..yyyyy..", "..yyyyy..", ".yyy.yyy.", ".y.....y."]
    private static let gift = ["..yy.yy..", "...yyy...", "rrrryrrrr", "rrrryrrrr", "yyyyyyyyy", "rrrryrrrr", "rrrryrrrr", "rrrryrrrr"]
    /// Top row, bottom row, half width at the top and at the bottom.
    private static let tiers = [(9, 32, 1, 15), (24, 50, 6, 23), (41, 70, 10, 30), (59, 88, 14, 35)]

    /// `lean` bends the tree sideways, most at the top.
    static func picture(lean: CGFloat, twinkle: Int) -> CGImage? {
        var c = PixelCanvas(width: columns, height: rows)
        let middle = columns / 2, foot = rows - 2
        func set(_ x: Int, _ y: Int, _ ink: Ink) {
            let up = CGFloat(foot - y) / CGFloat(foot)
            c.set(x + Int((lean * up * up).rounded()), y, ink)
        }
        func stamp(_ sprite: [String], _ x: Int, _ y: Int, swap: [Character: Character] = [:]) {
            for (row, text) in sprite.enumerated() {
                for (column, mark) in text.enumerated() { if let ink = Sprites.inks[swap[mark] ?? mark] { set(x + column, y + row, ink) } }
            }
        }
        for y in 84...foot { for x in -4...4 { set(middle + x, y, x < -2 ? .tan : x > 2 ? .edge : .brown) } }

        // The lowest tier first, so that each one hangs over the next.
        for (index, tier) in tiers.enumerated().reversed() {
            let (top, bottom, narrow, wide) = tier
            for y in top...bottom {
                let t = CGFloat(y - top) / CGFloat(bottom - top)
                let half = Int((CGFloat(narrow) + CGFloat(wide - narrow) * pow(t, 0.85)).rounded())
                for x in -half...half {
                    // The hem hangs in points, and curves up at the sides.
                    let curve = CGFloat(x * x) / CGFloat(wide * wide) * 5
                    let hem = CGFloat(bottom) - curve - CGFloat(abs((x + 60 + index * 2) % 8 - 4)) * 0.9
                    guard CGFloat(y) <= hem else { continue }
                    let fromHem = hem - CGFloat(y), n = PixelCanvas.noise((x + 60) * 31 + y / 2, index + 20)
                    let light = CGFloat(-x) / CGFloat(wide) * 0.25 + 0.2   // lit from the left
                    var ink: Ink = n < light ? .leaf : n > 0.72 ? .pine : .green
                    if fromHem < 1.5 { ink = x % 3 == 0 ? .paleBlue : .white } else if fromHem < 3.5 { ink = .pine }
                    if index > 0 && y < tiers[index - 1].1 + 3 { ink = .pine }   // in the shade of the tier above
                    set(middle + x, y, ink)
                }
            }
        }
        // Garlands
        for (y, half) in [(25, 9), (42, 16), (61, 22), (79, 27)] {
            for x in -half...half {
                let sag = Int((CGFloat(half * half - x * x) / CGFloat(half * half) * 4).rounded())
                set(middle + x, y + sag - 2 + x / 9, (x + 60) % 3 == 0 ? .amber : .yellow)
            }
        }
        // Lights: a third of them is bright at any time.
        for (i, light) in [(-5, 21), (6, 30), (-12, 38), (2, 37), (13, 47), (-17, 56), (-4, 54), (9, 57), (20, 66), (-23, 75), (-9, 73), (5, 75), (17, 78), (27, 83), (-15, 83)].enumerated() {
            let bright = i % 3 == twinkle
            for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] { set(middle + light.0 + dx, light.1 + dy, bright ? .paleYellow : .amber) }
            if bright { for (dx, dy) in [(-1, 0), (2, 1), (1, -1), (0, 2)] { set(middle + light.0 + dx, light.1 + dy, .yellow) } }
        }
        let ball = [".yy.", "rwrr", "rrrr", "rrrr", ".rr."]
        for (i, spot) in [(0, 27), (-9, 45), (7, 49), (-14, 65), (1, 64), (14, 69), (-20, 81), (-2, 82), (11, 83), (22, 77)].enumerated() {
            stamp(ball, middle + spot.0 - 1, spot.1, swap: i % 3 == 1 ? ["r": "b"] : i % 3 == 2 ? ["r": "O"] : [:])
        }
        stamp(star, middle - 4, 1, swap: twinkle == 1 ? ["w": "y"] : [:])
        // The gifts stand still while the tree rocks.
        c.stamp(gift, at: middle - 25, foot - 11)
        c.stamp(gift.map { $0.replacingOccurrences(of: "r", with: "b").replacingOccurrences(of: "y", with: "w") }, at: middle + 14, foot - 11)
        c.outline()
        return c.image()
    }
}
