import CryptoKit
import CZstd
import Darwin
import Foundation

/// The pinned base-image manifest (`UbuntuImage.json`) shipped with a release: where the
/// compressed image lives, the SHA256 the app must verify, and its logical size.
struct UbuntuImageManifest: Codable, Equatable {
    var release: String
    var url: String
    var sha256: String
    /// Uncompressed image size; the root partition must be at least this big.
    var bytes: UInt64

    func validate() throws {
        guard URL(string: url) != nil else { throw OptionError("image manifest: invalid url \(url)") }
        guard sha256.count == 64, sha256.allSatisfy(\.isHexDigit) else {
            throw OptionError("image manifest: sha256 must be 64 hex digits")
        }
        guard bytes > 0 else { throw OptionError("image manifest: bytes must be positive") }
    }
}

/// The base image: a resumable download verified by SHA256, then a sparse install that streams
/// the zstd frame straight into the root partition (zero blocks become holes).
enum UbuntuImage {
    static let blockSize = 1 << 20

    static func loadManifest(path: String) throws -> UbuntuImageManifest {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let manifest = try JSONDecoder().decode(UbuntuImageManifest.self, from: data)
        try manifest.validate()
        return manifest
    }

    /// The manifest bundled with a release, or the one next to a dev build's binary.
    static func pinnedManifest() throws -> UbuntuImageManifest {
        if let url = Bundle.main.url(forResource: "UbuntuImage", withExtension: "json"),
           let manifest = try? loadManifest(path: url.path) {
            return manifest
        }
        let binary = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        let sibling = binary.deletingLastPathComponent().appendingPathComponent("UbuntuImage.json")
        guard FileManager.default.fileExists(atPath: sibling.path) else {
            throw OptionError("image manifest: UbuntuImage.json is missing from the app")
        }
        return try loadManifest(path: sibling.path)
    }

