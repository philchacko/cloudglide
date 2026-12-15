// Cadence experiment: which off-main pacing source delivers mouseMoved samples on time?
import AppKit
import CoreVideo
import CloudglideCore

func up() -> Double { ProcessInfo.processInfo.systemUptime }
final class Log: @unchecked Sendable { let l = NSLock(); var s: [(Double, Double, Double)] = []
  func add(_ x: (Double, Double, Double)) { l.lock(); s.append(x); l.unlock() } }
let samples = Log()
let src = CGEventSource(stateID: .privateState)
func post(_ p: Point2D) {
    CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: p.x, y: p.y), mouseButton: .left)?.post(tap: .cghidEventTap)
}
var glideIndex = 0
func glide() -> PointerGlide {
    let i = glideIndex; glideIndex += 1
    let cur = CGEvent(source: nil)!.location
    let tgt = Point2D(x: i % 2 == 0 ? 850 : 150, y: Double(150 + (i * 97) % 450))
    return PointerGlide(start: Point2D(x: cur.x, y: cur.y), target: tgt, displays: [Rect2D(x: 0, y: 0, width: 1024, height: 768)], reduceMotion: false)
}

/// Runs 20 glides; `tick` is invoked by the pacing source and returns false once all are done.
final class Runner {
    let name: String; var g: PointerGlide?; var began = 0.0; var count = 0; var last = 0.0
    var windows: [(Double, Double)] = []; var steps: [Double] = []; var restUntil = 0.0
    init(_ name: String) { self.name = name }
    func tick() -> Bool {
        let now = up()
        if g == nil {
            if now < restUntil { return true }
            if count == 20 { report(); return false }
            g = glide(); began = now; last = now; count += 1
        }
        steps.append(now - last); last = now
        let el = now - began
        post(g!.position(at: el))
        if g!.isFinished(at: el) { windows.append((began, up())); g = nil; restUntil = up() + 0.15 }
        return true
    }
    func report() {
        let all = samples.l.withLock { samples.s }
        var distinct: [Int] = []
        for (a, b) in windows {
            var lastP: (Double, Double)? = nil; var n = 0
            for s in all where s.0 >= a && s.0 <= b + 0.003 { if lastP == nil || lastP! != (s.1, s.2) { n += 1; lastP = (s.1, s.2) } }
            distinct.append(n)
        }
        let ss = steps.filter { $0 > 0 }.sorted()
        func pct(_ q: Double) -> String { String(format: "%.1f", ss[min(ss.count - 1, Int(Double(ss.count) * q))] * 1000) }
        print("\(name): distinct positions per glide median=\(distinct.sorted()[distinct.count / 2]) min=\(distinct.min()!) | step ms p50=\(pct(0.5)) p95=\(pct(0.95)) max=\(pct(1.0))")
    }
}

func threadSleep(_ name: String, realtime: Bool, done: @escaping () -> Void) {
    let t = Thread {
        if realtime {
            var info = mach_timebase_info_data_t(); mach_timebase_info(&info)
            let toAbs = { (ns: Double) in UInt32(ns * Double(info.denom) / Double(info.numer)) }
            let policyCount = MemoryLayout<thread_time_constraint_policy_data_t>.size / MemoryLayout<integer_t>.size
            var policy = thread_time_constraint_policy_data_t(period: toAbs(8_333_333), computation: toAbs(1_000_000), constraint: toAbs(2_000_000), preemptible: 1)
            let r = withUnsafeMutablePointer(to: &policy) { p in p.withMemoryRebound(to: integer_t.self, capacity: policyCount) {
                thread_policy_set(pthread_mach_thread_np(pthread_self()), thread_policy_flavor_t(THREAD_TIME_CONSTRAINT_POLICY), $0, mach_msg_type_number_t(policyCount)) } }
            print("time constraint policy result=\(r)")
        }
        let r = Runner(name)
        while r.tick() { Thread.sleep(forTimeInterval: 1.0 / 120.0) }
        DispatchQueue.main.async(execute: done)
    }
    t.qualityOfService = QualityOfService.userInteractive; t.start()
}

final class CVBox { var runner: Runner; var link: CVDisplayLink?; var done: () -> Void
    init(_ r: Runner, _ d: @escaping () -> Void) { runner = r; done = d } }
func cvDisplayLink(done: @escaping () -> Void) {
    let box = CVBox(Runner("CVDisplayLink thread"), done)
    var link: CVDisplayLink?
    CVDisplayLinkCreateWithActiveCGDisplays(&link)
    box.link = link
    CVDisplayLinkSetOutputHandler(link!) { _, _, _, _, _ in
        if !box.runner.tick() { CVDisplayLinkStop(box.link!); DispatchQueue.main.async(execute: box.done) }
        return kCVReturnSuccess
    }
    CVDisplayLinkStart(link!)
}

final class BGLink: NSObject { let runner = Runner("CADisplayLink on background run loop"); var done: (() -> Void)?; var link: CADisplayLink?
    @objc func tick(_ l: CADisplayLink) { if !runner.tick() { l.invalidate(); DispatchQueue.main.async { self.done?() } } } }
@MainActor func backgroundCADisplayLink(done: @escaping () -> Void) {
    let target = BGLink(); target.done = done
    let link = NSScreen.main!.displayLink(target: target, selector: #selector(BGLink.tick(_:)))
    target.link = link
    let t = Thread { link.add(to: .current, forMode: .common); while target.link != nil && !(target.link!.isPaused) { RunLoop.current.run(until: Date().addingTimeInterval(0.5)); if target.runner.count == 20 && target.runner.g == nil { break } } }
    t.qualityOfService = .userInteractive; t.start()
    objc_setAssociatedObject(NSApp!, "bg", target, .OBJC_ASSOCIATION_RETAIN)
}

final class MainLink: NSObject { let runner = Runner("main CADisplayLink (old overlay)"); var done: (() -> Void)?
    @objc func tick(_ l: CADisplayLink) { if !runner.tick() { l.invalidate(); done?() } } }

@MainActor func run() {
    let app = NSApplication.shared; app.setActivationPolicy(.regular)
    let w = NSWindow(contentRect: NSScreen.main!.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    w.level = .screenSaver; w.contentView = NSView(); w.makeKeyAndOrderFront(nil); app.activate(ignoringOtherApps: true)
    Thread.detachNewThread { while true { let l = CGEvent(source: nil)!.location; samples.add((up(), l.x, l.y)); usleep(1000) } }
    let steps: [(@escaping () -> Void) -> Void] = [
        { threadSleep("thread sleep 120Hz", realtime: false, done: $0) },
        { threadSleep("realtime thread 120Hz", realtime: true, done: $0) },
        { cvDisplayLink(done: $0) },
        { d in MainActor.assumeIsolated { backgroundCADisplayLink(done: d) } },
        { d in MainActor.assumeIsolated {
            let m = MainLink(); m.done = d
            w.contentView!.displayLink(target: m, selector: #selector(MainLink.tick(_:))).add(to: .main, forMode: .common)
            objc_setAssociatedObject(w, "m", m, .OBJC_ASSOCIATION_RETAIN) } },
    ]
    func next(_ k: Int) { if k == steps.count { exit(0) }; steps[k]({ next(k + 1) }) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { next(0) }
    app.run()
}
MainActor.assumeIsolated { run() }
