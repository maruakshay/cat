import AppKit

/// Decides what the cat does by itself and moves its window along the bottom of the screen.
final class Roamer {
    private let cat: CatView
    private let window: NSWindow
    /// True while the cat should stay put, for example during a chat.
    var isHeld: () -> Bool = { false }
    var onMoved: (() -> Void)?
    /// Treats and toys come before her own plans. Returns false when there are none.
    var play: ((CGFloat) -> Bool)?
    /// Asked before each new plan. Returns true when she has somewhere better to go, such as the Christmas tree.
    var outing: (() -> Bool)?

    private var remaining: CGFloat = 3   // seconds left in the current routine
    private var targetX: CGFloat?
    private var walkX: CGFloat = 0       // exact position; the window moves in whole cat pixels
    private var fallSpeed: CGFloat = 0
    private var driftSpeed: CGFloat = 0  // sideways, during a leap
    private var wasPlaying = false
    private var laps = 0                 // zoomies left to run
    private var leapNext = false
    private var satStill = true

    init(cat: CatView, window: NSWindow) {
        self.cat = cat
        self.window = window
    }

    var area: NSRect { (window.screen ?? NSScreen.main)?.frame ?? .zero }   // the whole screen, Dock included
    private var floor: CGFloat { area.minY - 2 * CatView.pixel }   // below the paws there is only shadow
    private var range: ClosedRange<CGFloat> {
        let low = area.minX - 4 * CatView.pixel
        return low...max(low, area.maxX - window.frame.width + 4 * CatView.pixel)
    }

    func placeAtStart() {
        window.setFrameOrigin(NSPoint(x: range.upperBound - 60, y: floor))
    }

    /// Stops and rests until `wake` is called.
    func sleep() {
        targetX = nil
        remaining = .infinity
        cat.activity = .asleep
    }

    func wake() {
        if cat.activity == .asleep { cat.activity = .idle }
        targetX = nil
        remaining = 3
    }

    /// Picks up the routine again after a chat or a remark.
    func resume() {
        targetX = nil
        laps = 0
        leapNext = false
        satStill = true
        cat.activity = .idle
        remaining = 2
    }

    func step(_ dt: CGFloat) {
        guard !cat.isHeldByMouse else { fallSpeed = 0; driftSpeed = 0; return }
        var origin = window.frame.origin

        if origin.y > floor + 0.5 {   // dropped from above: fall to the floor
            fallSpeed += 2600 * dt
            origin.y = max(floor, origin.y - fallSpeed * dt)
            if origin.y == floor { cat.bounce(); cat.onSound?(.land); fallSpeed = 0 }
            origin.x = min(max(origin.x + driftSpeed * dt, range.lowerBound), range.upperBound)
            if origin.y == floor { driftSpeed = 0 }
            move(to: origin)
            return
        }
        if origin.y < floor - 0.5 || !range.contains(origin.x) {   // the Dock or display changed
            origin.y = floor
            origin.x = min(max(origin.x, range.lowerBound), range.upperBound)
            move(to: origin)
        }
        guard !isHeld() else { return }
        if cat.activity != .asleep {
            if play?(dt) == true { wasPlaying = true; targetX = nil; laps = 0; leapNext = false; return }
            if wasPlaying { wasPlaying = false; settle() }
        }

        if let target = targetX {
            let distance = target - walkX
            let advance = (cat.activity == .running ? 130 : cat.activity == .chasing ? 32 : 11.5) * CatView.pixel * dt
            if abs(distance) <= advance {
                targetX = nil
                if laps > 0 { laps -= 1; zoom() } else { settle() }
                return
            }
            walkX += distance > 0 ? advance : -advance
            let snapped = (walkX / CatView.pixel).rounded() * CatView.pixel
            if snapped != origin.x { origin.x = snapped; move(to: origin) }
        } else {
            remaining -= dt
            if remaining <= 0 {
                if leapNext {
                    leapNext = false
                    cat.activity = .running
                    leap(to: window.frame.minX + (cat.facesRight ? 80 : -80), height: 0)
                    remaining = 0.8
                } else if cat.activity == .running { settle() } else { next() }
            }
        }
    }

    private func move(to origin: NSPoint) {
        window.setFrameOrigin(origin)
        onMoved?()
    }

    private func settle() {
        cat.activity = .idle
        remaining = .random(in: 2...5)
    }

    private func next() {
        if outing?() == true { satStill = false; return }
        // She is a roamer: after sitting still she always moves on.
        let roll = Int.random(in: 0..<(satStill ? 70 : 100))
        satStill = roll >= 70
        switch roll {
        case ..<48: go(.walking)
        case ..<62: go(.chasing)
        case ..<70: laps = Int.random(in: 1...2); zoom()
        case ..<78: cat.activity = .stalking; remaining = 1.1; leapNext = true
        case ..<90: cat.activity = .grooming; remaining = .random(in: 5...9)
        case ..<96: cat.activity = .asleep; remaining = .random(in: 12...25)
        default: settle()
        }
    }

    /// Zoomies: a dash to the far side.
    private func zoom() {
        walkX = window.frame.minX
        let right = walkX < (range.lowerBound + range.upperBound) / 2
        targetX = right ? range.upperBound - .random(in: 0...120) : range.lowerBound + .random(in: 0...120)
        cat.facesRight = right
        cat.activity = .running
    }

    // MARK: Going after treats and toys

    var isInAir: Bool { window.frame.minY > floor + 0.5 }
    /// Where a treat on the floor touches her nose.
    var mouthX: CGFloat { cat.facesRight ? window.frame.maxX - 10 * CatView.pixel : window.frame.minX + 10 * CatView.pixel }

    /// Turns to `x` and returns where the window must be to touch it.
    func place(toReach x: CGFloat) -> CGFloat {
        if abs(x - window.frame.midX) > 14 { cat.facesRight = x > window.frame.midX }
        let place = cat.facesRight ? x - window.frame.width + 10 * CatView.pixel : x - 10 * CatView.pixel
        return min(max(place, range.lowerBound), range.upperBound)
    }

    /// One step of a dash. Returns true on arrival.
    @discardableResult func run(to place: CGFloat, _ dt: CGFloat) -> Bool {
        let x = window.frame.minX, step = 130 * CatView.pixel * dt
        if abs(place - x) <= step {
            if place != x { move(to: NSPoint(x: place, y: floor)) }
            return true
        }
        cat.activity = .running
        move(to: NSPoint(x: x + (place > x ? step : -step), y: floor))
        return false
    }

    /// A leap that comes down at `place`.
    func leap(to place: CGFloat, height: CGFloat) {
        let rise = min(max(height, 36), 170)
        fallSpeed = -(2 * 2600 * rise).squareRoot()
        driftSpeed = (place - window.frame.minX) / (2 * -fallSpeed / 2600)
        move(to: NSPoint(x: window.frame.minX, y: floor + 1))
    }

    private func go(_ activity: Activity) {
        let x = window.frame.minX
        var target = CGFloat.random(in: range)
        if abs(target - x) < 150 { target = x > area.midX - window.frame.width / 2 ? x - 320 : x + 320 }
        target = min(max(target, range.lowerBound), range.upperBound)
        targetX = target
        walkX = x
        cat.facesRight = target > x
        cat.activity = activity
    }
}
