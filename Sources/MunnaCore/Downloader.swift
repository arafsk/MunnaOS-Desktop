import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum DownloadError: Error, Equatable, LocalizedError {
    case badStatus(Int)
    case notHTTP
    case invalidResponse
    case incomplete(expected: Int64, actual: Int64)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .badStatus(let code):
            return "The download server answered with an error (HTTP \(code))."
        case .notHTTP:
            return "The download server sent an unexpected response."
        case .invalidResponse:
            return "The download server sent an incomplete response."
        case .incomplete(let expected, let actual):
            return "The download stopped early (expected \(expected) bytes, got \(actual))."
        case .cancelled:
            return "The download was cancelled."
        }
    }
}

public struct DownloadProgress: Equatable {
    public let bytesReceived: Int64
    public let totalBytes: Int64

    public init(bytesReceived: Int64, totalBytes: Int64) {
        self.bytesReceived = bytesReceived
        self.totalBytes = totalBytes
    }

    public var fraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, max(0, Double(bytesReceived) / Double(totalBytes)))
    }
}

public struct RetryPolicy: Equatable {
    public var maxAttempts: Int
    public var initialDelay: TimeInterval
    public var maxDelay: TimeInterval

    public init(maxAttempts: Int = 5, initialDelay: TimeInterval = 0.5, maxDelay: TimeInterval = 8) {
        self.maxAttempts = max(1, maxAttempts)
        self.initialDelay = max(0, initialDelay)
        self.maxDelay = max(initialDelay, maxDelay)
    }
}

/// Resumable downloader with progress reporting, retry with backoff, and SHA-256 verification.
public enum Downloader {

    public static func fetchManifest(from url: URL,
                                     retry: RetryPolicy = RetryPolicy(),
                                     sessionConfiguration: URLSessionConfiguration = .ephemeral) async throws -> BaseImageManifest {
        var attempt = 0
        var lastError: Error?
        while attempt < retry.maxAttempts {
            attempt += 1
            do {
                var request = URLRequest(url: url)
                request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
                request.timeoutInterval = 60
                let session = URLSession(configuration: sessionConfiguration)
                defer { session.finishTasksAndInvalidate() }
                let (data, response) = try await session.data(for: request)
                try check(response)
                return try BaseImageManifest.decode(from: data)
            } catch {
                lastError = error
                if attempt < retry.maxAttempts, isRetryable(error) {
                    try await sleepBeforeRetry(attempt: attempt, policy: retry)
                    continue
                }
                throw error
            }
        }
        throw lastError ?? DownloadError.invalidResponse
    }

