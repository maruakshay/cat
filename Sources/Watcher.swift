import AVFoundation
import Vision

/// What one camera frame says about the face in it. Positions are fractions of the frame.
struct FaceSample {
    var centerY: CGFloat     // 0 = bottom of the picture
    var height: CGFloat
    var eyeOpen: CGFloat     // eye height divided by its width
    var mouthOpen: CGFloat   // inner lips, height divided by width
}

/// Turns a stream of samples into gentle wellness remarks. It has no camera code, so it can be tested.
/// These are comfort cues, not medical measurements.
final class Wellness {
    enum Event: Equatable { case arrived, left, slouching, tooClose, tired, needsBreak }
    private struct Baseline { var centerY, height, eyeOpen: CGFloat }

    private var baseline: Baseline?
    private var learning: [FaceSample] = []
    private var lastFace: TimeInterval?
    private var present = false
    private var sittingSince: TimeInterval = 0
    private var slouchSince: TimeInterval?, closeSince: TimeInterval?, mouthSince: TimeInterval?
    private var yawnCounted = false
    private var yawns: [TimeInterval] = []
    private var eyes: [(time: TimeInterval, closed: Bool)] = []
    private var lastNudge: [Event: TimeInterval] = [:]
    private var lastAnyNudge = -TimeInterval.infinity
    private var ignoredPosture = 0
    private var now: TimeInterval = 0

    func relearn() { baseline = nil; learning = []; slouchSince = nil; closeSince = nil; ignoredPosture = 0; eyes = [] }

    func add(_ sample: FaceSample?, at time: TimeInterval) -> [Event] {
        now = time
        guard let face = sample else {
            slouchSince = nil; closeSince = nil; mouthSince = nil
            if present, let last = lastFace, time - last > 60 { present = false; return [.left] }
            return []
        }
        var events: [Event] = []
        let away = lastFace.map { time - $0 } ?? .infinity
        if away > 180 { sittingSince = time; eyes = []; yawns = [] }   // that counts as a break
        lastFace = time
        if !present { present = true; events.append(.arrived) }

        guard let base = baseline else {
            learning.append(face)
            if learning.count >= 40 {   // about 20 seconds
                func median(_ key: KeyPath<FaceSample, CGFloat>) -> CGFloat { learning.map { $0[keyPath: key] }.sorted()[learning.count / 2] }
                baseline = Baseline(centerY: median(\.centerY), height: median(\.height), eyeOpen: median(\.eyeOpen))
            }
            return events
        }

        func held(_ condition: Bool, _ since: inout TimeInterval?) -> TimeInterval {
            if !condition { since = nil } else if since == nil { since = time }
            return since.map { time - $0 } ?? 0
        }
        let close = held(face.height > base.height * 1.4 || face.height > 0.75, &closeSince) > 20
        let slouch = held(face.centerY < base.centerY - base.height * 0.35, &slouchSince) > 25

        if held(face.mouthOpen > 0.6, &mouthSince) > 1.5 {
            if !yawnCounted { yawns.append(time); yawnCounted = true }
        } else if mouthSince == nil { yawnCounted = false }
        yawns.removeAll { time - $0 > 300 }
        eyes.append((time, face.eyeOpen < base.eyeOpen * 0.55))
        eyes.removeAll { time - $0.time > 90 }
        let closed = CGFloat(eyes.filter(\.closed).count) / CGFloat(eyes.count)

        func nudge(_ event: Event, every gap: TimeInterval) {
            guard time - lastAnyNudge > 120, time - (lastNudge[event] ?? -.infinity) > gap else { return }
            lastNudge[event] = time
            lastAnyNudge = time
            events.append(event)
        }
        if time - sittingSince > 45 * 60 { nudge(.needsBreak, every: 20 * 60) }
        if close { nudge(.tooClose, every: 600) }
        if slouch { nudge(.slouching, every: 600) }
        if yawns.count >= 3 || (eyes.count > 120 && closed > 0.3) { nudge(.tired, every: 900) }

        // Two reminders with no change usually means the camera moved, so learn the new position.
        if events.contains(.slouching) || events.contains(.tooClose) { ignoredPosture += 1 }
        if !slouch && !close && slouchSince == nil && closeSince == nil { ignoredPosture = 0 }
        if ignoredPosture >= 2 { relearn() }
        return events
    }

