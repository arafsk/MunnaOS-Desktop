import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum InstallError: Error, Equatable, LocalizedError {
    case notEnoughSpace(needed: Int64, available: Int64)
    case unsupportedCompression(String)
    case gunzipFailed(code: Int32, message: String)
    case missingTool(String)
    case invalidImageSize(expected: Int64, actual: Int64)

    public var errorDescription: String? {
        switch self {
        case .notEnoughSpace(let needed, let available):
            let needGB = Double(needed) / 1_073_741_824
            let haveGB = Double(available) / 1_073_741_824
            return String(format: "Not enough free disk space. This needs about %.1f GB free, but only %.1f GB is available.", needGB, haveGB)
        case .unsupportedCompression(let value):
            return "Unsupported compression format: \(value)."
        case .gunzipFailed(let code, let message):
            let detail = message.isEmpty ? "" : ": \(message)"
            return "Could not unpack the downloaded image (gunzip exit code \(code))\(detail)."
        case .missingTool(let tool):
            return "The system tool \(tool) was not found."
        case .invalidImageSize(let expected, let actual):
            return "The unpacked image has the wrong size (expected \(expected) bytes, got \(actual) bytes)."
        }
    }
}

public enum InstallPhase: Equatable {
    case downloadingPart(index: Int, count: Int)
    case downloadingOverlayTemplate
    case decompressing
    case verifying
    case finished
}

public struct InstallStatus: Equatable {
    public let phase: InstallPhase
    public let bytesReceived: Int64
    public let totalBytes: Int64

    public init(phase: InstallPhase, bytesReceived: Int64, totalBytes: Int64) {
        self.phase = phase
        self.bytesReceived = bytesReceived
        self.totalBytes = totalBytes
    }

    public var fraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, max(0, Double(bytesReceived) / Double(totalBytes)))
    }
}

/// Runs `/bin/cat` + `gunzip` as a pipeline so split parts are decompressed
/// without first writing a second copy of the compressed image to disk.
enum GzipTool {
    static func findExecutable(_ candidates: [String]) throws -> URL {
        let fm = FileManager.default
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        // Fall back to searching PATH.
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        for dir in path.split(separator: ":") {
            for name in candidates.map({ URL(fileURLWithPath: String($0)).lastPathComponent }) {
                let full = "\(dir)/\(name)"
                if fm.isExecutableFile(atPath: full) { return URL(fileURLWithPath: full) }
            }
        }
        throw InstallError.missingTool(candidates.first ?? "gunzip")
    }

    static func gunzip(parts: [URL], to output: URL) throws {
        guard !parts.isEmpty else { throw InstallError.gunzipFailed(code: 1, message: "No image parts.") }
        let fm = FileManager.default
        try fm.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: output.path) { try fm.removeItem(at: output) }
        guard fm.createFile(atPath: output.path, contents: nil) else {
            throw DiskError.createFailed(output.path)
        }
        let outHandle = try FileHandle(forWritingTo: output)
        defer { try? outHandle.close() }

        let cat = Process()
        cat.executableURL = try findExecutable(["/bin/cat", "/usr/bin/cat"])
        cat.arguments = parts.map { $0.path }

        let gunzip = Process()
        gunzip.executableURL = try findExecutable(["/usr/bin/gunzip", "/bin/gunzip", "/usr/bin/gzip", "/bin/gzip"])
        let gunzipURL = gunzip.executableURL!
        gunzip.arguments = gunzipURL.lastPathComponent == "gzip" ? ["-dc"] : ["-c"]

        let pipe = Pipe()
        let errPipe = Pipe()
        cat.standardOutput = pipe
        cat.standardError = FileHandle.nullDevice
        gunzip.standardInput = pipe
        gunzip.standardOutput = outHandle
        gunzip.standardError = errPipe

        do {
            try cat.run()
            try gunzip.run()
        } catch {
            cat.terminate()
            gunzip.terminate()
            throw error
        }
        // Close our copy of the pipe's write end so gunzip sees EOF when cat exits.
        try? pipe.fileHandleForWriting.close()
        try? errPipe.fileHandleForWriting.close()