    /// Downloads one file to `destination`, resuming from a `.partial` file when possible.
    /// Verifies the checksum (and size, if given) before moving the file into place.
    public static func download(_ url: URL,
                                to destination: URL,
                                expectedSHA256: String? = nil,
                                expectedSize: Int64? = nil,
                                retry: RetryPolicy = RetryPolicy(),
                                sessionConfiguration: URLSessionConfiguration = .ephemeral,
                                progress: ((DownloadProgress) -> Void)? = nil) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)

        if fm.fileExists(atPath: destination.path) {
            if let expectedSHA256,
               (try? DiskManager.verify(destination, sha256: expectedSHA256, expectedSize: expectedSize)) != nil {
                return
            }
            try? fm.removeItem(at: destination)
        }

        let partial = URL(fileURLWithPath: destination.path + ".partial")
        var attempt = 0
        var lastError: Error?

        while attempt < retry.maxAttempts {
            attempt += 1
            do {
                if Task.isCancelled { throw DownloadError.cancelled }

                var existing = Int64(0)
                if fm.fileExists(atPath: partial.path) {
                    existing = Int64((try? DiskManager.logicalBytes(of: partial)) ?? 0)
                }
                if let expectedSize, existing > expectedSize {
                    try? fm.removeItem(at: partial)
                    existing = 0
                }

                // If the partial file already has the full expected size, just verify it.
                if let expectedSize, existing == expectedSize, existing > 0 {
                    if let expectedSHA256 {
                        do {
                            try DiskManager.verify(partial, sha256: expectedSHA256, expectedSize: expectedSize)
                        } catch {
                            try? fm.removeItem(at: partial)
                            throw error
                        }
                    }
                } else {
                    var request = URLRequest(url: url)
                    request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
                    request.timeoutInterval = 60
                    if existing > 0 {
                        request.setValue("bytes=\(existing)-", forHTTPHeaderField: "Range")
                    }

                    let delegate = AttemptDelegate(partialURL: partial,
                                                   expectedTotal: expectedSize,
                                                   progress: progress)
                    let queue = OperationQueue()
                    queue.maxConcurrentOperationCount = 1
                    queue.name = "MunnaOS.Download"
                    let session = URLSession(configuration: sessionConfiguration,
                                             delegate: delegate,
                                             delegateQueue: queue)
                    defer { session.finishTasksAndInvalidate() }

                    let task = session.dataTask(with: request)
                    let result = try await withTaskCancellationHandler {
                        try await delegate.run(task)
                    } onCancel: {
                        task.cancel()
                    }
                    if let expectedSize, result != expectedSize {
                        throw DownloadError.incomplete(expected: expectedSize, actual: result)
                    }
                }

                if let expectedSHA256 {
                    try DiskManager.verify(partial, sha256: expectedSHA256, expectedSize: expectedSize)
                } else if let expectedSize {
                    let actual = Int64(try DiskManager.logicalBytes(of: partial))
                    guard actual == expectedSize else {
                        throw DownloadError.incomplete(expected: expectedSize, actual: actual)
                    }
                }

                if fm.fileExists(atPath: destination.path) {
                    try fm.removeItem(at: destination)
                }
                try fm.moveItem(at: partial, to: destination)
                return
            } catch {
                if let dl = error as? DownloadError, dl == .cancelled {
                    throw dl
                }
                if let urlError = error as? URLError, urlError.code == .cancelled {
                    throw DownloadError.cancelled
                }
                lastError = error
                if isChecksumOrSizeError(error) {
                    try? fm.removeItem(at: partial)
                    try? fm.removeItem(at: destination)
                }
                if case DownloadError.badStatus(416) = error {
                    try? fm.removeItem(at: partial)
                }
                if attempt < retry.maxAttempts, isRetryable(error) {
                    try await sleepBeforeRetry(attempt: attempt, policy: retry)
                    continue
                }
                throw error
            }
        }
        throw lastError ?? DownloadError.invalidResponse
    }

    private static func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw DownloadError.notHTTP }
        guard (200..<300).contains(http.statusCode) else { throw DownloadError.badStatus(http.statusCode) }
    }

    private static func isChecksumOrSizeError(_ error: Error) -> Bool {
        guard let disk = error as? DiskError else { return false }
        switch disk {
        case .checksumMismatch, .sizeMismatch: return true
        default: return false
        }
    }

    private static func isRetryable(_ error: Error) -> Bool {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled, .badURL, .unsupportedURL, .fileDoesNotExist, .noPermissionsToReadFile:
                return false
            default:
                return true
            }
        }
        if let dl = error as? DownloadError {
            switch dl {
            case .badStatus(let code):
                return code == 408 || code == 429 || (500...599).contains(code)
            case .notHTTP, .invalidResponse, .incomplete, .cancelled:
                return true
            }
        }
        if isChecksumOrSizeError(error) { return true }
        if let manifest = error as? ManifestError {
            _ = manifest
            return false
        }
        if error is DecodingError { return false }
        // File system errors (disk full, permissions) are not fixed by retrying.
        return false
    }

    private static func sleepBeforeRetry(attempt: Int, policy: RetryPolicy) async throws {
        let delay = min(policy.maxDelay, policy.initialDelay * pow(2, Double(max(0, attempt - 1))))
        if delay > 0 {
            try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
    }
}