    /// A text summary for a model that runs on this Mac.
    var summary: String {
        guard present else { return "Through the Mac's camera you do not see the user right now." }
        var notes = ["the user has been at the desk for about \(max(1, Int((now - sittingSince) / 60))) minutes"]
        if baseline == nil { notes.append("you are still learning their normal posture") }
        else {
            notes.append(slouchSince != nil ? "they are sitting lower than usual, maybe slouching" : "their posture looks normal")
            if closeSince != nil { notes.append("they are very close to the screen") }
            let closed = eyes.isEmpty ? 0 : Double(eyes.filter(\.closed).count) / Double(eyes.count)
            if eyes.count > 120 && closed > 0.3 { notes.append("their eyes look tired") }
            if !yawns.isEmpty { notes.append("they yawned \(yawns.count) time(s) in the last five minutes") }
        }
        return "What simple camera checks noticed just now: " + notes.joined(separator: "; ")
            + ". Mention this only if the user asks how they look or feel, or it clearly matters. You get only these notes, not a picture, and they can be wrong."
    }
}

/// Looks at the user through the camera. Frames are examined in memory and dropped: never saved, never sent.
final class Watcher: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onEvent: ((Wellness.Event) -> Void)?
    var onDenied: (() -> Void)?
    private(set) var isOn = false
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "desktop-cat.camera", qos: .utility)
    private let wellness = Wellness()   // used on `queue` only
    private var lastLook: TimeInterval = 0

    var summary: String? { isOn && session.isRunning ? queue.sync { wellness.summary } : nil }

    func start() {
        isOn = true
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self, self.isOn else { return }
                if granted { self.queue.async { self.run() } } else { self.isOn = false; self.onDenied?() }
            }
        }
    }

    func stop() {
        isOn = false
        queue.async { self.session.stopRunning() }
    }

    func relearn() { queue.async { self.wellness.relearn() } }

    private func run() {
        if session.inputs.isEmpty {
            // Prefer the Mac's own camera to a nearby iPhone.
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
                    ?? AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return }
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            session.beginConfiguration()
            if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }
            session.addInput(input)
            if session.canAddOutput(output) { session.addOutput(output) }
            session.commitConfiguration()
            // Two looks a second are enough, so ask for the slowest video the camera offers.
            if let slowest = device.activeFormat.videoSupportedFrameRateRanges.map(\.maxFrameDuration).max(by: { $0 < $1 }),
               (try? device.lockForConfiguration()) != nil {
                device.activeVideoMinFrameDuration = slowest
                device.activeVideoMaxFrameDuration = slowest
                device.unlockForConfiguration()
            }
        }
        session.startRunning()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastLook > 0.48, let image = CMSampleBufferGetImageBuffer(buffer) else { return }
        lastLook = now
        let events = wellness.add(Self.look(VNImageRequestHandler(cvPixelBuffer: image)), at: now)
        guard !events.isEmpty else { return }
        DispatchQueue.main.async { if self.isOn { events.forEach { self.onEvent?($0) } } }
    }

    static func look(_ handler: VNImageRequestHandler) -> FaceSample? {
        let request = VNDetectFaceLandmarksRequest()
        try? handler.perform([request])
        // The nearest face is the user.
        guard let face = request.results?.max(by: { $0.boundingBox.height < $1.boundingBox.height }),
              face.boundingBox.height > 0.1, let marks = face.landmarks else { return nil }
        let size = CGSize(width: 640, height: 480)
        func ratio(_ region: VNFaceLandmarkRegion2D?) -> CGFloat? {
            guard let points = region?.pointsInImage(imageSize: size), points.count > 2 else { return nil }
            let xs = points.map(\.x), ys = points.map(\.y)
            let width = xs.max()! - xs.min()!
            return width > 0 ? (ys.max()! - ys.min()!) / width : nil
        }
        let eyes = [ratio(marks.leftEye), ratio(marks.rightEye)].compactMap { $0 }
        guard !eyes.isEmpty else { return nil }
        return FaceSample(centerY: face.boundingBox.midY, height: face.boundingBox.height,
                          eyeOpen: eyes.reduce(0, +) / CGFloat(eyes.count), mouthOpen: ratio(marks.innerLips) ?? 0)
    }
}