        cat.waitUntilExit()
        gunzip.waitUntilExit()
        let errData = (try? errPipe.fileHandleForReading.readToEnd()) ?? Data()
        let errText = String(data: errData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        try? errPipe.fileHandleForReading.close()

        if cat.terminationStatus != 0 {
            try? fm.removeItem(at: output)
            throw InstallError.gunzipFailed(code: cat.terminationStatus, message: errText.isEmpty ? "cat failed" : errText)
        }
        if gunzip.terminationStatus != 0 {
            try? fm.removeItem(at: output)
            throw InstallError.gunzipFailed(code: gunzip.terminationStatus, message: errText)
        }
    }

    static func gunzip(file: URL, to output: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: output.path) { try fm.removeItem(at: output) }
        guard fm.createFile(atPath: output.path, contents: nil) else {
            throw DiskError.createFailed(output.path)
        }
        let outHandle = try FileHandle(forWritingTo: output)
        defer { try? outHandle.close() }

        let gunzip = Process()
        let url = try findExecutable(["/usr/bin/gunzip", "/bin/gunzip", "/usr/bin/gzip", "/bin/gzip"])
        gunzip.executableURL = url
        gunzip.arguments = (url.lastPathComponent == "gzip" ? ["-dc"] : ["-c"]) + [file.path]
        let errPipe = Pipe()
        gunzip.standardOutput = outHandle
        gunzip.standardError = errPipe
        try gunzip.run()
        try? errPipe.fileHandleForWriting.close()
        gunzip.waitUntilExit()
        let errData = (try? errPipe.fileHandleForReading.readToEnd()) ?? Data()
        let errText = String(data: errData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        try? errPipe.fileHandleForReading.close()
        if gunzip.terminationStatus != 0 {
            try? fm.removeItem(at: output)
            throw InstallError.gunzipFailed(code: gunzip.terminationStatus, message: errText)
        }
    }
}

/// Downloads, verifies and unpacks a base image into MunnaPaths.images/<id>/.
public enum BaseImageInstaller {

