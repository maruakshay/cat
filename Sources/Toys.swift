import AppKit

enum Treat: String, CaseIterable, Equatable {
    case fish, chicken, milk

    var sprite: [String] {
        switch self {
        case .fish: return ["...bbbbb....b", ".bbBBBBBb..bb", "bBkBBBBBBbbBb", "bBBBBBbBBBBBb", ".bbBBBBBb..bb", "...bbbbb....b"]
        case .chicken: return ["..oooo.......", ".oOOOoo......", "oOOOoooo.....", "oOooooooo..w.", "ooooooooowwww", ".oooooooo.wwl", "..ooooo...ww."]
        case .milk: return ["..wwwwwwwwww..", ".rwwwwwwwwwwr.", "rrrrrrrrrrrrrr", ".rrhrrrrrrrrr.", "..rrrrrrrrrr.."]
        }
    }
}

/// A treat, the yarn ball or the laser dot, in its own small window so that it can be picked up and thrown.
final class ToyPanel: NSPanel {
    enum Kind: Equatable {
        case treat(Treat), yarn, laser, snowball, bauble
        var isBall: Bool { self == .yarn || self == .snowball || self == .bauble }
    }
    static let columns = 20, rows = 14
    static let size = NSSize(width: CGFloat(columns) * CatView.pixel, height: CGFloat(rows) * CatView.pixel)

    let kind: Kind
    var velocity = CGVector.zero
    var bites = 0 { didSet { redraw() } }
    var eatenFromRight = true
    var bats = 0
    var turn = 0 { didSet { if turn != oldValue { redraw() } } }
    /// The exact middle of the bottom edge. The window itself moves in whole points.
    var spot: NSPoint { didSet { setFrameOrigin(NSPoint(x: (spot.x - Self.size.width / 2).rounded(), y: spot.y.rounded())) } }
    var isHeld: Bool { view.grab != nil }
    var onThrown: (() -> Void)?

    private let view = ToyView(frame: NSRect(origin: .zero, size: ToyPanel.size))

