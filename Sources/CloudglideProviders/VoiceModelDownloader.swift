import CryptoKit
import Foundation

public enum VoiceModelDownloadError: Error, LocalizedError, Equatable {
    case httpStatus(Int)
    case invalidRange
    case checksumMismatch

    public var errorDescription: String? {
        switch self {
        case .httpStatus, .invalidRange: "Download failed. Try again."
        case .checksumMismatch: "Model checksum mismatch. Please retry."
        }
    }
}

/// Streams a voice model to disk from URLSession's delegate queue, so the network, file writes and
/// hashing never run on the caller's actor. An interrupted download keeps its `.part` file and
/// resumes with an HTTP range request; a prefix that cannot be resumed is discarded.
public enum VoiceModelDownloader {
    @concurrent
    @discardableResult
    public static func download(
        _ model: LocalVoiceModelOption,
        to destination: URL? = nil,
        configuration: URLSessionConfiguration = .default,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let destination = destination ?? model.localURL()
        let partial = destination.appendingPathExtension("part")
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)

        var hasher = SHA256()
        var offset: Int64 = 0
        let partialSize = (try? fileManager.attributesOfItem(atPath: partial.path)[.size] as? NSNumber)?.int64Value ?? 0
        if partialSize > 0 && partialSize <= model.expectedBytes {
            offset = try hashContents(of: partial, into: &hasher)
            if offset == model.expectedBytes {
                if hexDigest(hasher) == model.expectedSHA256 {
                    return try promote(partial, to: destination)
                }
                try? fileManager.removeItem(at: partial)
                offset = 0
                hasher = SHA256()
            }
        } else {
            try? fileManager.removeItem(at: partial)
        }

        var request = URLRequest(url: model.downloadURL)
        if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        let transfer = Transfer(file: partial, offset: offset, hasher: hasher,
                                expectedBytes: model.expectedBytes, progress: progress)
        let session = URLSession(configuration: configuration, delegate: transfer, delegateQueue: transfer.queue)
        defer { session.invalidateAndCancel() }

        let digest = try await transfer.run(session.dataTask(with: request))
        guard digest == model.expectedSHA256 else {
            try? fileManager.removeItem(at: partial)
            throw VoiceModelDownloadError.checksumMismatch
        }
        return try promote(partial, to: destination)
    }

    private static func promote(_ partial: URL, to destination: URL) throws -> URL {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.moveItem(at: partial, to: destination)
        return destination
    }

    fileprivate static func hexDigest(_ hasher: SHA256) -> String {
        hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func hashContents(of file: URL, into hasher: inout SHA256) throws -> Int64 {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var total: Int64 = 0
        while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            hasher.update(data: chunk)
            total += Int64(chunk.count)
        }
        return total
    }

    private final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        let queue: OperationQueue
        private let file: URL
        private let expectedBytes: Int64
        private let progress: @Sendable (Double) -> Void
        private var offset: Int64
        private var hasher: SHA256
        private var total: Int64 = 0
        private var lastPercent = -1
        private var handle: FileHandle?
        private var failure: Error?
        private let completion = NSLock()
        private var continuation: CheckedContinuation<String, Error>?
        private var result: Result<String, Error>?

        init(file: URL, offset: Int64, hasher: SHA256, expectedBytes: Int64, progress: @escaping @Sendable (Double) -> Void) {
            self.file = file
            self.offset = offset
            self.hasher = hasher
            self.expectedBytes = expectedBytes
            self.progress = progress
            queue = OperationQueue()
            queue.maxConcurrentOperationCount = 1
            queue.qualityOfService = .utility
            queue.name = "Cloudglide voice model download"
        }

        /// The terminal result may arrive before the continuation is registered (a task cancelled
        /// before it starts still reports completion), so whichever side comes second resumes it.
        func run(_ task: URLSessionDataTask) async throws -> String {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    let finished: Result<String, Error>? = completion.withLock {
                        if let result { return result }
                        self.continuation = continuation
                        return nil
                    }
                    if let finished {
                        continuation.resume(with: finished)
                    } else {
                        task.resume()
                    }
                }
            } onCancel: {
                task.cancel()
            }
        }

        private func finish(_ outcome: Result<String, Error>) {
            let waiting: CheckedContinuation<String, Error>? = completion.withLock {
                guard result == nil else { return nil }
                result = outcome
                defer { continuation = nil }
                return continuation
            }
            waiting?.resume(with: outcome)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            do {
                guard (200..<300).contains(status) else {
                    if status == 416 { try? FileManager.default.removeItem(at: file) }
                    throw VoiceModelDownloadError.httpStatus(status)
                }
                if status == 206 {
                    let contentRange = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Range")
                    guard offset > 0, Self.rangeStart(contentRange) == offset else {
                        try? FileManager.default.removeItem(at: file)
                        throw VoiceModelDownloadError.invalidRange
                    }
                } else {
                    offset = 0
                    hasher = SHA256()
                }
                if !FileManager.default.fileExists(atPath: file.path) {
                    FileManager.default.createFile(atPath: file.path, contents: nil)
                }
                let handle = try FileHandle(forWritingTo: file)
                try handle.truncate(atOffset: UInt64(offset))
                try handle.seekToEnd()
                self.handle = handle
                total = response.expectedContentLength > 0 ? offset + response.expectedContentLength : expectedBytes
                report()
                completionHandler(.allow)
            } catch {
                failure = error
                completionHandler(.cancel)
            }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard let handle, failure == nil else { return }
            do {
                try handle.write(contentsOf: data)
                hasher.update(data: data)
                offset += Int64(data.count)
                report()
            } catch {
                failure = error
                dataTask.cancel()
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let handle {
                do {
                    try handle.synchronize()
                } catch {
                    failure = failure ?? error
                }
                do {
                    try handle.close()
                } catch {
                    failure = failure ?? error
                }
            }
            handle = nil
            if let failure {
                finish(.failure(failure))
            } else if let error {
                finish(.failure((error as? URLError)?.code == .cancelled ? CancellationError() : error))
            } else {
                finish(.success(VoiceModelDownloader.hexDigest(hasher)))
            }
        }

        static func rangeStart(_ header: String?) -> Int64? {
            guard let header, header.hasPrefix("bytes "),
                  let dash = header.firstIndex(of: "-") else { return nil }
            return Int64(header[header.index(header.startIndex, offsetBy: 6)..<dash])
        }

        private func report() {
            let fraction = min(0.99, Double(offset) / Double(max(1, total)))
            let percent = Int(fraction * 100)
            guard percent > lastPercent else { return }
            lastPercent = percent
            progress(fraction)
        }
    }
}
