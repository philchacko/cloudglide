import AppKit
import Foundation
import IOKit
import CloudglideCore
import CloudglideMacOS
import CloudglideUI

/// Everything the app needs to run the latency benchmark instead of listening to the microphone.
@MainActor
struct LatencyBenchSession {
    let options: LatencyBenchOptions
    let items: [LatencyCorpus.Item]
    let audio: [String: [Float]]
    let replay: AudioReplaySource
    let capture: AudioCaptureService
    let collector: LatencyRecordCollector
    let memoryPath: String

    static func make(args: [String]) -> LatencyBenchSession {
        do {
            let options = try LatencyBenchOptions.parse(args)
            let corpus = try LatencyCorpus.load(from: options.corpusURL)
            let items = options.selectedItems(corpus)
            guard !items.isEmpty else { throw PCMWave.Error.invalid("No corpus items selected") }
            var audio: [String: [Float]] = [:]
            for item in items { audio[item.id] = try LatencyBenchAudio.load(item, in: options.corpusDirectory) }
            let replay = AudioReplaySource(chunkMs: options.chunkMs)
            return LatencyBenchSession(
                options: options, items: items, audio: audio, replay: replay,
                capture: AudioCaptureService(replay: replay), collector: LatencyRecordCollector(),
                memoryPath: FileManager.default.temporaryDirectory
                    .appendingPathComponent("cloudglide-latency-\(UUID().uuidString).sqlite3").path
            )
        } catch {
            fputs("\(error.localizedDescription)\n", stderr)
            exit(2)
        }
    }
}

/// Drives the running app through the corpus: prepares each scene, replays the recording into the
/// real voice pipeline, waits for the command to finish and collects its trace.
@MainActor
final class LatencyBenchDriver {
    private let vm: CloudglideViewModel
    private let session: LatencyBenchSession
    private var stagedFiles: [URL] = []
    private var temporaryFiles: [URL] = []
    private var log = ""
    private var appsRunningAtStart: Set<String> = []
    /// Apps the corpus opens; the ones that were not running before the benchmark are quit afterwards.
    private var benchmarkApps: Set<String> = ["com.apple.calculator", "com.apple.TextEdit", "com.apple.Chess"]

    init(vm: CloudglideViewModel, session: LatencyBenchSession) {
        self.vm = vm
        self.session = session
    }

    func run() async -> Int32 {
        appsRunningAtStart = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        defer { cleanUp() }
        let options = session.options
        say("Cloudglide latency benchmark: \(session.items.count) utterances x \(options.runs) run(s), replay buffer \(options.chunkMs) ms")
        guard await waitUntil(seconds: 30, { self.vm.sttAvailable }) else {
            say("BLOCKED: the local voice model is missing. Download it in Cloudglide first.")
            return 2
        }
        await vm.refreshDiagnostics()
        let health = vm.providerHealths.first { $0.providerID == vm.selectedProviderID }
        say("Provider: \(vm.selectedProviderID) / \(vm.selectedModel) available=\(health?.available ?? false) \(health?.reason ?? "")")
        vm.startLive()
        guard await waitUntil(seconds: 10, { self.vm.isListening && self.vm.sharing }) else {
            say("BLOCKED: Cloudglide needs Screen Recording and Accessibility access (live=\(vm.live), sharing=\(vm.sharing), listening=\(vm.isListening)).")
            return 3
        }
        if options.warmups > 0, let warm = session.items.first(where: { $0.expectedRoute == "model" }) ?? session.items.first {
            for _ in 0..<options.warmups {
                let result = await play(warm, run: 0)
                say("warm-up \(warm.id): \(result.trace?.outcome ?? result.error ?? "no trace")")
            }
        }
        var results: [LatencyBenchItemResult] = []
        for run in 1...options.runs {
            for item in session.items {
                var result = await play(item, run: run)
                if ["cancelled", "superseded"].contains(result.trace?.outcome ?? "") {
                    say("\(item.id) run \(run) was interrupted (\(result.trace?.outcome ?? "")); retrying once")
                    result = await play(item, run: run)
                }
                results.append(result)
                let e2e = result.endToEndMs.map { String(format: "%.0f ms", $0) } ?? "-"
                say("\(item.id) run \(run): '\(result.transcript ?? "-")' route=\(result.route ?? "-") prewarm=\(result.trace?.attributes["prewarm"] ?? "-") spoken end -> first input \(e2e) [\(result.error ?? result.trace?.outcome ?? "no trace")]")
            }
        }
        vm.stopOrPause()

        var environment = LatencyBenchAudio.environment(chunkMs: options.chunkMs)
        environment["Provider"] = "\(vm.selectedProviderID) / \(vm.selectedModel)"
        environment["Voice model"] = vm.selectedVoiceModelID
        environment["Scope"] = "Full app: detector, recognizer, speculation, router, provider, screen capture and input"
        let result = LatencyBenchResult(
            mode: "app", machine: ProcessInfo.processInfo.hostName,
            date: ISO8601DateFormatter().string(from: Date()), environment: environment, items: results
        )
        do {
            let base = try LatencyBenchAudio.write(result, to: options.outputURL)
            say("\n" + LatencyReport.markdown(result.groups))
            say("Wrote \(base.path).json and .md")
            try? log.write(to: base.appendingPathExtension("log"), atomically: true, encoding: .utf8)
        } catch {
            say("Could not write results: \(error.localizedDescription)")
            return 1
        }
        return results.allSatisfy { $0.trace != nil && $0.error == nil } ? 0 : 1
    }

