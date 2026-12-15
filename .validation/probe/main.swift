// Pointer accuracy probe: drives real CGEvent clicks at random targets on a fixture window and
// records where the real pointer travelled, where each press landed and what happened after it.
// Build "before" against the base commit and "after" with -D NEW_PIPELINE against the fix.
import AppKit
import CloudglideCore
import CloudglideMacOS

struct Sample { let t: Double; let x: Double; let y: Double }
struct Press { let t: Double; let x: Double; let y: Double }

final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Sample] = []
    private var presses: [Press] = []
    var spriteX = 0.0, spriteY = 0.0
    func addSample(_ s: Sample) { lock.lock(); samples.append(s); lock.unlock() }
    func addPress(_ p: Press) { lock.lock(); presses.append(p); lock.unlock() }
    func setSprite(_ x: Double, _ y: Double) { lock.lock(); spriteX = x; spriteY = y; lock.unlock() }
    func sprite() -> (Double, Double) { lock.lock(); defer { lock.unlock() }; return (spriteX, spriteY) }
    func snapshot() -> ([Sample], [Press]) { lock.lock(); defer { lock.unlock() }; return (samples, presses) }
}

let recorder = Recorder()
let args = CommandLine.arguments
let mode = args.count > 1 ? args[1] : "after"          // before-engine | before-ax | after
let load = args.count > 2 ? args[2] : "idle"           // idle | moderate | heavy
let trials = args.count > 3 ? Int(args[3]) ?? 50 : 50
let outPath = args.count > 4 ? args[4] : "/tmp/probe.json"

final class Fixture: NSView {
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        let p = event.cgEvent?.location ?? .zero
        recorder.addPress(Press(t: event.timestamp, x: p.x, y: p.y))
    }
}

// The pre-fix overlay, reproduced verbatim: a display-link flight on the main thread that posts
// the real pointer's mouseMoved events (OverlayWindows.swift at the base commit).
@MainActor final class OldOverlay: NSObject {
    struct Flight { let path: PointerTrajectory; let destination: Point2D; let start: CFTimeInterval
        var duration: Double { min(0.48, max(0.14, path.duration)) }
        func sample(_ e: Double) -> Point2D { path.position(at: min(1, max(0, e / duration)) * path.duration) } }
    var flight: Flight?
    var link: CADisplayLink?
    let view: NSView
    let source = CGEventSource(stateID: .privateState)
    init(view: NSView) { self.view = view }
    func guide(to global: Point2D, displays: [Rect2D]) {
        flight = nil
        let mouse = CGEvent(source: nil)?.location ?? .zero
        let start = Point2D(x: mouse.x, y: mouse.y)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, hypot(global.x - start.x, global.y - start.y) > 2,
           let path = PointerTrajectory(start: start, target: global, displays: displays) {
            flight = Flight(path: path, destination: global, start: CACurrentMediaTime())
            if link == nil { let l = view.displayLink(target: self, selector: #selector(tick)); l.add(to: .main, forMode: .common); link = l }
            tick()
        } else { post(global); recorder.setSprite(global.x, global.y) }
    }
    func post(_ p: Point2D) {
        let e = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: p.x, y: p.y), mouseButton: .left)
        e?.setIntegerValueField(.eventSourceUserData, value: MacOSInputController.syntheticEventMarker)
        e?.post(tap: .cghidEventTap)
    }
    @objc func tick() {
        guard let flight else { link?.invalidate(); link = nil; return }
        if NSEvent.pressedMouseButtons != 0 { self.flight = nil; return } // hidePointerGuide()
        let elapsed = CACurrentMediaTime() - flight.start
        let p = flight.sample(elapsed)
        post(p)
        recorder.setSprite(p.x, p.y)
        if elapsed >= flight.duration { self.flight = nil }
    }
    func pulse() { flight = nil }
}