    static func sha256(path: String) throws -> String {
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { throw OptionError("open \(path): \(String(cString: strerror(errno)))") }
        defer { close(fd) }
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: blockSize)
        while true {
            let n = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if n < 0 {
                if errno == EINTR { continue }
                throw OptionError("read \(path): \(String(cString: strerror(errno)))")
            }
            if n == 0 { break }
            buffer.withUnsafeBytes { hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0[0..<n])) }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Download `manifest.url` to `target`, resuming `<target>.part`, and verify its SHA256 before
    /// the file becomes usable. A hash mismatch deletes the partial; a network error keeps it.
    static func download(manifest: UbuntuImageManifest, to target: String,
                         progress: ((Double) -> Void)? = nil) async throws -> URL {
        try manifest.validate()
        guard let url = URL(string: manifest.url) else {
            throw OptionError("image manifest: invalid url \(manifest.url)")
        }
        let part = target + ".part"

        // A complete earlier download is reused; anything else starts over.
        if FileManager.default.fileExists(atPath: target) {
            if (try? sha256(path: target)) == manifest.sha256.lowercased() {
                return URL(fileURLWithPath: target)
            }
            try FileManager.default.removeItem(atPath: target)
        }

        do {
            if url.isFileURL {
                try copyFile(url, to: part, progress: progress)
            } else {
                try await stream(url, to: part, progress: progress)
            }
            let got = try sha256(path: part)
            guard got == manifest.sha256.lowercased() else {
                try? FileManager.default.removeItem(atPath: part)
                throw OptionError("image: SHA256 mismatch (got \(got), expected \(manifest.sha256))")
            }
        } catch is CancellationError {
            try? FileManager.default.removeItem(atPath: part) // an explicit cancel drops the partial
            throw CancellationError()
        }

        if FileManager.default.fileExists(atPath: target) {
            try FileManager.default.removeItem(atPath: target)
        }
        try FileManager.default.moveItem(atPath: part, toPath: target)
        progress?(1)
        return URL(fileURLWithPath: target)
    }

    /// Stream the decompressed image into the `root` partition of a fresh sparse GPT disk.
    /// Zero blocks advance the output offset without a write, so the disk keeps its holes.
    static func write(base: String, to path: String, rootGiB: Int, homeGiB: Int,
                      progress: ((Double) -> Void)? = nil) throws {
        let table = UbuntuDisk.table(rootGiB: rootGiB, homeGiB: homeGiB)
        guard let root = table.entry("root") else { throw OptionError("internal: no root partition") }

        let fd = open(path, O_RDWR | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else { throw OptionError("create \(path): \(String(cString: strerror(errno)))") }
        defer { close(fd) }

        guard ftruncate(fd, off_t(table.sectors * UbuntuDisk.sector)) == 0 else {
            throw OptionError("truncate \(path): \(String(cString: strerror(errno)))")
        }
        try GPT.pwriteAll(fd, table.backupBytes(), at: (table.sectors - 1 - GPT.entryArraySectors) * UbuntuDisk.sector)
        guard fsync(fd) == 0 else { throw OptionError("sync \(path): \(String(cString: strerror(errno)))") }

        let written = try decompress(base: base, into: fd, root: root, progress: progress)
        guard written > 0 else { throw OptionError("image: \(base) is empty") }
        guard fsync(fd) == 0 else { throw OptionError("sync \(path): \(String(cString: strerror(errno)))") }
        try GPT.pwriteAll(fd, table.primaryBytes(), at: 0)
        guard fsync(fd) == 0 else { throw OptionError("sync \(path): \(String(cString: strerror(errno)))") }
        progress?(1)
    }

    /// Stream the compressed base image into the open disk's `root` partition, skipping zero
    /// blocks, and return the uncompressed size. Shared by install (fresh disk) and reset.
    static func decompress(base: String, into fd: Int32, root: GPT.Entry,
                           progress: ((Double) -> Void)? = nil) throws -> UInt64 {
        let rootBytes = root.sectors * UbuntuDisk.sector
        let rootOffset = root.firstLBA * UbuntuDisk.sector

        let src = open(base, O_RDONLY)
        guard src >= 0 else { throw OptionError("open \(base): \(String(cString: strerror(errno)))") }
        defer { close(src) }

        let expected = frameContentSize(src)
        if let expected, expected > rootBytes {
            throw OptionError("\(base): \(expected) bytes does not fit the root partition")
        }

        let stream = czstd_stream_open()
        guard let stream else { throw OptionError("image: cannot allocate the zstd decoder") }
        defer { czstd_stream_close(stream) }

        var input = [UInt8](repeating: 0, count: blockSize)
        var output = [UInt8](repeating: 0, count: blockSize)
        var inputPos = 0
        var inputLen = 0
        var fileOffset: off_t = 0
        var eof = false
        var ended = false
        var written: UInt64 = 0

        while true {
            if inputPos >= inputLen {
                if eof { break }
                let n = input.withUnsafeMutableBytes { pread(src, $0.baseAddress, $0.count, fileOffset) }
                if n < 0 {
                    if errno == EINTR { continue }
                    throw OptionError("read \(base): \(String(cString: strerror(errno)))")
                }
                if n == 0 { eof = true; break }
                fileOffset += off_t(n)
                inputPos = 0
                inputLen = n
            }

            var srcUsed = 0
            var dstUsed = 0
            var finished: Int32 = 0
            let produced: Int = input.withUnsafeBytes { source in
                output.withUnsafeMutableBytes { destination in
                    czstd_stream_feed(stream,
                                      source.baseAddress!.advanced(by: inputPos), inputLen - inputPos, &srcUsed,
                                      destination.baseAddress, destination.count, &dstUsed, &finished)
                }
            }
            if produced < 0 { throw OptionError("image: \(base) is not a valid zstd frame") }
            inputPos += srcUsed

            if dstUsed > 0 {
                guard written + UInt64(dstUsed) <= rootBytes else {
                    throw OptionError("\(base): decompresses past the root partition")
                }
                if output[0..<dstUsed].contains(where: { $0 != 0 }) {
                    try output.withUnsafeBytes { raw in
                        try GPT.pwriteAll(fd, UnsafeRawBufferPointer(rebasing: raw[0..<dstUsed]),
                                          at: rootOffset + written)
                    }
                }
                written += UInt64(dstUsed)
                let total = expected ?? rootBytes
                progress?(total > 0 ? min(1, Double(written) / Double(total)) : 0)
            }

            if finished != 0 { ended = true; break }
            if srcUsed == 0 && dstUsed == 0 {
                throw OptionError("image: \(base) is a truncated zstd frame")
            }
        }
        guard ended else { throw OptionError("image: \(base) ended before the zstd frame did") }
        return written
    }

    // MARK: - Downloads

    /// `file://` source (tests and local installs): append from the partial's size.
    private static func copyFile(_ url: URL, to part: String, progress: ((Double) -> Void)?) throws {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let total = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        guard total > 0 else { throw OptionError("image: \(url.path) is empty") }
        var offset = fileSize(part)
        if offset > total {
            try FileManager.default.removeItem(atPath: part)
            offset = 0
        }
        if offset == total { progress?(1); return }
        if !FileManager.default.fileExists(atPath: part) {
            guard FileManager.default.createFile(atPath: part, contents: nil) else {
                throw OptionError("image: cannot create \(part)")
            }
        }

        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: URL(fileURLWithPath: part))
        defer { try? output.close() }
        try input.seek(toOffset: offset)
        try output.seek(toOffset: offset)

        while offset < total {
            try Task.checkCancellation()
            guard let chunk = try input.read(upToCount: blockSize), !chunk.isEmpty else { break }
            try output.write(contentsOf: chunk)
            offset += UInt64(chunk.count)
            progress?(Double(offset) / Double(total))
        }
        guard offset == total else { throw OptionError("image: \(url.path) ended after \(offset) bytes") }
        try output.synchronize()
    }

    /// HTTP(S) source: a `Range` request continues `<target>.part`.
    private static func stream(_ url: URL, to part: String,
                               progress: ((Double) -> Void)?) async throws {
        let downloader = ImageDownload(url: url, part: part, resumeFrom: fileSize(part), progress: progress)
        try await downloader.run()
    }

    private static func fileSize(_ path: String) -> UInt64 {
        var info = stat()
        guard stat(path, &info) == 0 else { return 0 }
        return UInt64(info.st_size)
    }

    private static func frameContentSize(_ fd: Int32) -> UInt64? {
        var header = [UInt8](repeating: 0, count: 18)
        let n = header.withUnsafeMutableBytes { pread(fd, $0.baseAddress, $0.count, 0) }
        guard n > 0 else { return nil }
        let size = header.withUnsafeBytes { czstd_frame_content_size($0.baseAddress, n) }
        return size > 0 ? UInt64(size) : nil
    }
}

