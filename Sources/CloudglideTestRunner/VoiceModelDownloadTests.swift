import CryptoKit
import Foundation
import CloudglideProviders

enum VoiceModelDownloadTests {
    @MainActor
    static func runAll() async throws {
        try await downloadsOffTheMainThread()
        try await resumesPartialDownload()
        try await rejectsBadResponses()
        try await cancellationKeepsPartialFile()
    }

    @MainActor
    private static func downloadsOffTheMainThread() async throws {
        let (directory, configuration) = try setUp(payload: payload(32 << 20), chunkDelay: 0.0005)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = option(StubModelProtocol.payload)
        let progress = ProgressLog()

        var longestStall = 0.0
        var beats = 0
        let heartbeat = Task { @MainActor in
            var last = MonotonicTime.now()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000)
                let now = MonotonicTime.now()
                longestStall = max(longestStall, now - last)
                last = now
                beats += 1
            }
        }
        let url = try await VoiceModelDownloader.download(model, to: directory.appendingPathComponent(model.fileName),
                                                          configuration: configuration) { progress.record($0) }
        heartbeat.cancel()

        try expectEqual(try Data(contentsOf: url), StubModelProtocol.payload)
        try expect(!FileManager.default.fileExists(atPath: url.appendingPathExtension("part").path))
        try expect(!progress.sawMainThread, "Progress must be reported off the main thread")
        try expect(progress.values.count > 10 && progress.values == progress.values.sorted(), "Progress must advance monotonically")
        try expect(beats > 20, "Main actor must keep running during the download (\(beats) beats)")
        try expect(longestStall < 0.25, "Main actor stalled for \(Int(longestStall * 1000)) ms during the download")
    }

    private static func resumesPartialDownload() async throws {
        let data = payload(4 << 20)
        let (directory, configuration) = try setUp(payload: data)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = option(data)
        let destination = directory.appendingPathComponent(model.fileName)
        try data.prefix(1_500_000).write(to: destination.appendingPathExtension("part"))

        try await VoiceModelDownloader.download(model, to: destination, configuration: configuration) { _ in }
        try expectEqual(try Data(contentsOf: destination), data)
        try expectEqual(StubModelProtocol.lastRange, "bytes=1500000-")
        try expectEqual(StubModelProtocol.servedBytes, data.count - 1_500_000)
    }

    private static func rejectsBadResponses() async throws {
        let data = payload(1 << 20)
        let (directory, configuration) = try setUp(payload: data)
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = directory.appendingPathComponent("model.gguf")

        do {
            try await VoiceModelDownloader.download(option(data, sha256: String(repeating: "0", count: 64)),
                                                    to: destination, configuration: configuration) { _ in }
            throw TestFailure(message: "A corrupt model was accepted")
        } catch VoiceModelDownloadError.checksumMismatch {}
        try expect(!FileManager.default.fileExists(atPath: destination.path))
        try expect(!FileManager.default.fileExists(atPath: destination.appendingPathExtension("part").path))

        StubModelProtocol.status = 404
        do {
            try await VoiceModelDownloader.download(option(data), to: destination, configuration: configuration) { _ in }
            throw TestFailure(message: "An HTTP error was accepted")
        } catch VoiceModelDownloadError.httpStatus(let status) {
            try expectEqual(status, 404)
        }
        try expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    private static func cancellationKeepsPartialFile() async throws {
        let data = payload(16 << 20)
        let (directory, configuration) = try setUp(payload: data, chunkDelay: 0.002)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = option(data)
        let destination = directory.appendingPathComponent(model.fileName)
        let started = ProgressLog()

        let task = Task {
            try await VoiceModelDownloader.download(model, to: destination, configuration: configuration) { started.record($0) }
        }
        while started.values.count < 3 { try await Task.sleep(nanoseconds: 2_000_000) }
        task.cancel()
        do {
            _ = try await task.value
            throw TestFailure(message: "A cancelled download completed")
        } catch is CancellationError {}
        let partial = destination.appendingPathExtension("part")
        let kept = (try FileManager.default.attributesOfItem(atPath: partial.path)[.size] as? NSNumber)?.intValue ?? 0
        try expect(kept > 0 && kept < data.count, "Cancelled download must keep its partial file")
        try expect(!FileManager.default.fileExists(atPath: destination.path))

        StubModelProtocol.chunkDelay = 0
        StubModelProtocol.servedBytes = 0
        try await VoiceModelDownloader.download(model, to: destination, configuration: configuration) { _ in }
        try expectEqual(try Data(contentsOf: destination), data)
        try expectEqual(StubModelProtocol.servedBytes, data.count - kept)
    }

    private static func setUp(payload: Data, chunkDelay: TimeInterval = 0) throws -> (URL, URLSessionConfiguration) {
        StubModelProtocol.payload = payload
        StubModelProtocol.chunkDelay = chunkDelay
        StubModelProtocol.status = 200
        StubModelProtocol.lastRange = nil
        StubModelProtocol.servedBytes = 0
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cloudglide-model-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubModelProtocol.self]
        return (directory, configuration)
    }

    private static func payload(_ count: Int) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 9) })
    }

    private static func option(_ data: Data, sha256: String? = nil) -> LocalVoiceModelOption {
        LocalVoiceModelOption(
            id: "stub", displayName: "Stub", shortName: "Stub", badge: "", fileName: "stub.gguf",
            downloadURL: URL(string: "https://models.invalid/stub.gguf")!, expectedBytes: Int64(data.count), sizeLabel: "",
            expectedSHA256: sha256 ?? SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
            isDefault: false, supportedLanguages: ["en"])
    }
}

private enum MonotonicTime {
    static func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
}

private final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Double] = []
    private var mainThread = false

    func record(_ value: Double) {
        let onMain = Thread.isMainThread
        lock.withLock {
            recorded.append(value)
            mainThread = mainThread || onMain
        }
    }

    var values: [Double] { lock.withLock { recorded } }
    var sawMainThread: Bool { lock.withLock { mainThread } }
}

private final class StubModelProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var payload = Data()
    nonisolated(unsafe) static var chunkDelay: TimeInterval = 0
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var lastRange: String?
    nonisolated(unsafe) static var servedBytes = 0

    private let stopped = NSLock()
    private var isStopped = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let range = request.value(forHTTPHeaderField: "Range")
        Self.lastRange = range
        var start = 0
        if let range, range.hasPrefix("bytes="), let value = Int(range.dropFirst(6).dropLast()) { start = value }
        let body = Self.payload.suffix(from: start)
        let status = Self.status == 200 && start > 0 ? 206 : Self.status
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Length": "\(body.count)"])!
        let delay = Self.chunkDelay
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            guard (200..<300).contains(status) else {
                client?.urlProtocolDidFinishLoading(self)
                return
            }
            var index = body.startIndex
            while index < body.endIndex {
                if stopped.withLock({ isStopped }) { return }
                let end = min(index + 128 << 10, body.endIndex)
                client?.urlProtocol(self, didLoad: body[index..<end])
                Self.servedBytes += end - index
                index = end
                if delay > 0 { Thread.sleep(forTimeInterval: delay) }
            }
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {
        stopped.withLock { isStopped = true }
    }
}
