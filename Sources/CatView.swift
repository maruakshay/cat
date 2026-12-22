import AppKit

enum Mood: String {
    case neutral, happy, love, curious, surprised, sad, sleepy
}

enum Activity {
    case asleep, idle, listening, thinking, talking
    case walking, chasing, grooming
    case running, stalking, eating

    var isMoving: Bool { self == .walking || isFast }
    var isFast: Bool { self == .chasing || self == .running }
    var isOnFourLegs: Bool { isMoving || self == .stalking || self == .eating }
}

/// Animates the cat and draws it as pixel art on a small canvas, enlarged without smoothing.
final class CatView: NSView {
    static let pixel: CGFloat = 2   // one cat pixel, in points: change this to resize the cat
    static let size = NSSize(width: 65 * pixel, height: 62 * pixel)

    var activity: Activity = .asleep {
        didSet {
            guard oldValue != activity else { return }
            if oldValue == .asleep { wokeAt = time; hasYawned = false; onSound?(.chirp) }
            if activity == .talking { onSound?(.chirp) }
            if activity == .asleep { mood = .neutral }
        }
    }
    var mood: Mood = .neutral {
        didSet {
            moodAt = time
            moodEnds = nil
            if mood != oldValue, mood == .happy || mood == .love { onSound?(.purr) }
        }
    }
    var onClick: (() -> Void)?
    var onMoved: (() -> Void)?
    var onPetted: (() -> Void)?
    /// Called every frame, so the roamer can move the window in step with the legs.
    var onStep: ((CGFloat) -> Void)?
    var onSound: ((Sound) -> Void)?
    /// Only asks how long ago any key was pressed, never which key, so it needs no permission.
    var isUserTyping: () -> Bool = { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) < 0.9 }
    var facesRight = false
    var isHeldByMouse: Bool { dragStart != nil }
    var menuProvider: (() -> NSMenu)?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Animated state

    private struct Spring {
        var value: CGFloat, velocity: CGFloat = 0
        mutating func step(to target: CGFloat, stiffness: CGFloat, damping: CGFloat, dt: CGFloat) {
            velocity += ((target - value) * stiffness - velocity * damping) * dt
            value += velocity * dt
        }
    }

    private var time: CGFloat = 0
    private var wokeAt: CGFloat = -100
    private var hasYawned = true
    private var moodAt: CGFloat = -100
    private var wake = Spring(value: 0)       // 0 = curled up, 1 = sitting
    private var squash = Spring(value: 0)     // click bounce
    private var stride = Spring(value: 0)     // 0 = sitting, 1 = on four legs
    private var headDown = Spring(value: 0)   // 1 = nose at the floor
    private var moodEnds: CGFloat?
    private var gait: CGFloat = 0
    private var groom: CGFloat = 0
    private var eyeOpen: CGFloat = 0
    private var happyEyes: CGFloat = 0
    private var pupil: CGFloat = 0.5
    private var mouth: CGFloat = 0
    private var earDroop: CGFloat = 1
    private var tilt: CGFloat = 0
    private var look = CGPoint.zero
    private var tailPhase: CGFloat = 0
    private var rollPhase: CGFloat = 0
    private var nextBlink: CGFloat = 2
    private var nextTwitch: CGFloat = 3
    private var timer: Timer?

    func start() {
        schedule(fps: 30)
    }

    private var fps: Double = 0
    private func schedule(fps: Double) {
        guard fps != self.fps else { return }
        self.fps = fps
        timer?.invalidate()
        let timer = Timer(timeInterval: 1 / fps, repeats: true) { [weak self] _ in
            guard let self else { return }
            let dt = CGFloat(1 / self.fps)
            self.step(dt)
            self.onStep?(dt)
            // Poses change 12 times a second, like a hand-drawn sprite sheet.
            self.frameAge += dt
            if self.picture == nil || self.frameAge >= 1 / 12 - 0.001 {
                self.frameAge = 0
                self.picture = self.renderFrame()
                self.needsDisplay = true
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func step(_ dt: CGFloat) {
        time += dt
        if let end = moodEnds, time > end { mood = .neutral }
        let asleep = activity == .asleep
        let sinceWake = time - wokeAt

        // Substeps keep the springs stable at low frame rates.
        for _ in 0..<4 {
            wake.step(to: asleep ? 0 : 1, stiffness: asleep ? 18 : 70, damping: asleep ? 8 : 9, dt: dt / 4)
            stride.step(to: activity.isOnFourLegs ? 1 : 0, stiffness: 90, damping: 15, dt: dt / 4)
            headDown.step(to: activity == .eating ? 1 : activity == .stalking ? 0.6 : 0, stiffness: 120, damping: 18, dt: dt / 4)
            squash.step(to: 0, stiffness: 260, damping: 11, dt: dt / 4)
        }
        func ease(_ v: inout CGFloat, _ target: CGFloat, _ rate: CGFloat) {
            v += (target - v) * min(1, rate * dt)
        }

        let oldGait = gait
        if activity.isMoving { gait += (activity == .running ? 17 : activity == .chasing ? 9.5 : 5) * dt }
        if activity.isMoving {
            if Int(gait / .pi) != Int(oldGait / .pi) { onSound?(.step) }
            if activity == .chasing, Int(gait / (2 * .pi)) != Int(oldGait / (2 * .pi)) { onSound?(.yarn) }
        }
        ease(&groom, activity == .grooming ? 1 : 0, 6)

        // Rolls her eyes while the user types.
        let rolling = !asleep && !activity.isFast && activity != .stalking && activity != .eating && activity != .grooming && activity != .thinking && isUserTyping()
        rollPhase = rolling ? rollPhase + dt * 6.5 : 0

        // A yawn shortly after waking, unless the cat is already busy.
        let yawning = (activity == .idle || activity == .listening) && sinceWake > 0.8 && sinceWake < 1.9
        if yawning && !hasYawned { hasYawned = true; onSound?(.yawn) }
        let yawn = yawning ? sin((sinceWake - 0.8) / 1.1 * .pi) : 0

        if time > nextBlink + 0.13 { nextBlink = time + .random(in: 1.8...5) }
        if time > nextTwitch + 0.35 { nextTwitch = time + .random(in: 2.5...7) }
        let blinking = time > nextBlink

        var open: CGFloat = asleep ? 0 : 1
        if !asleep {
            if mood == .sleepy { open = 0.45 }
            if mood == .surprised { open = 1.12 }
            if activity == .thinking { open = 0.8 }
            if activity == .eating { open = 0.45 }
            if yawn > 0.2 || activity == .grooming { open = 0.12 }
            if rolling { open = 1 } else if blinking { open = 0 }
        }
        ease(&eyeOpen, open, blinking && !rolling ? 40 : 16)
        let smiling = (mood == .happy || mood == .love) && !asleep && !isHunting && activity != .thinking
        // Smile in waves, so the yellow eyes are still visible most of the time.
        let smileNow = smiling && !rolling && (time - moodAt).truncatingRemainder(dividingBy: 5) < 2.2
        ease(&happyEyes, smileNow ? 1 : 0, 12)

        let talk = activity == .talking ? 0.25 + 0.4 * abs(sin(time * 9)) * (0.6 + 0.4 * sin(time * 3.7)) : 0
        let lick = groom > 0.8 ? 0.3 * max(0, sin(time * 7)) : 0
        let chew = activity == .eating ? 0.75 * max(0, sin(time * 10.5)) : 0
        ease(&mouth, max(talk, yawn, lick, chew), 20)

        var pupilTarget: CGFloat = 0.5
        switch mood {
        case .surprised, .love, .curious: pupilTarget = 0.95
        case .happy: pupilTarget = 0.75
        default: break
        }
        if activity == .stalking || activity == .running { pupilTarget = 1 }   // big hunting eyes
        if activity == .listening { pupilTarget = max(pupilTarget, 0.75) }
        if rolling { pupilTarget = 0.75 }
        ease(&pupil, pupilTarget, rolling ? 14 : 5)

        ease(&earDroop, asleep ? 0.55 : mood == .sad ? 1 : mood == .sleepy ? 0.5 : 0, 7)
        let tiltTarget: CGFloat = activity == .thinking ? 0.16 + 0.04 * sin(time * 2)
            : mood == .curious ? -0.17 : 0.03 * sin(time * 0.7)
        ease(&tilt, asleep ? 0 : tiltTarget, 5)

        var lookTarget = CGPoint.zero
        if rolling {   // up first, then around
            lookTarget = CGPoint(x: sin(rollPhase) * 1.6, y: -cos(rollPhase) * 1.7)
        } else if activity == .thinking {
            lookTarget = CGPoint(x: 0.7, y: -0.9)
        } else if activity.isFast || activity == .stalking || activity == .eating {
            lookTarget = CGPoint(x: -0.7, y: 1)
        } else if let window {
            // Eyes follow the mouse pointer.
            let mouse = NSEvent.mouseLocation
            let dx = mouse.x - window.frame.midX
            let dy = (window.frame.minY + 37 * Self.pixel) - mouse.y
            let length = max(hypot(dx, dy), 1)
            let strength = min(length / 220, 1)
            lookTarget = CGPoint(x: dx / length * strength * (facesRight ? -1 : 1), y: dy / length * strength)
        }
        ease(&look.x, lookTarget.x, rolling ? 28 : 8)
        ease(&look.y, lookTarget.y, rolling ? 28 : 8)

        let speed: CGFloat = asleep ? 0.5 : activity == .stalking ? 11 : activity == .thinking ? 5 : (mood == .happy || mood == .love) ? 4 : 1.7
        tailPhase += speed * dt

        if timer != nil { schedule(fps: asleep && abs(wake.velocity) < 0.01 ? 12 : 30) }
    }

    func bounce() { squash.velocity = 2.6 }
    func clearMood(after seconds: CGFloat) { moodEnds = time + seconds }

    // MARK: Drawing

    private var frameAge: CGFloat = 0
    private var picture: CGImage?

    override func draw(_ dirtyRect: NSRect) {
        guard let g = NSGraphicsContext.current?.cgContext, let image = picture ?? renderFrame() else { return }
        g.interpolationQuality = .none
        g.setShouldAntialias(false)
        let size = CGSize(width: CGFloat(PixelCanvas.width) * Self.pixel, height: CGFloat(PixelCanvas.height) * Self.pixel)
        g.translateBy(x: 0, y: size.height)
        g.scaleBy(x: 1, y: -1)
        g.draw(image, in: CGRect(origin: .zero, size: size))
    }

    private var isHunting: Bool { activity == .running || activity == .stalking || activity == .eating }
    private func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
    private func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: mix(a.x, b.x, t), y: mix(a.y, b.y, t))
    }

    /// Draws one frame. Positions are in pixels of the small canvas; the paws stand on row 58.
    private func renderFrame() -> CGImage? {
        var c = PixelCanvas()
        let w = min(max(wake.value, 0), 1.12), s = min(max(stride.value, 0), 1)
        let inhale: CGFloat = sin(time * (activity == .asleep ? 1.3 : 2.1)) > 0 ? 1 : 0
        let hop = -(max(0, squash.value) * 26 + (s > 0.5 && activity.isMoving ? abs(sin(gait)) * 1.4 : 0)).rounded()
        c.offsetY = Int(hop)

        if w > 0.5 { tail(&c, w, s) }
        if s > 0.4 { walkingLegs(&c, far: true); walkingLegs(&c, far: false) }
        body(&c, w, s, inhale)
        head(&c, w, s, inhale)
        if groom > 0.4 { raisedPaw(&c) }
        if w <= 0.5 { tail(&c, w, s) }
        if activity == .chasing { yarn(&c) }
        c.offsetY = 0
        c.outline()
        whiskers(&c, w, s, inhale, Int(hop))
        if facesRight { c.mirror() }
        let half = Int(mix(21, s > 0.5 ? 19 : 15, min(w, 1)))
        c.shadow(from: 32 - half, to: 32 + half)
        extras(&c, w)
        return c.image()
    }

    private func tail(_ c: inout PixelCanvas, _ w: CGFloat, _ s: CGFloat) {
        let wave = sin(tailPhase), wave2 = sin(tailPhase - 1.1)
        let sit = [CGPoint(x: 40, y: 55), CGPoint(x: 55, y: 59), CGPoint(x: 57 + wave2, y: 45), CGPoint(x: 53 + wave * 4, y: 34)]
        let curl = [CGPoint(x: 51, y: 51), CGPoint(x: 57, y: 58), CGPoint(x: 44, y: 57), CGPoint(x: 33 + wave, y: 56)]
        let walk = [CGPoint(x: 47, y: 43), CGPoint(x: 57, y: 44), CGPoint(x: 55 + wave2, y: 32), CGPoint(x: 57 + wave * 2.5, y: 25)]
        let p = zip(zip(curl, sit).map { mix($0, $1, w) }, walk).map { mix($0, $1, s) }
        let points = (0...24).map { i -> CGPoint in
            let t = CGFloat(i) / 24, u = 1 - t
            func bez(_ k: KeyPath<CGPoint, CGFloat>) -> CGFloat {
                u*u*u*p[0][keyPath: k] + 3*u*u*t*p[1][keyPath: k] + 3*u*t*t*p[2][keyPath: k] + t*t*t*p[3][keyPath: k]
            }
            return CGPoint(x: bez(\.x), y: bez(\.y))
        }
        c.fur(PixelCanvas.stroke(points, radius: 2.6), seed: 5)
    }

    private func body(_ c: inout PixelCanvas, _ w: CGFloat, _ s: CGFloat, _ inhale: CGFloat) {
        let wiggle: CGFloat = activity == .stalking ? (sin(time * 22) > 0 ? 1 : -1) : 0   // about to leap
        let center = mix(mix(CGPoint(x: 36, y: 50.5), CGPoint(x: 32, y: 45), w), CGPoint(x: 35 + wiggle, y: 45.5 + (activity == .stalking ? 1.5 : 0)), s)
        let rx = mix(mix(18.5, 11.5, w), 16, s), ry = mix(mix(8, 13, w), 7.2, s) + inhale * 0.6 * (1 - s)
        c.fur(PixelCanvas.ellipse(center, rx, ry, taper: 0.28 * w * (1 - s), ragged: 0.16), seed: 1)
        guard w > 0.75, s < 0.4 else { return }
        for side: CGFloat in [-1, 1] { c.fur(PixelCanvas.ellipse(CGPoint(x: 32 + side * 9, y: 53), 5.6, 5.8), seed: 7) }
        for side in [-1, 1] where side > 0 || groom <= 0.4 {
            let x = 32 + side * 3
            c.fur(PixelCanvas.box(x - 2, 43, x + 2, 57), seed: 30 + side)
            c.paw(x - 3, 56, width: 7)
        }
        // Chest ruff
        for (row, line) in ["h.h.h.h.h", "hhhhhhhhh", ".hhhhhhh.", ".h.hhh.h.", "...h.h..."].enumerated() {
            for (column, mark) in line.enumerated() where mark == "h" { c.set(28 + column, 35 + row, .light) }
        }
    }

    private func walkingLegs(_ c: inout PixelCanvas, far: Bool) {
        let moving: CGFloat = activity.isMoving ? 1 : 0
        let reach: CGFloat = (activity.isFast ? 5.5 : 3.6) * moving
        let legs: [(CGFloat, CGFloat)] = far ? [(28, .pi), (45, 0)] : [(24, 0), (41, .pi)]
        for (x, phase) in legs {
            let swing = sin(gait + phase), lift = max(0, -cos(gait + phase)) * 2.6 * moving
            let foot = CGPoint(x: x + swing * reach, y: 56 - lift)
            let knee = CGPoint(x: x + (x > 35 ? 1.8 : -0.5) + swing * reach * 0.4, y: 51)
            c.fur(PixelCanvas.stroke([CGPoint(x: x, y: 45), knee, foot], radius: 2.2), seed: Int(x), dark: far)
            c.paw(Int(foot.x.rounded()) - 4, Int(foot.y.rounded()), width: 6, dark: far)
        }
    }

    private func raisedPaw(_ c: inout PixelCanvas) {
        let y = 33 + (sin(time * 7) > 0 ? 0 : 2)
        c.fur(PixelCanvas.stroke([CGPoint(x: 26, y: 47), CGPoint(x: 21, y: 42), CGPoint(x: 28, y: CGFloat(y))], radius: 2.2), seed: 90)
        c.fur(PixelCanvas.box(25, y - 4, 32, y), seed: 91)   // dark rim, so the paw shows against the face
        c.paw(26, y - 3, width: 6)
    }

    /// Top-left corner of the 25-pixel-wide head sprite.
    private func headOrigin(_ w: CGFloat, _ s: CGFloat, _ inhale: CGFloat) -> (x: Int, y: Int) {
        let p = mix(mix(CGPoint(x: 10, y: 37), CGPoint(x: 20, y: 13), w), CGPoint(x: 7, y: 22), s)
        var y = p.y + (s < 0.5 ? inhale : 0) + min(max(headDown.value, 0), 1) * 13 * s
        if activity == .eating { y += sin(time * 10.5) > 0 ? 1 : 0 }
        if activity == .talking { y += sin(time * 6) > 0.3 ? 1 : 0 }
        if groom > 0.4 { y += sin(time * 7) > 0 ? 1 : 2 }
        return (Int((p.x + min(max(look.x, -1), 1) * 0.8 * w).rounded()), Int(y.rounded()))
    }

    private func head(_ c: inout PixelCanvas, _ w: CGFloat, _ s: CGFloat, _ inhale: CGFloat) {
        let o = headOrigin(w, s, inhale)
        // Pixel art does not rotate well, so a tilt slides each column up or down.
        c.shear = (origin: o.x + 12, slope: tilt)
        defer { c.shear = nil }
        c.stamp(Sprites.head, at: o.x, o.y + 4, mirrored: true)
        let droop = earDroop > 0.75 ? 3 : earDroop > 0.3 ? 2 : 0
        let twitch = time > nextTwitch && sin((time - nextTwitch) * 40) > 0 ? 1 : 0
        c.stamp(Sprites.ear, at: o.x - droop / 2, o.y + droop)
        c.stamp(Sprites.ear, at: o.x + 18 + droop / 2 + twitch, o.y + droop, flipped: true)
        eye(&c, o.x + 6, o.y + 12)
        eye(&c, o.x + 18, o.y + 12)
        muzzle(&c, o.x + 12, o.y)
    }

    /// (x, y) is the middle of a 7x7 eye.
    private func eye(_ c: inout PixelCanvas, _ x: Int, _ y: Int) {
        if happyEyes > 0.5 {
            for (dx, dy) in [(-3, 1), (-2, 0), (-1, -1), (0, -1), (1, -1), (2, 0), (3, 1), (-2, 1), (-1, 0), (0, 0), (1, 0), (2, 1)] {
                c.set(x + dx, y + dy, .yellow)
            }
            return
        }
        if eyeOpen < 0.3 {
            for (dx, dy) in [(-3, 0), (-2, 1), (-1, 1), (0, 1), (1, 1), (2, 1), (3, 0)] { c.set(x + dx, y + dy, .line) }
            return
        }
        let lid = eyeOpen < 0.62 ? 0 : eyeOpen < 0.9 ? -2 : -3
        let halfWidths = [1, 2, 3, 3, 3, 2, 1]
        for dy in -4...4 {   // black rim, so the yellow stands out from the fur
            let half = dy == -4 ? 0 : dy == 4 ? 0 : halfWidths[dy + 3]
            for dx in -half - 1...half + 1 where dy >= lid - 1 { c.set(x + dx, y + dy, .black) }
        }
        let px = Int((look.x * 1.3).rounded()), py = Int((look.y * 1.2).rounded())
        let pupilHalf = pupil > 0.85 ? 2 : pupil > 0.6 ? 1 : 0
        for dy in lid...3 {
            let half = halfWidths[dy + 3]
            for dx in -half...half {
                var color: Ink = dy <= -2 ? .paleYellow : dy >= 2 ? .amber : .yellow
                let qx = dx - px, qy = dy - py
                if abs(qx) <= pupilHalf && abs(qy) <= 2 && !(pupilHalf == 2 && abs(qx) == 2 && abs(qy) == 2) { color = .black }
                if qx == -max(pupilHalf, 1) && qy == -1 { color = .white }
                c.set(x + dx, y + dy, color)
            }
        }
    }

    private func muzzle(_ c: inout PixelCanvas, _ x: Int, _ top: Int) {
        for dx in -1...1 { c.set(x + dx, top + 15, .nose) }
        c.set(x, top + 16, .nose)
        c.set(x, top + 17, .line)
        let open = mouth > 0.7 ? 4 : mouth > 0.35 ? 3 : mouth > 0.12 ? 2 : 0
        if open > 0 {
            for dy in 0..<open {
                let half = dy == open - 1 ? 1 : 2
                for dx in -half...half { c.set(x + dx, top + 18 + dy, dy >= open - 2 && dy > 0 && abs(dx) < 2 ? .tongue : .mouth) }
            }
            c.set(x - 2, top + 18, .white); c.set(x + 2, top + 18, .white)
        }
        let sad = mood == .sad
        for side in [-1, 1] {
            c.set(x + side * 3, top + (sad ? 19 : 17), .line)
            if open == 0 { c.set(x + side, top + (sad ? 17 : 18), .line); c.set(x + side * 2, top + 18, .line) }
        }
    }

    private func whiskers(_ c: inout PixelCanvas, _ w: CGFloat, _ s: CGFloat, _ inhale: CGFloat, _ hop: Int) {
        let o = headOrigin(w, s, inhale)
        for side in [-1, 1] {
            let slide = Int((tilt * CGFloat(side * 13)).rounded())
            for i in 9...15 {
                c.set(o.x + 12 + side * i, o.y + 15 + slide + hop - (i > 12 ? 1 : 0), .whisker)
                c.set(o.x + 12 + side * i, o.y + 18 + slide + hop + (i > 12 ? 1 : 0), .whisker)
            }
        }
    }

    private func yarn(_ c: inout PixelCanvas) {
        let bounce = Int((abs(sin(gait * 0.5)) * 3).rounded())
        let x = 5 + Int((sin(gait * 0.5) * 1.5).rounded()), y = 55 - bounce, turn = Int(gait * 1.5) % 3
        for dy in -3...3 {
            for dx in -3...3 where dx * dx + dy * dy <= 11 {
                c.set(x + dx, y + dy, ((dx + dy + turn) % 3 + 3) % 3 == 0 ? .paleYellow : .amber)
            }
        }
    }

    /// Z's while sleeping, dots while thinking, hearts when loved.
    private func extras(_ c: inout PixelCanvas, _ w: CGFloat) {
        if activity == .asleep && w < 0.3 {
            for i in 0..<2 {
                let phase = (time * 0.25 + CGFloat(i) / 2).truncatingRemainder(dividingBy: 1)
                guard phase > 0.06 else { continue }
                let x = (facesRight ? 46 : 14) - Int(phase * 7) + (sin(phase * 9) > 0 ? 1 : 0)
                c.badge(phase > 0.4 ? Sprites.bigZ : Sprites.smallZ, at: x, 34 - Int(phase * 26))
            }
        }
        if activity == .thinking {
            let count = Int(time * 2.5) % 4
            for i in 0..<count { c.badge(Sprites.dots[i], at: [45, 49, 54][i], [12, 7, 1][i]) }
        }
        if mood == .love && !isHunting && activity != .thinking && activity != .asleep {
            for i in 0..<3 {
                let phase = (time * 0.4 + CGFloat(i) / 3).truncatingRemainder(dividingBy: 1)
                if phase < 0.9 { c.badge(Sprites.heart, at: 10 + i * 18 + (sin(phase * 7) > 0 ? 1 : 0), 14 - Int(phase * 13)) }
            }
        }
    }

    // MARK: Mouse

    private var strokeStart: CGFloat = 0, strokeWay: CGFloat = 0
    private var strokes: [TimeInterval] = []

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        super.updateTrackingAreas()
    }
    override func mouseMoved(with event: NSEvent) { stroke(x: event.locationInWindow.x, at: event.timestamp) }

    /// Rubbing the pointer to and fro over her is petting.
    func stroke(x: CGFloat, at now: TimeInterval) {
        let moved = x - strokeStart
        guard abs(moved) > 14 else { return }
        let way: CGFloat = moved > 0 ? 1 : -1
        strokeStart = x
        guard way != strokeWay else { return }
        strokeWay = way
        strokes = strokes.filter { now - $0 < 1.6 } + [now]
        if strokes.count >= 4 { strokes = []; onPetted?() }
    }

    private var dragStart: (mouse: NSPoint, origin: NSPoint)?
    private var dragged = false

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        if event.modifierFlags.contains(.control) { return rightMouseDown(with: event) }
        dragStart = (NSEvent.mouseLocation, window.frame.origin)
        dragged = false
    }
    override func mouseDragged(with event: NSEvent) {
        guard let window, let start = dragStart else { return }
        let mouse = NSEvent.mouseLocation
        let dx = mouse.x - start.mouse.x, dy = mouse.y - start.mouse.y
        if !dragged && hypot(dx, dy) < 4 { return }
        dragged = true
        window.setFrameOrigin(NSPoint(x: start.origin.x + dx, y: start.origin.y + dy))
        onMoved?()
    }
    override func mouseUp(with event: NSEvent) {
        guard dragStart != nil else { return }
        dragStart = nil
        if !dragged { bounce(); onClick?() }
    }
    override func rightMouseDown(with event: NSEvent) {
        if let menu = menuProvider?() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }
}