    init(_ kind: Kind, at spot: NSPoint, takesMouse: Bool) {
        self.kind = kind
        self.spot = spot
        super.init(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        // Balls sink into the snow. Treats and the dot are too flat for that, so they go in front of it.
        level = kind.isBall ? .statusBar : NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        ignoresMouseEvents = !takesMouse || kind == .laser
        view.toy = self
        contentView = view
        redraw()
        setFrameOrigin(NSPoint(x: (spot.x - Self.size.width / 2).rounded(), y: spot.y.rounded()))
        orderFrontRegardless()
    }

    private func redraw() {
        var c = PixelCanvas()
        let bottom = Self.rows - 2, middle = Self.columns / 2
        switch kind {
        case .treat(let treat):
            let sprite = treat.sprite, width = sprite[0].count
            c.stamp(sprite.map { row in
                String(row.enumerated().map { column, mark -> Character in
                    let fromMouth = eatenFromRight ? width - 1 - column : column
                    let gone = CGFloat(fromMouth) < CGFloat(width * bites) / 4
                    if treat == .milk { return mark == "w" && gone ? "l" : mark }
                    // Uneven edge, so it looks bitten
                    return gone && !(fromMouth == width * bites / 4 && column % 2 == 0) ? "." : mark
                })
            }, at: middle - width / 2, bottom - sprite.count + 1)
        case .yarn:
            for dy in -5...5 { for dx in -5...5 where dx * dx + dy * dy <= 28 {
                c.set(middle + dx, bottom - 5 + dy, ((dx + dy + turn) % 4 + 4) % 4 == 0 ? .paleYellow : .amber)
            } }
        case .snowball:
            for dy in -5...5 { for dx in -5...5 where dx * dx + dy * dy <= 28 {
                let speck = ((dx * 3 + dy * 5 + turn) % 11 + 11) % 11 == 0
                c.set(middle + dx, bottom - 5 + dy, speck ? .paleBlue : dx + dy > 3 ? .snow : .white)
            } }
        case .bauble:
            for dy in -4...4 { for dx in -4...4 where dx * dx + dy * dy <= 19 {
                let stripe = ((dx + turn) % 6 + 6) % 6 == 0
                c.set(middle + dx, bottom - 4 + dy, dx < 0 && dy < -1 && dx + dy > -5 ? .white : stripe ? .yellow : .heart)
            } }
            for dx in -1...1 { c.set(middle + dx, bottom - 9, .amber) }
        case .laser:
            for dy in -2...2 { for dx in -2...2 where abs(dx) + abs(dy) < 4 {
                c.set(middle + dx, bottom - 2 + dy, abs(dx) + abs(dy) < 2 ? .white : .heart)
            } }
        }
        if kind != .laser { c.outline() }
        view.image = c.image()?.cropping(to: CGRect(x: 0, y: 0, width: Self.columns, height: Self.rows))
        view.needsDisplay = true
    }
}

private final class ToyView: NSView {
    weak var toy: ToyPanel?
    var image: CGImage?
    private(set) var grab: (mouse: NSPoint, spot: NSPoint)?
    private var trail: [(time: TimeInterval, mouse: NSPoint)] = []

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func draw(_ dirtyRect: NSRect) {
        guard let g = NSGraphicsContext.current?.cgContext, let image else { return }
        g.interpolationQuality = .none
        g.draw(image, in: bounds)
    }
    override func mouseDown(with event: NSEvent) {
        guard let toy else { return }
        grab = (NSEvent.mouseLocation, toy.spot)
        trail = []
        toy.velocity = .zero
    }
    override func mouseDragged(with event: NSEvent) {
        guard let toy, let grab else { return }
        let mouse = NSEvent.mouseLocation
        toy.spot = NSPoint(x: grab.spot.x + mouse.x - grab.mouse.x, y: grab.spot.y + mouse.y - grab.mouse.y)
        trail = (trail + [(event.timestamp, mouse)]).suffix(6)
    }
    override func mouseUp(with event: NSEvent) {
        guard let toy, grab != nil else { return }
        grab = nil
        // The speed of the last moment of the drag becomes the throw.
        let recent = trail.filter { event.timestamp - $0.time < 0.12 }
        if let first = recent.first, let last = recent.last, last.time > first.time {
            let time = CGFloat(last.time - first.time)
            func limit(_ v: CGFloat) -> CGFloat { min(max(v, -1500), 1500) }
            toy.velocity = CGVector(dx: limit((last.mouse.x - first.mouse.x) / time), dy: limit((last.mouse.y - first.mouse.y) / time))
        }
        toy.onThrown?()
    }
}

/// Moves the treats and toys, and tells Maitry how to go after them.
final class ToyBox {
    private let cat: CatView
    private let roamer: Roamer
    private(set) var treats: [ToyPanel] = []
    private(set) var toy: ToyPanel?
    var takesMouse = true
    var pointer: () -> NSPoint = { NSEvent.mouseLocation }
    private(set) var eaten = 0, catches = 0

    private var playLeft: CGFloat = 0     // seconds until she has had enough
    private var pause: CGFloat = 0        // she waits this long before her next move
    private var eating: CGFloat?          // seconds since the first bite
    private var stalking: CGFloat?
    private var leaping = false
    private var visiting = false          // on her way to the Christmas tree
    var winter: Winter?

    init(cat: CatView, roamer: Roamer) {
        self.cat = cat
        self.roamer = roamer
    }

    var isPlaying: Bool { toy != nil }
    var isBusy: Bool { toy != nil || !treats.isEmpty || visiting }
    private var ground: CGFloat { roamer.area.minY + CatView.pixel / 2 - CatView.pixel }

    // MARK: From the user

    func give(_ treat: Treat) {
        guard treats.count < 8 else { return }
        treats.append(ToyPanel(.treat(treat), at: dropPoint(), takesMouse: takesMouse))
        cat.onSound?(.chirp)
    }