/// One HTTP download with progress and resume; the delegate writes straight to disk.
private final class ImageDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let url: URL
    private let part: String
    private let resumeFrom: UInt64
    private let progress: ((Double) -> Void)?
    private var handle: FileHandle?
    private var start: UInt64 = 0
    private var received: UInt64 = 0
    private var total: UInt64 = 0
    private var done = false
    private var continuation: CheckedContinuation<Void, Error>?

    init(url: URL, part: String, resumeFrom: UInt64, progress: ((Double) -> Void)?) {
        self.url = url
        self.part = part
        self.resumeFrom = resumeFrom
        self.progress = progress
    }

    func run() async throws {
        var request = URLRequest(url: url)
        if resumeFrom > 0 { request.setValue("bytes=\(resumeFrom)-", forHTTPHeaderField: "Range") }
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 2 * 60 * 60
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        guard !done else { return }
        done = true
        try? handle?.close()
        handle = nil
        let continuation = self.continuation
        self.continuation = nil
        continuation?.resume(with: result)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard !done else { completionHandler(.cancel); return }
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            finish(.failure(OptionError("image: \(url.absoluteString) is not an HTTP response")))
            return
        }
        switch http.statusCode {
        case 200:
            start = 0
        case 206:
            start = resumeFrom
        case 416:
            // The partial already covers the asset; the SHA256 check decides whether it is right.
            completionHandler(.cancel)
            finish(.success(()))
            return
        default:
            completionHandler(.cancel)
            finish(.failure(OptionError("image: \(url.absoluteString) returned HTTP \(http.statusCode)")))
            return
        }
        do {
            if !FileManager.default.fileExists(atPath: part) {
                guard FileManager.default.createFile(atPath: part, contents: nil) else {
                    throw OptionError("image: cannot create \(part)")
                }
            }
            let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: part))
            if start == 0 { try handle.truncate(atOffset: 0) }
            try handle.seek(toOffset: start)
            self.handle = handle
            let length = http.expectedContentLength > 0 ? UInt64(http.expectedContentLength) : 0
            total = start + length
            if total > 0 { progress?(Double(start) / Double(total)) }
            completionHandler(.allow)
        } catch {
            completionHandler(.cancel)
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !done else { return }
        do {
            try handle?.write(contentsOf: data)
            received += UInt64(data.count)
            if total > 0 { progress?(min(1, Double(start + received) / Double(total))) }
        } catch {
            finish(.failure(error))
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard !done else { return }
        if let error {
            if (error as? URLError)?.code == .cancelled {
                finish(.failure(CancellationError()))
            } else {
                finish(.failure(error))
            }
            return
        }
        finish(.success(()))
    }
}