    private func play(_ item: LatencyCorpus.Item, run: Int) async -> LatencyBenchItemResult {
        func failed(_ message: String) -> LatencyBenchItemResult {
            LatencyBenchItemResult(id: item.id, run: run, language: item.language, action: item.action,
                                   expectedRoute: item.expectedRoute, text: item.text, trace: nil, traceCount: 0, error: message)
        }
        guard let samples = session.audio[item.id] else { return failed("no audio") }
        await waitForIdleDesktop()
        do {
            try await prepare(item)
        } catch {
            return failed("preparation failed: \(error.localizedDescription)")
        }
        try? await Task.sleep(for: .milliseconds(Int(session.options.settleMs)))

        let before = session.collector.count
        session.replay.enqueue([Float](repeating: 0, count: LatencyBenchAudio.leadSamples) + samples)
        let deadline = MonotonicClock.nowMs() + session.options.timeoutSeconds * 1_000
        var quietSince: Double?
        var timedOut = true
        while MonotonicClock.nowMs() < deadline {
            try? await Task.sleep(for: .milliseconds(25))
            let settled = session.replay.currentPlayback?.finished == true
                && session.collector.count > before
                && isIdle
            if settled {
                quietSince = quietSince ?? MonotonicClock.nowMs()
                if MonotonicClock.nowMs() - (quietSince ?? 0) >= 1_000 { timedOut = false; break }
            } else {
                quietSince = nil
            }
        }
        if timedOut {
            vm.stopOrPause()
            try? await Task.sleep(for: .milliseconds(600))
            vm.startLive()
            _ = await waitUntil(seconds: 10, { self.vm.isListening })
        }
        let records = session.collector.records(from: before)
        let truth = LatencyBenchAudio.groundTruth(session.replay.currentPlayback, voiced: PCMWave.voicedRange(samples))
        return LatencyBenchItemResult(
            id: item.id, run: run, language: item.language, action: item.action, expectedRoute: item.expectedRoute,
            text: item.text, trace: LatencyBenchAudio.primary(records)?.adding(truth), traceCount: records.count,
            error: timedOut ? "timed out after \(Int(session.options.timeoutSeconds)) s" : nil
        )
    }

    private var isIdle: Bool {
        switch vm.state {
        case .listening, .idle, .error: return true
        default: return false
        }
    }