    func play(_ kind: ToyPanel.Kind, from place: NSPoint? = nil, seconds: CGFloat = 45) {
        stop()
        let start = kind == .laser ? NSPoint(x: pointer().x, y: ground) : place ?? dropPoint()
        let panel = ToyPanel(kind, at: start, takesMouse: takesMouse)
        panel.velocity.dx = .random(in: -200...200)
        panel.onThrown = { [weak self] in self?.playLeft = 45; self?.pause = 0 }
        toy = panel
        playLeft = kind == .laser ? 30 : seconds
        pause = 0.4
        cat.onSound?(.chirp)
    }

    func stop() {
        toy?.orderOut(nil)
        toy = nil
        stalking = nil
        leaping = false
        visiting = false
    }

    /// She runs to the Christmas tree and jumps at it.
    func visitTree() {
        guard winter?.isShown == true else { return }
        stop()
        visiting = true
        cat.activity = .idle
    }

    /// Rocks the tree, so that a bauble falls out for her to chase.
    func shakeTree() {
        guard let winter, let x = winter.treeX else { return }
        winter.shake()
        play(.bauble, from: NSPoint(x: x, y: ground + 90), seconds: 20)
        toy?.velocity.dx = (x > roamer.area.midX ? -1 : 1) * .random(in: 120...260)
    }

    /// The snowball falls apart, and a new one drops while the game lasts.
    private func burst(_ ball: ToyPanel) {
        winter?.puff(at: NSPoint(x: ball.spot.x, y: ball.spot.y + 10), count: 34)
        cat.onSound?(.crunch)
        play(.snowball, seconds: playLeft)
    }

    /// Somewhere to run to, but not next to her.
    private func dropPoint() -> NSPoint {
        let area = roamer.area, x = cat.window?.frame.midX ?? area.midX
        let far = CGFloat.random(in: 180...420)
        let right = x + far < area.maxX - 40, left = x - far > area.minX + 40
        return NSPoint(x: right && (!left || Bool.random()) ? x + far : left ? x - far : area.midX, y: area.minY + 300)
    }

    // MARK: Physics

    func step(_ dt: CGFloat) {
        var broken: ToyPanel?
        for thing in treats + [toy].compactMap({ $0 }) where !thing.isHeld {
            let area = roamer.area
            let low = area.minX + 24, high = max(area.minX + 24, area.maxX - 24)
            if thing.kind == .laser { thing.spot = NSPoint(x: min(max(pointer().x, low), high), y: ground); continue }
            guard thing.spot.y > ground || thing.velocity != .zero || thing.spot.x < low || thing.spot.x > high else { continue }
            let bouncy: CGFloat = thing.kind == .snowball ? 0.4 : thing.kind.isBall ? 0.6 : 0.25
            var spot = thing.spot, v = thing.velocity
            v.dy -= 1500 * dt
            spot.x += v.dx * dt
            spot.y += v.dy * dt
            if spot.x < low || spot.x > high { spot.x = min(max(spot.x, low), high); v.dx *= -bouncy }
            if spot.y <= ground {
                if thing.kind == .snowball && v.dy < -1100 { broken = thing }   // thrown down hard
                spot.y = ground
                if v.dy < -160 { cat.onSound?(thing.kind.isBall ? .yarn : .step) }
                v.dy = v.dy < -120 ? -v.dy * bouncy : 0
                v.dx *= thing.kind.isBall ? pow(0.45, dt) : pow(0.001, dt)
                if abs(v.dx) < 8 { v.dx = 0 }
            }
            thing.velocity = v
            thing.spot = spot
            if thing.kind.isBall { thing.turn = Int((spot.x / 6).rounded()) }
        }
        if let broken { burst(broken) }
    }

    // MARK: Maitry