    public static func install(manifest: BaseImageManifest,
                               retry: RetryPolicy = RetryPolicy(),
                               sessionConfiguration: URLSessionConfiguration = .ephemeral,
                               progress: ((InstallStatus) -> Void)? = nil) async throws -> URL {
        try manifest.validate()
        guard manifest.compression.lowercased() == "gzip" else {
            throw InstallError.unsupportedCompression(manifest.compression)
        }

        let fm = FileManager.default
        let baseDir = MunnaPaths.baseDir(id: manifest.id)
        let downloads = MunnaPaths.downloadsDir(id: manifest.id)
        try fm.createDirectory(at: baseDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: downloads, withIntermediateDirectories: true)

        let partBytes = manifest.parts.reduce(Int64(0)) { $0 + $1.size }
        let templateBytes = manifest.overlayTemplate?.size ?? 0
        let totalDownload = partBytes + templateBytes
        let needed = manifest.imageSize + totalDownload + 128 * 1024 * 1024
        if let available = DiskManager.availableSpace(at: baseDir), available < needed {
            throw InstallError.notEnoughSpace(needed: needed, available: available)
        }

        // 1. Download parts, resuming and verifying each one.
        var partURLs: [URL] = []
        var completed: Int64 = 0
        for (index, part) in manifest.parts.enumerated() {
            if Task.isCancelled { throw DownloadError.cancelled }
            let destination = downloads.appendingPathComponent(String(format: "part-%03d", index))
            let phase = InstallPhase.downloadingPart(index: index, count: manifest.parts.count)
            progress?(InstallStatus(phase: phase, bytesReceived: completed, totalBytes: totalDownload))
            try await Downloader.download(part.url,
                                          to: destination,
                                          expectedSHA256: part.sha256,
                                          expectedSize: part.size,
                                          retry: retry,
                                          sessionConfiguration: sessionConfiguration) { p in
                progress?(InstallStatus(phase: phase,
                                        bytesReceived: completed + p.bytesReceived,
                                        totalBytes: totalDownload))
            }
            partURLs.append(destination)
            completed += part.size
        }

        // 2. Download and unpack the small overlay template (optional in the schema).
        var templateURL: URL?
        if let template = manifest.overlayTemplate {
            let phase = InstallPhase.downloadingOverlayTemplate
            let gz = downloads.appendingPathComponent("overlay-template.img.gz")
            progress?(InstallStatus(phase: phase, bytesReceived: completed, totalBytes: totalDownload))
            try await Downloader.download(template.url,
                                          to: gz,
                                          expectedSHA256: template.sha256,
                                          expectedSize: template.size,
                                          retry: retry,
                                          sessionConfiguration: sessionConfiguration) { p in
                progress?(InstallStatus(phase: phase,
                                        bytesReceived: completed + p.bytesReceived,
                                        totalBytes: totalDownload))
            }
            let out = MunnaPaths.overlayTemplate(id: manifest.id)
            let tmp = out.appendingPathExtension("tmp")
            progress?(InstallStatus(phase: .decompressing, bytesReceived: totalDownload, totalBytes: totalDownload))
            try GzipTool.gunzip(file: gz, to: tmp)
            if fm.fileExists(atPath: out.path) { try fm.removeItem(at: out) }
            try fm.moveItem(at: tmp, to: out)
            templateURL = out
        }
        _ = templateURL

        // 3. Join + decompress the image parts into a temporary file.
        if Task.isCancelled { throw DownloadError.cancelled }
        let image = MunnaPaths.baseImage(id: manifest.id)
        let imageTmp = URL(fileURLWithPath: image.path + ".tmp")
        if fm.fileExists(atPath: imageTmp.path) { try fm.removeItem(at: imageTmp) }
        progress?(InstallStatus(phase: .decompressing, bytesReceived: totalDownload, totalBytes: totalDownload))
        do {
            try GzipTool.gunzip(parts: partURLs, to: imageTmp)
            if Task.isCancelled {
                try? fm.removeItem(at: imageTmp)
                throw DownloadError.cancelled
            }

            // 4. Verify the decompressed image before exposing it.
            progress?(InstallStatus(phase: .verifying, bytesReceived: totalDownload, totalBytes: totalDownload))
            let actualSize = Int64(try DiskManager.logicalBytes(of: imageTmp))
            guard actualSize == manifest.imageSize else {
                throw InstallError.invalidImageSize(expected: manifest.imageSize, actual: actualSize)
            }
            try DiskManager.verify(imageTmp, sha256: manifest.imageSha256, expectedSize: manifest.imageSize)

            if fm.fileExists(atPath: image.path) { try fm.removeItem(at: image) }
            try fm.moveItem(at: imageTmp, to: image)
            try DiskManager.markReadOnly(image)
        } catch {
            try? fm.removeItem(at: imageTmp)
            throw error
        }

        // 5. Save manifest.json next to the image.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: MunnaPaths.manifest(id: manifest.id), options: .atomic)

        // 6. Clean up the downloaded parts.
        try? fm.removeItem(at: downloads)

        progress?(InstallStatus(phase: .finished, bytesReceived: totalDownload, totalBytes: totalDownload))
        return image
    }

    /// Returns all base images that are fully installed (image + manifest present).
    public static func installedManifests() -> [BaseImageManifest] {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: MunnaPaths.images,
                                                     includingPropertiesForKeys: nil,
                                                     options: [.skipsHiddenFiles]) else { return [] }
        var result: [BaseImageManifest] = []
        for dir in dirs {
            let image = dir.appendingPathComponent("base.img")
            let manifestURL = dir.appendingPathComponent("manifest.json")
            guard fm.fileExists(atPath: image.path),
                  let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? BaseImageManifest.decode(from: data) else { continue }
            result.append(manifest)
        }
        return result.sorted { $0.id < $1.id }
    }

    public static func installedManifest(id: String) -> BaseImageManifest? {
        let image = MunnaPaths.baseImage(id: id)
        let manifestURL = MunnaPaths.manifest(id: id)
        guard FileManager.default.fileExists(atPath: image.path),
              let data = try? Data(contentsOf: manifestURL),
              let manifest = try? BaseImageManifest.decode(from: data) else { return nil }
        return manifest
    }
}