    private func prepare(_ item: LatencyCorpus.Item) async throws {
        for step in item.prepare ?? [] {
            switch step.kind {
            case "activate":
                let app = try await resolveApp(step.value)
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                _ = try await NSWorkspace.shared.openApplication(at: app.url, configuration: configuration)
            case "openURL":
                let url = step.value.hasPrefix("http://") || step.value.hasPrefix("https://")
                    ? URL(string: step.value)
                    : URL(fileURLWithPath: step.value, relativeTo: session.options.corpusDirectory).standardizedFileURL
                guard let url else { throw PCMWave.Error.invalid("Could not open \(step.value)") }
                if let browser = session.options.browser {
                    let app = try await resolveApp(browser)
                    if let id = Bundle(url: app.url)?.bundleIdentifier { benchmarkApps.insert(id) }
                    let configuration = NSWorkspace.OpenConfiguration()
                    configuration.activates = true
                    _ = try await NSWorkspace.shared.open([url], withApplicationAt: app.url, configuration: configuration)
                } else if !NSWorkspace.shared.open(url) {
                    throw PCMWave.Error.invalid("Could not open \(step.value)")
                }
            case "openNewFile":
                let app = try await resolveApp(step.value)
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("cloudglide-latency-\(item.id)-\(UUID().uuidString.prefix(6)).txt")
                try Data().write(to: file)
                temporaryFiles.append(file)
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                _ = try await NSWorkspace.shared.open([file], withApplicationAt: app.url, configuration: configuration)
            case "stageFile":
                let url = URL(fileURLWithPath: (step.value as NSString).expandingTildeInPath)
                if !FileManager.default.fileExists(atPath: url.path) {
                    try Data("Cloudglide latency benchmark file.\n".utf8).write(to: url)
                    stagedFiles.append(url)
                }
            default:
                throw PCMWave.Error.invalid("Unknown preparation \(step.kind)")
            }
        }
    }

    private func resolveApp(_ name: String) async throws -> InstalledApplicationIndex.Application {
        if name.hasPrefix("/") {
            let url = URL(fileURLWithPath: name)
            guard let id = Bundle(url: url)?.bundleIdentifier else { throw PCMWave.Error.invalid("\(name) is not an app bundle") }
            return InstalledApplicationIndex.Application(url: url, bundleID: id)
        }
        guard let app = try await InstalledApplicationIndex.shared.resolveFlexible(name) else {
            throw PCMWave.Error.invalid("\(name) is not installed")
        }
        return app
    }

    private func waitUntil(seconds: Double, _ condition: @MainActor () -> Bool) async -> Bool {
        let deadline = MonotonicClock.nowMs() + seconds * 1_000
        while MonotonicClock.nowMs() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }

    /// Waits until nobody has used the keyboard or mouse for `--idle-gate` seconds.
    private func waitForIdleDesktop() async {
        let gate = session.options.idleGateSeconds
        guard gate > 0 else { return }
        var announced = false
        while let idle = Self.hidIdleSeconds(), idle < gate {
            if !announced {
                say("  waiting for \(Int(gate)) s without keyboard or mouse input (idle \(Int(idle)) s)")
                announced = true
            }
            try? await Task.sleep(for: .seconds(max(1, min(5, gate - idle))))
        }
    }

    private static func hidIdleSeconds() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let value = IORegistryEntryCreateCFProperty(service, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? NSNumber else { return nil }
        return value.doubleValue / 1_000_000_000
    }

    private func cleanUp() {
        for app in NSWorkspace.shared.runningApplications {
            guard let id = app.bundleIdentifier, benchmarkApps.contains(id), !appsRunningAtStart.contains(id) else { continue }
            say("Quitting \(app.localizedName ?? id), which the benchmark opened")
            app.terminate()
        }
        for url in stagedFiles + temporaryFiles { try? FileManager.default.removeItem(at: url) }
        try? FileManager.default.removeItem(atPath: session.memoryPath)
        for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: session.memoryPath + suffix) }
    }

    private func say(_ line: String) {
        print(line)
        fflush(stdout)
        log += line + "\n"
    }
}