/// `--selftest-ubuntu-image`: compress a 16 MiB fixture, download it (resuming a partial
/// file), install it into a sparse 1 GiB/1 GiB disk, check the bytes and the holes, then
/// corrupt a byte and check that the SHA256 guard refuses it before any disk write.
enum UbuntuImageSelfTest {
    static func run() {
        let dir = NSTemporaryDirectory() + "/munnaos-image-\(UUID().uuidString)"
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(atPath: dir) }

            let logicalBytes = 16 << 20
            let raw = dir + "/fixture.img"
            let compressed = dir + "/fixture.img.zst"
            var image = Data(count: logicalBytes)
            image.withUnsafeMutableBytes { raw in
                let bytes = raw.bindMemory(to: UInt8.self)
                for i in 0..<(1 << 20) { bytes[i] = UInt8(truncatingIfNeeded: i &* 167 &+ 13) }
                for i in 0..<(1 << 20) {
                    bytes[logicalBytes - 1 - i] = UInt8(truncatingIfNeeded: i &* 89 &+ 7)
                }
            }
            try image.write(to: URL(fileURLWithPath: raw))
            try ZstdCLI.compress(raw, to: compressed)
            let manifest = UbuntuImageManifest(release: "test",
                                               url: "file://" + compressed,
                                               sha256: try UbuntuImage.sha256(path: compressed),
                                               bytes: UInt64(logicalBytes))

            // A partial download must resume instead of restarting.
            let target = dir + "/base.img.zst"
            let part = target + ".part"
            guard let compressedData = try? Data(contentsOf: URL(fileURLWithPath: compressed)) else {
                throw OptionError("selftest: cannot read \(compressed)")
            }
            try compressedData.prefix(1000).write(to: URL(fileURLWithPath: part))