    /// One moment of eating or playing. Returns false when there is nothing to do.
    func direct(_ dt: CGFloat) -> Bool {
        if roamer.isInAir {
            if visiting, leaping, let x = winter?.treeX, let frame = cat.window?.frame, abs(frame.midX - x) < 50 { shakeTree() }
            return isBusy
        }
        if leaping { leaping = false; landed() }
        if pause > 0 { pause -= dt; if cat.activity.isMoving { cat.activity = .idle }; return true }
        if let treat = treats.first { eat(treat, dt); return true }
        if visiting { goToTree(dt); return true }
        guard let toy else { return false }

        playLeft -= dt
        if playLeft <= 0 && !toy.isHeld {
            stop()
            cat.activity = .idle
            cat.mood = .love
            cat.clearMood(after: 5)
            pause = 3
            return true
        }
        if let time = stalking {   // low and wiggling, then she leaps
            stalking = time + dt
            cat.activity = .stalking
            guard time > 0.7 else { return true }
            stalking = nil
            leaping = true
            cat.activity = .running
            roamer.leap(to: roamer.place(toReach: toy.spot.x), height: toy.spot.y - ground)
            return true
        }
        let place = roamer.place(toReach: toy.spot.x)
        let distance = abs(place - (cat.window?.frame.minX ?? place))
        if distance > 90 { roamer.run(to: place, dt) }
        else if toy.kind == .laser || toy.spot.y > ground + 30 || Int.random(in: 0..<3) == 0 { stalking = 0 }
        else if roamer.run(to: place, dt) { bat(toy) }
        return true
    }

    private func goToTree(_ dt: CGFloat) {
        guard let x = winter?.treeX else { visiting = false; stalking = nil; return }
        let place = roamer.place(toReach: x)
        if let time = stalking {
            stalking = time + dt
            cat.activity = .stalking
            guard time > 0.8 else { return }
            stalking = nil
            leaping = true
            cat.activity = .running
            roamer.leap(to: place, height: 80)
        } else if abs(place - (cat.window?.frame.minX ?? place)) > 90 {
            roamer.run(to: place, dt)
        } else { stalking = 0 }
    }

    private func landed() {
        if visiting { shakeTree(); return }
        guard let toy, let frame = cat.window?.frame else { return }
        let near = abs(toy.spot.x - frame.midX) < frame.width / 2 + 20 && toy.spot.y < frame.maxY
        guard near, !toy.isHeld else { pause = 0.5; return }
        if toy.kind == .laser { catches += 1; pause = .random(in: 0.5...1.2); cat.activity = .idle } else { bat(toy) }
    }

    private func bat(_ toy: ToyPanel) {
        guard !toy.isHeld else { cat.activity = .idle; pause = 0.4; return }
        catches += 1
        toy.bats += 1
        if toy.kind == .snowball && toy.bats >= 3 {
            cat.bounce()
            cat.activity = .idle
            burst(toy)
            pause = 0.8
            return
        }
        let middle = roamer.area.midX
        // Mostly the way she faces, but back to the middle when it is near an edge.
        var way: CGFloat = cat.facesRight ? 1 : -1
        if abs(toy.spot.x - middle) > roamer.area.width / 2 - 140 { way = toy.spot.x > middle ? -1 : 1 }
        toy.velocity = CGVector(dx: way * .random(in: 220...480), dy: .random(in: 180...430))
        cat.bounce()
        cat.onSound?(.yarn)
        cat.activity = .idle
        pause = 0.45
    }

    private func eat(_ treat: ToyPanel, _ dt: CGFloat) {
        if let time = eating {
            guard !treat.isHeld, abs(treat.spot.x - roamer.mouthX) < 16 else {   // taken away: go after it
                eating = nil
                cat.activity = .idle
                return
            }
            cat.activity = .eating
            eating = time + dt
            let bites = min(Int(time / 0.6), 4)
            if bites > treat.bites { treat.bites = bites; cat.onSound?(.crunch) }
            guard time > 2.7 else { return }
            eating = nil
            treat.orderOut(nil)
            treats.removeFirst()
            eaten += 1
            cat.activity = .idle
            cat.mood = .love
            cat.clearMood(after: 6)
            cat.bounce()
            pause = treats.isEmpty ? 2.5 : 0.8
            return
        }
        let there = roamer.run(to: roamer.place(toReach: treat.spot.x), dt)
        guard there else { return }
        if treat.isHeld || treat.spot.y > ground + 1 { cat.activity = .listening; return }   // sits and waits for it
        treat.eatenFromRight = !cat.facesRight
        eating = 0
    }
}