#if NEW_PIPELINE
// The fixed overlay only draws; it never posts events. The sprite mirrors the real cursor.
@MainActor final class NewOverlay: NSObject {
    var destination: Point2D?
    var link: CADisplayLink?
    let view: NSView
    init(view: NSView) { self.view = view }
    func guide(to global: Point2D) {
        destination = global
        if link == nil { let l = view.displayLink(target: self, selector: #selector(tick)); l.add(to: .main, forMode: .common); link = l }
        tick()
    }
    @objc func tick() {
        guard let destination, let loc = CGEvent(source: nil)?.location else { return }
        recorder.setSprite(loc.x, loc.y)
        if PointerGlide.hasArrived(Point2D(x: loc.x, y: loc.y), at: destination) { self.destination = nil }
    }
}
#endif

// Pre-fix AccessibleDesktop arrival planner (AccessibleDesktop.swift:1026-1189 at the base commit).
@MainActor func oldAccessibleArrivalWait(target: Point2D, displays: [Rect2D], start: Point2D) async throws {
    let cap: UInt64 = 215
    guard let traj = PointerTrajectory(start: start, target: target, displays: displays), traj.duration > 0 else { return }
    let frame = 1000.0 / Double(max(24, min(120, NSScreen.main?.maximumFramesPerSecond ?? 60)))
    let durationMs = UInt64(ceil(traj.duration * 1000))
    let initialSlack = max(24, UInt64(ceil(frame)) + 8)
    let initialWait = min(cap, durationMs + initialSlack)
    let maxWait = min(cap, durationMs + max(initialSlack + 16, UInt64(ceil(frame * 2.5)) + 8))
    let poll = min(max(UInt64(ceil(frame * 0.75)), 8), 16)
    let began = MonotonicClock.nowMs()
    try await Task.sleep(for: .milliseconds(initialWait))
    while true {
        if NSEvent.pressedMouseButtons != 0 { break }
        let elapsed = MonotonicClock.nowMs() - began
        if elapsed >= Double(maxWait) { break }
        guard let c = CGEvent(source: nil)?.location else { break }
        if hypot(c.x - target.x, c.y - target.y) <= 2 { break }
        if hypot(c.x - start.x, c.y - start.y) <= 2 { break }
        try await Task.sleep(for: .milliseconds(min(poll, UInt64(max(1, ceil(Double(maxWait) - elapsed))))))
    }
}

func uptime() -> Double { ProcessInfo.processInfo.systemUptime }

@MainActor func run() {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let screen = NSScreen.main!
    let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.level = .screenSaver
    let fixture = Fixture(frame: CGRect(origin: .zero, size: screen.frame.size))
    window.contentView = fixture
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)

    Thread.detachNewThread {
        while true {
            if let l = CGEvent(source: nil)?.location { recorder.addSample(Sample(t: uptime(), x: l.x, y: l.y)) }
            usleep(1000)
        }
    }

    // Main-thread load standing in for SwiftUI island updates, AX reads and annotation layout.
    let profile: (Double, ClosedRange<Double>) = load == "heavy" ? (0.15, 0.040...0.260) : load == "moderate" ? (0.08, 0.020...0.090) : (0, 0...0)
    if profile.0 > 0 {
        Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { _ in
            guard Double.random(in: 0..<1) < profile.0 else { return }
            let until = uptime() + Double.random(in: profile.1)
            while uptime() < until {}
        }
    }

    let displayID = CGMainDisplayID()
    let b = CGDisplayBounds(displayID)
    let display = DisplayDescriptor(displayID: displayID, cgBounds: Rect2D(x: b.origin.x, y: b.origin.y, width: b.width, height: b.height), scaleFactor: Double(screen.backingScaleFactor), isPrimary: true)
    let rects = [display.cgBounds]
    let mapper = CoordinateMapper(primaryDisplayHeight: b.height)
    let frame = ScreenFrame(sequence: 1, monotonicMs: MonotonicClock.nowMs(), display: display, imageWidth: Int(b.width), imageHeight: Int(b.height), jpegData: Data(), perceptualHash: 0, frontmostApp: "Probe")
    let input = MacOSInputController()
    let oldOverlay = OldOverlay(view: fixture)
    #if NEW_PIPELINE
    let newOverlay = NewOverlay(view: fixture)
    #endif

    Task { @MainActor in
        try? await Task.sleep(for: .seconds(1.5))
        print("AXIsProcessTrusted=\(AXIsProcessTrusted()) mode=\(mode) load=\(load) trials=\(trials) display=\(b) scale=\(screen.backingScaleFactor) fps=\(screen.maximumFramesPerSecond) reduceMotion=\(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)")
        var results: [[String: Any]] = []
        for i in 0..<trials {
            let target = Point2D(x: (b.minX + 40 + Double.random(in: 0..<(b.width - 80))).rounded(), y: (b.minY + 40 + Double.random(in: 0..<(b.height - 80))).rounded())
            let startLoc = CGEvent(source: nil)?.location ?? .zero
            let start = Point2D(x: startLoc.x, y: startLoc.y)
            let action = DesktopAction(kind: .click, x: target.x - b.minX, y: target.y - b.minY, reason: "probe \(i)")
            let t0 = uptime()
            var dispatchT = 0.0
            var spriteAtPress = (0.0, 0.0)
            var error = ""
            do {
                switch mode {
                case "before-engine":
                    oldOverlay.guide(to: target, displays: rects)
                    // TurnEngine: fixed 215 ms dwell on the engine actor, then the input controller.
                    try await Task.detached { try await Task.sleep(for: .milliseconds(215)) }.value
                    dispatchT = uptime()
                    let sprite = Task.detached { try? await Task.sleep(for: .milliseconds(22)); return recorder.sprite() }
                    _ = try await Task.detached { try await input.execute(action: action, frame: frame, mapper: mapper) }.value
                    spriteAtPress = await sprite.value
                    oldOverlay.pulse()
                case "before-ax":
                    oldOverlay.guide(to: target, displays: rects)
                    try await oldAccessibleArrivalWait(target: target, displays: rects, start: start)
                    dispatchT = uptime()
                    let sprite = Task.detached { try? await Task.sleep(for: .milliseconds(22)); return recorder.sprite() }
                    _ = try await Task.detached { try await input.execute(action: action, frame: frame, mapper: mapper) }.value
                    spriteAtPress = await sprite.value
                    oldOverlay.pulse()
                default:
                    #if NEW_PIPELINE
                    newOverlay.guide(to: target)
                    _ = try await Task.detached { try await input.preparePointer(for: action, frame: frame, mapper: mapper) }.value
                    dispatchT = uptime()
                    let sprite = Task.detached { try? await Task.sleep(for: .milliseconds(22)); return recorder.sprite() }
                    _ = try await Task.detached { try await input.execute(action: action, frame: frame, mapper: mapper) }.value
                    spriteAtPress = await sprite.value
                    #else
                    fatalError("after mode requires NEW_PIPELINE")
                    #endif
                }
            } catch let e { error = "\(e)" }
            let t1 = uptime()
            results.append(["i": i, "t0": t0, "dispatch": dispatchT, "t1": t1, "sx": start.x, "sy": start.y, "tx": target.x, "ty": target.y,
                            "spriteX": spriteAtPress.0, "spriteY": spriteAtPress.1, "error": error])
            // Back-to-back: the next action starts immediately, as with multi-action decisions.
        }
        try? await Task.sleep(for: .milliseconds(600))
        let (samples, presses) = recorder.snapshot()
        let json: [String: Any] = [
            "mode": mode, "load": load, "results": results,
            "presses": presses.map { ["t": $0.t, "x": $0.x, "y": $0.y] },
            "samples": samples.map { [$0.t, $0.x, $0.y] }
        ]
        let data = try! JSONSerialization.data(withJSONObject: json)
        try! data.write(to: URL(fileURLWithPath: outPath))
        print("wrote \(outPath) samples=\(samples.count) presses=\(presses.count)")
        exit(0)
    }
    app.run()
}

MainActor.assumeIsolated { run() }