            var fractions: [Double] = []
            let downloaded = try blockingAwait {
                try await UbuntuImage.download(manifest: manifest, to: target) { fractions.append($0) }
            }
            guard downloaded.path == target else { throw OptionError("download returned \(downloaded.path)") }
            guard !FileManager.default.fileExists(atPath: part) else {
                throw OptionError("resumed download left \(part) behind")
            }
            guard try UbuntuImage.sha256(path: target) == manifest.sha256 else {
                throw OptionError("downloaded image has the wrong SHA256")
            }
            guard fractions.last == 1 else {
                throw OptionError("download progress ended at \(fractions.last ?? -1)")
            }

            let disk = dir + "/disk.img"
            try UbuntuImage.write(base: target, to: disk, rootGiB: 1, homeGiB: 1)

            let table = try GPT.read(path: disk)
            guard table.entries.count == 2, let root = table.entry("root"), let home = table.entry("home") else {
                throw OptionError("expected root+home, got \(table.entries.map(\.name))")
            }
            guard root.firstLBA * UbuntuDisk.sector == UbuntuDisk.mib else {
                throw OptionError("root starts at \(root.firstLBA * 512), expected 1 MiB")
            }
            guard root.lastLBA + 1 == home.firstLBA else { throw OptionError("root/home are not adjacent") }

            let fd = open(disk, O_RDONLY)
            guard fd >= 0 else { throw OptionError("open \(disk)") }
            defer { close(fd) }
            let head = try GPT.preadAll(fd, 4096, at: root.firstLBA * UbuntuDisk.sector)
            guard head == Array(image.prefix(4096)) else {
                throw OptionError("image head differs at the root offset")
            }
            let tailOffset = root.firstLBA * UbuntuDisk.sector + UInt64(logicalBytes) - 4096
            let tail = try GPT.preadAll(fd, 4096, at: tailOffset)
            guard tail == Array(image.suffix(4096)) else {
                throw OptionError("image tail differs at the root offset")
            }
            let hole = try GPT.preadAll(fd, 4096, at: root.firstLBA * UbuntuDisk.sector + (1 << 20))
            guard hole.allSatisfy({ $0 == 0 }) else { throw OptionError("zero block was written") }

            var info = stat()
            guard stat(disk, &info) == 0 else {
                throw OptionError("stat \(disk): \(String(cString: strerror(errno)))")
            }
            let allocated = UInt64(info.st_blocks) * 512
            guard allocated < 8 << 20 else {
                throw OptionError("expected sparse holes, \(allocated) bytes allocated")
            }

            // A poisoned image must fail the hash check and leave no target or partial file.
            let corrupt = dir + "/corrupt.img.zst"
            var bytes = compressedData
            bytes[bytes.count / 2] ^= 0xFF
            try bytes.write(to: URL(fileURLWithPath: corrupt))
            let poisoned = UbuntuImageManifest(release: "test", url: "file://" + corrupt,
                                               sha256: manifest.sha256, bytes: manifest.bytes)
            let poisonedTarget = dir + "/poisoned.img.zst"
            var rejected = false
            do {
                _ = try blockingAwait { try await UbuntuImage.download(manifest: poisoned, to: poisonedTarget) }
            } catch { rejected = true }
            guard rejected else { throw OptionError("corrupt image passed the hash check") }
            guard !FileManager.default.fileExists(atPath: poisonedTarget),
                  !FileManager.default.fileExists(atPath: poisonedTarget + ".part") else {
                throw OptionError("corrupt image left a partial file")
            }

            print("selftest-ubuntu-image: PASS (\(logicalBytes >> 20) MiB image, \(allocated >> 10) KiB allocated)")
            exit(0)
        } catch {
            print("selftest-ubuntu-image: FAIL \(error)")
            exit(1)
        }
    }


    /// Self-test fixture compression: the app only decompresses, so the test uses the `zstd` CLI.
    private enum ZstdCLI {
        static func compress(_ source: String, to destination: String) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["zstd", "-3", "-q", "-f", source, "-o", destination]
            let errors = Pipe()
            process.standardError = errors
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                throw OptionError("fixture: zstd exited \(process.terminationStatus): \(text)")
            }
        }
    }
}
