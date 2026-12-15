// Cadence experiment: which way of posting mouseMoved samples does WindowServer apply promptly?
import AppKit
import CloudglideCore

func up() -> Double { ProcessInfo.processInfo.systemUptime }
final class Log: @unchecked Sendable { let l = NSLock(); var s: [(Double, Double, Double)] = []
  func add(_ x: (Double, Double, Double)) { l.lock(); s.append(x); l.unlock() } }
let samples = Log()
let src = CGEventSource(stateID: .privateState)
func post(_ p: Point2D) -> Double {
    let t = up()
    let e = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: p.x, y: p.y), mouseButton: .left)
    e?.post(tap: .cghidEventTap)
    return up() - t
}
func glide(_ i: Int) -> PointerGlide {
    let cur = CGEvent(source: nil)!.location
    let tgt = Point2D(x: i % 2 == 0 ? 850 : 150, y: Double(150 + (i * 97) % 450))
    return PointerGlide(start: Point2D(x: cur.x, y: cur.y), target: tgt, displays: [Rect2D(x: 0, y: 0, width: 1024, height: 768)], reduceMotion: false)
}
func summarize(_ name: String, _ windows: [(Double, Double)], _ postTimes: [Double], _ sleeps: [Double]) {
    let all = samples.l.withLock { samples.s }
    var distinct: [Int] = []
    for (a, b) in windows {
        var last: (Double, Double)? = nil; var n = 0
        for s in all where s.0 >= a && s.0 <= b { if last == nil || last! != (s.1, s.2) { n += 1; last = (s.1, s.2) } }
        distinct.append(n)
    }
    let ps = postTimes.sorted(), ss = sleeps.sorted()
    func pct(_ a: [Double], _ q: Double) -> String { a.isEmpty ? "-" : String(format: "%.1f", a[min(a.count - 1, Int(Double(a.count) * q))] * 1000) }
    print("\(name): distinct cursor positions per glide median=\(distinct.sorted()[distinct.count / 2]) min=\(distinct.min()!) | post ms p50=\(pct(ps, 0.5)) p99=\(pct(ps, 0.99)) max=\(pct(ps, 1)) | step ms p50=\(pct(ss, 0.5)) p95=\(pct(ss, 0.95)) max=\(pct(ss, 1))")
}

func threadRun(frameNs: UInt64, qos: QualityOfService, name: String, done: @escaping @Sendable () -> Void) {
    let t = Thread {
        var windows: [(Double, Double)] = [], posts: [Double] = [], steps: [Double] = []
        for i in 0..<20 {
            let g = glide(i); let began = DispatchTime.now().uptimeNanoseconds; let w0 = up(); var frame: UInt64 = 0; var lastWake = up()
            while true {
                let now = DispatchTime.now().uptimeNanoseconds; let el = Double(now - began) / 1e9
                posts.append(post(g.position(at: el)))
                if g.isFinished(at: el) { break }
                frame = max(frame + 1, (now - began) / frameNs + 1)
                let next = began + frame * frameNs; let cur = DispatchTime.now().uptimeNanoseconds
                if next > cur { Thread.sleep(forTimeInterval: Double(next - cur) / 1e9) }
                let w = up(); steps.append(w - lastWake); lastWake = w
            }
            windows.append((w0, up())); Thread.sleep(forTimeInterval: 0.15)
        }
        summarize(name, windows, posts, steps); done()
    }
    t.qualityOfService = qos; t.start()
}

@MainActor func run() {
    let app = NSApplication.shared; app.setActivationPolicy(.regular)
    let w = NSWindow(contentRect: NSScreen.main!.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    w.level = .screenSaver; w.contentView = NSView(); w.makeKeyAndOrderFront(nil); app.activate(ignoringOtherApps: true)
    Thread.detachNewThread { while true { let l = CGEvent(source: nil)!.location; samples.add((up(), l.x, l.y)); usleep(1000) } }
    let configs: [(UInt64, QualityOfService, String)] = [
        (8_333_333, .userInteractive, "thread 120Hz userInteractive"),
        (16_666_667, .userInteractive, "thread 60Hz userInteractive"),
        (8_333_333, .default, "thread 120Hz default"),
    ]
    func next(_ k: Int) {
        if k == configs.count {
            // Main-thread display link at 60 Hz, like the old overlay.
            final class DL: NSObject { var g: PointerGlide?; var began = 0.0; var i = 0; var windows: [(Double, Double)] = []; var posts: [Double] = []; var steps: [Double] = []; var last = 0.0
                @MainActor @objc func tick() {
                    if g == nil { if i >= 20 { summarize("main displayLink 60Hz", windows, posts, steps); exit(0) }; g = glide(i); began = up(); last = began; i += 1; return }
                    let el = up() - began; posts.append(post(g!.position(at: el))); steps.append(up() - last); last = up()
                    if g!.isFinished(at: el) { windows.append((began, up())); g = nil }
                } }
            let dl = DL(); let link = w.contentView!.displayLink(target: dl, selector: #selector(DL.tick)); link.add(to: .main, forMode: .common)
            objc_setAssociatedObject(w, "dl", dl, .OBJC_ASSOCIATION_RETAIN)
            return
        }
        let c = configs[k]
        threadRun(frameNs: c.0, qos: c.1, name: c.2) { DispatchQueue.main.async { next(k + 1) } }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { next(0) }
    app.run()
}
MainActor.assumeIsolated { run() }