/// Streams the response body straight into the partial file so large parts
/// (up to ~1.9 GB) never sit in memory.
private final class AttemptDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let partialURL: URL
    private let expectedTotal: Int64?
    private let progress: ((DownloadProgress) -> Void)?
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Int64, Error>?
    private var finished = false

    // Only touched on the serial delegate queue.
    private var handle: FileHandle?
    private var statusCode = 0
    private var startOffset: Int64 = 0
    private var received: Int64 = 0
    private var totalBytes: Int64 = -1

    init(partialURL: URL, expectedTotal: Int64?, progress: ((DownloadProgress) -> Void)?) {
        self.partialURL = partialURL
        self.expectedTotal = expectedTotal
        self.progress = progress
    }

    func run(_ task: URLSessionDataTask) async throws -> Int64 {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int64, Error>) in
            lock.lock()
            self.continuation = continuation
            lock.unlock()
            task.resume()
        }
    }

    private func finish(_ result: Result<Int64, Error>) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let cont = continuation
        continuation = nil
        lock.unlock()
        try? handle?.close()
        handle = nil
        cont?.resume(with: result)
    }

    func urlSession(_ session: URLSession,
                    dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        lock.lock()
        let alreadyFinished = finished
        lock.unlock()
        if alreadyFinished {
            completionHandler(.cancel)
            return
        }
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            finish(.failure(DownloadError.notHTTP))
            return
        }
        statusCode = http.statusCode
        guard statusCode == 200 || statusCode == 206 else {
            completionHandler(.cancel)
            finish(.failure(DownloadError.badStatus(statusCode)))
            return
        }
        do {
            let fm = FileManager.default
            try fm.createDirectory(at: partialURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if statusCode == 206 {
                if !fm.fileExists(atPath: partialURL.path) {
                    guard fm.createFile(atPath: partialURL.path, contents: nil) else {
                        throw DiskError.createFailed(partialURL.path)
                    }
                }
                let h = try FileHandle(forUpdating: partialURL)
                startOffset = Int64(try h.seekToEnd())
                handle = h
            } else {
                // Server ignored our Range header (or this is a fresh download): start over.
                if fm.fileExists(atPath: partialURL.path) {
                    try fm.removeItem(at: partialURL)
                }
                guard fm.createFile(atPath: partialURL.path, contents: nil) else {
                    throw DiskError.createFailed(partialURL.path)
                }
                handle = try FileHandle(forWritingTo: partialURL)
                startOffset = 0
            }

            if let contentRange = http.value(forHTTPHeaderField: "Content-Range"),
               let total = Self.parseTotal(fromContentRange: contentRange) {
                totalBytes = total
            } else if let length = http.value(forHTTPHeaderField: "Content-Length"),
                      let contentLength = Int64(length) {
                totalBytes = startOffset + contentLength
            } else if let expectedTotal {
                totalBytes = expectedTotal
            } else {
                totalBytes = -1
            }
            if let expectedTotal, expectedTotal > 0, totalBytes <= 0 {
                totalBytes = expectedTotal
            }
            progress?(DownloadProgress(bytesReceived: startOffset, totalBytes: totalBytes))
            completionHandler(.allow)
        } catch {
            completionHandler(.cancel)
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        let alreadyFinished = finished
        lock.unlock()
        if alreadyFinished { return }
        do {
            try handle?.write(contentsOf: data)
        } catch {
            dataTask.cancel()
            finish(.failure(error))
            return
        }
        received += Int64(data.count)
        progress?(DownloadProgress(bytesReceived: startOffset + received, totalBytes: totalBytes))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(.failure(error))
        } else if statusCode == 200 || statusCode == 206 {
            finish(.success(startOffset + received))
        } else {
            finish(.failure(DownloadError.invalidResponse))
        }
    }

    private static func parseTotal(fromContentRange header: String) -> Int64? {
        guard let slash = header.lastIndex(of: "/") else { return nil }
        let total = header[header.index(after: slash)...].trimmingCharacters(in: .whitespaces)
        return Int64(total)
    }
}
