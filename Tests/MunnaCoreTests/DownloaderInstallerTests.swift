import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import MunnaCore

/// Minimal URLProtocol mock so the downloader can be tested without a network.
final class MockURLProtocol: URLProtocol {
    struct Stub {
        let status: Int
        let headers: [String: String]
        let body: Data
        var failAfter: Int? = nil
    }
    static var handler: ((URLRequest) throws -> Stub)?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = MockURLProtocol.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        do {
            let stub = try handler(request)
            let response = HTTPURLResponse(url: request.url!,
                                           statusCode: stub.status,
                                           httpVersion: "HTTP/1.1",
                                           headerFields: stub.headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if let failAfter = stub.failAfter, failAfter < stub.body.count {
                client?.urlProtocol(self, didLoad: stub.body.prefix(failAfter))
                // Deliver the failure on a later turn: on macOS, failing
                // synchronously right after didLoad discards the loaded bytes
                // instead of passing them to the URLSessionDataDelegate.
                let client = self.client
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
                    client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
                }
                return
            }
            if !stub.body.isEmpty {
                client?.urlProtocol(self, didLoad: stub.body)
            }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class DownloaderInstallerTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("munna-dl-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        MunnaPaths.rootOverride = tmp
        MockURLProtocol.handler = nil
    }
    override func tearDownWithError() throws {
        MockURLProtocol.handler = nil
        MunnaPaths.rootOverride = nil
        try? FileManager.default.removeItem(at: tmp)
    }

    private func mockConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return config
    }

    private func patternData(count: Int) -> Data {
        // Deterministic pseudo-random bytes so gzip does not compress it to a single chunk.
        var data = Data(capacity: count)
        var state: UInt64 = 0x1234_5678_9abc_def0
        for _ in 0..<count {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            data.append(UInt8((state >> 33) & 0xff))
        }
        return data
    }

    private func writeTempFile(_ data: Data, name: String) throws -> URL {
        let url = tmp.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func gzipData(_ data: Data) throws -> Data {
        let input = try writeTempFile(data, name: "gz-input-\(UUID().uuidString).bin")
        let output = tmp.appendingPathComponent("gz-output-\(UUID().uuidString).gz")
        let proc = Process()
        if FileManager.default.isExecutableFile(atPath: "/usr/bin/gzip") {
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        } else if FileManager.default.isExecutableFile(atPath: "/bin/gzip") {
            proc.executableURL = URL(fileURLWithPath: "/bin/gzip")
        } else {
            throw XCTSkip("gzip not available")
        }
        proc.arguments = ["-c", input.path]
        _ = FileManager.default.createFile(atPath: output.path, contents: nil)
        let handle = try FileHandle(forWritingTo: output)
        proc.standardOutput = handle
        try proc.run()
        proc.waitUntilExit()
        try handle.close()
        XCTAssertEqual(proc.terminationStatus, 0)
        return try Data(contentsOf: output)
    }

    func testDownloaderDownloadsAndReportsProgress() async throws {
        let body = patternData(count: 512 * 1024)
        let sha = try DiskManager.sha256(of: try writeTempFile(body, name: "src.bin"))
        let dest = tmp.appendingPathComponent("out/downloaded.bin")
        let url = URL(string: "https://example.test/file.bin")!

        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.url, url)
            return MockURLProtocol.Stub(status: 200,
                                        headers: ["Content-Length": "\(body.count)"],
                                        body: body)
        }

        var progressEvents: [DownloadProgress] = []
        try await Downloader.download(url, to: dest, expectedSHA256: sha, expectedSize: Int64(body.count),
                                      retry: RetryPolicy(maxAttempts: 1, initialDelay: 0),
                                      sessionConfiguration: mockConfiguration()) { p in
            progressEvents.append(p)
        }
        XCTAssertEqual(try Data(contentsOf: dest), body)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path + ".partial"))
        XCTAssertTrue(progressEvents.contains { $0.bytesReceived == Int64(body.count) })
        XCTAssertEqual(progressEvents.last?.fraction, 1.0)

        // Second call with the same destination is a no-op (already verified).
        var called = false
        MockURLProtocol.handler = { _ in
            called = true
            return MockURLProtocol.Stub(status: 500, headers: [:], body: Data())
        }
        try await Downloader.download(url, to: dest, expectedSHA256: sha, expectedSize: Int64(body.count),
                                      retry: RetryPolicy(maxAttempts: 1, initialDelay: 0),
                                      sessionConfiguration: mockConfiguration())
        XCTAssertFalse(called)
    }

    func testDownloaderResumesWithRangeRequest() async throws {
        let body = patternData(count: 600 * 1024)
        let prefix = body.prefix(200 * 1024)
        let suffix = body.dropFirst(200 * 1024)
        let sha = try DiskManager.sha256(of: try writeTempFile(body, name: "src.bin"))
        let dest = tmp.appendingPathComponent("out/resumed.bin")
        try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(prefix).write(to: URL(fileURLWithPath: dest.path + ".partial"))

        let url = URL(string: "https://example.test/resumed.bin")!
        var requests = 0
        MockURLProtocol.handler = { request in
            requests += 1
            XCTAssertEqual(request.value(forHTTPHeaderField: "Range"), "bytes=\(prefix.count)-")
            return MockURLProtocol.Stub(status: 206,
                                        headers: ["Content-Length": "\(suffix.count)",
                                                  "Content-Range": "bytes \(prefix.count)-\(body.count - 1)/\(body.count)"],
                                        body: Data(suffix))
        }

        try await Downloader.download(url, to: dest, expectedSHA256: sha, expectedSize: Int64(body.count),
                                      retry: RetryPolicy(maxAttempts: 1, initialDelay: 0),
                                      sessionConfiguration: mockConfiguration())
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(try Data(contentsOf: dest), body)
    }

    func testDownloaderRetriesAfterDroppedConnection() async throws {
        let body = patternData(count: 400 * 1024)
        let sha = try DiskManager.sha256(of: try writeTempFile(body, name: "src.bin"))
        let dest = tmp.appendingPathComponent("out/retry.bin")
        let url = URL(string: "https://example.test/retry.bin")!
        let dropPoint = 150 * 1024

        var requests = 0
        MockURLProtocol.handler = { request in
            requests += 1
            if requests == 1 {
                // Send the first 150 KB, then drop the connection.
                return MockURLProtocol.Stub(status: 200,
                                            headers: ["Content-Length": "\(body.count)"],
                                            body: body,
                                            failAfter: dropPoint)
            }
            // The retry must ask for the remainder only.
            XCTAssertEqual(request.value(forHTTPHeaderField: "Range"), "bytes=\(dropPoint)-")
            let rest = body.dropFirst(dropPoint)
            return MockURLProtocol.Stub(status: 206,
                                        headers: ["Content-Length": "\(rest.count)",
                                                  "Content-Range": "bytes \(dropPoint)-\(body.count - 1)/\(body.count)"],
                                        body: Data(rest))
        }

        try await Downloader.download(url, to: dest, expectedSHA256: sha, expectedSize: Int64(body.count),
                                      retry: RetryPolicy(maxAttempts: 3, initialDelay: 0.01),
                                      sessionConfiguration: mockConfiguration())
        XCTAssertEqual(requests, 2)
        XCTAssertEqual(try Data(contentsOf: dest), body)
    }

    func testDownloaderRejectsBadChecksum() async throws {
        let body = patternData(count: 64 * 1024)
        let wrongHash = String(repeating: "0", count: 64)
        let dest = tmp.appendingPathComponent("out/bad.bin")
        let url = URL(string: "https://example.test/bad.bin")!
        MockURLProtocol.handler = { _ in
            MockURLProtocol.Stub(status: 200, headers: ["Content-Length": "\(body.count)"], body: body)
        }
        do {
            try await Downloader.download(url, to: dest, expectedSHA256: wrongHash, expectedSize: Int64(body.count),
                                          retry: RetryPolicy(maxAttempts: 1, initialDelay: 0),
                                          sessionConfiguration: mockConfiguration())
            XCTFail("expected checksum failure")
        } catch {
            guard case DiskError.checksumMismatch = error else {
                return XCTFail("wrong error: \(error)")
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path))
    }

    func testDownloaderReportsHTTPError() async throws {
        let dest = tmp.appendingPathComponent("out/404.bin")
        let url = URL(string: "https://example.test/missing.bin")!
        MockURLProtocol.handler = { _ in
            MockURLProtocol.Stub(status: 404, headers: [:], body: Data())
        }
        do {
            try await Downloader.download(url, to: dest,
                                          retry: RetryPolicy(maxAttempts: 2, initialDelay: 0.01),
                                          sessionConfiguration: mockConfiguration())
            XCTFail("expected 404")
        } catch {
            XCTAssertEqual(error as? DownloadError, .badStatus(404))
        }
    }

    func testFetchManifestDecodesAndRejectsBadJSON() async throws {
        let hash = String(repeating: "b", count: 64)
        let json = """
        {"id":"ubuntu-test","distro":"ubuntu","version":"24.04","arch":"arm64","compression":"gzip",
         "parts":[{"url":"https://example.test/a","sha256":"\(hash)","size":10}],
         "imageSha256":"\(hash)","imageSize":20,"overlayDevice":"/dev/vdb","overlayTemplate":null}
        """
        let manifestURL = URL(string: "https://example.test/release/manifest.json")!
        MockURLProtocol.handler = { _ in
            MockURLProtocol.Stub(status: 200,
                                 headers: ["Content-Type": "application/json"],
                                 body: Data(json.utf8))
        }
        let manifest = try await Downloader.fetchManifest(from: manifestURL,
                                                          retry: RetryPolicy(maxAttempts: 1, initialDelay: 0),
                                                          sessionConfiguration: mockConfiguration())
        XCTAssertEqual(manifest.id, "ubuntu-test")
        XCTAssertEqual(manifest.parts.count, 1)
        XCTAssertNil(manifest.overlayTemplate)

        // A 404 must not be retried when maxAttempts is 1 and must surface as an HTTP error.
        MockURLProtocol.handler = { _ in MockURLProtocol.Stub(status: 404, headers: [:], body: Data()) }
        do {
            _ = try await Downloader.fetchManifest(from: manifestURL,
                                                   retry: RetryPolicy(maxAttempts: 1, initialDelay: 0),
                                                   sessionConfiguration: mockConfiguration())
            XCTFail("expected 404")
        } catch {
            XCTAssertEqual(error as? DownloadError, .badStatus(404))
        }

        // Invalid JSON is reported as a decoding error (not retried).
        MockURLProtocol.handler = { _ in
            MockURLProtocol.Stub(status: 200, headers: [:], body: Data("not json".utf8))
        }
        do {
            _ = try await Downloader.fetchManifest(from: manifestURL,
                                                   retry: RetryPolicy(maxAttempts: 2, initialDelay: 0.01),
                                                   sessionConfiguration: mockConfiguration())
            XCTFail("expected decoding error")
        } catch {
            XCTAssertTrue(error is DecodingError, "wrong error: \(error)")
        }
    }

    func testGunzipBadDataFails() throws {
        let bad = try writeTempFile(Data("not a gzip file".utf8), name: "bad.gz")
        let out = tmp.appendingPathComponent("bad.img")
        XCTAssertThrowsError(try GzipTool.gunzip(parts: [bad], to: out)) { error in
            guard case InstallError.gunzipFailed = error else {
                return XCTFail("wrong error: \(error)")
            }
        }
    }

    func testBaseImageInstallerEndToEndWithMockNetwork() async throws {
        let imageData = patternData(count: 700 * 1024)
        let imageURL = try writeTempFile(imageData, name: "source.img")
        let imageSHA = try DiskManager.sha256(of: imageURL)
        let gz = try gzipData(imageData)

        let chunkSize = 256 * 1024
        var partData: [Data] = []
        var offset = 0
        while offset < gz.count {
            let end = min(gz.count, offset + chunkSize)
            partData.append(gz.subdata(in: offset..<end))
            offset = end
        }
        XCTAssertGreaterThanOrEqual(partData.count, 2)

        let templateData = patternData(count: 64 * 1024)
        let templateGZ = try gzipData(templateData)

        let manifestID = "test-image-1"
        let baseURL = "https://example.test/release"
        var parts: [BaseImageManifest.Part] = []
        var payloads: [String: Data] = [:]
        for (i, data) in partData.enumerated() {
            let name = "part-\(i)"
            let url = URL(string: "\(baseURL)/\(name)")!
            let file = try writeTempFile(data, name: "\(name).bin")
            parts.append(BaseImageManifest.Part(url: url, sha256: try DiskManager.sha256(of: file), size: Int64(data.count)))
            payloads["/release/\(name)"] = data
        }
        let templateURL = URL(string: "\(baseURL)/overlay-template.img.gz")!
        let templateFile = try writeTempFile(templateGZ, name: "template.gz")
        let templatePart = BaseImageManifest.Part(url: templateURL,
                                                  sha256: try DiskManager.sha256(of: templateFile),
                                                  size: Int64(templateGZ.count))
        payloads["/release/overlay-template.img.gz"] = templateGZ

        let manifest = BaseImageManifest(id: manifestID,
                                         distro: "ubuntu", version: "24.04", arch: "arm64",
                                         compression: "gzip", parts: parts,
                                         imageSha256: imageSHA, imageSize: Int64(imageData.count),
                                         overlayDevice: "/dev/vdb", overlayTemplate: templatePart)

        var seenPhases: [InstallPhase] = []
        MockURLProtocol.handler = { request in
            let path = request.url!.path
            guard let data = payloads[path] else {
                return MockURLProtocol.Stub(status: 404, headers: [:], body: Data())
            }
            return MockURLProtocol.Stub(status: 200,
                                        headers: ["Content-Length": "\(data.count)"],
                                        body: data)
        }

        let image = try await BaseImageInstaller.install(manifest: manifest,
                                                         retry: RetryPolicy(maxAttempts: 1, initialDelay: 0),
                                                         sessionConfiguration: mockConfiguration()) { status in
            if seenPhases.last != status.phase { seenPhases.append(status.phase) }
        }

        XCTAssertEqual(image.path, MunnaPaths.baseImage(id: manifestID).path)
        XCTAssertEqual(try Data(contentsOf: image), imageData)
        XCTAssertTrue(DiskManager.isReadOnly(image))
        XCTAssertEqual(try Data(contentsOf: MunnaPaths.overlayTemplate(id: manifestID)), templateData)
        XCTAssertTrue(FileManager.default.fileExists(atPath: MunnaPaths.manifest(id: manifestID).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: MunnaPaths.downloadsDir(id: manifestID).path))
        XCTAssertEqual(seenPhases.first, .downloadingPart(index: 0, count: parts.count))
        XCTAssertTrue(seenPhases.contains(.downloadingOverlayTemplate))
        XCTAssertTrue(seenPhases.contains(.decompressing))
        XCTAssertTrue(seenPhases.contains(.verifying))
        XCTAssertEqual(seenPhases.last, .finished)

        let installed = BaseImageInstaller.installedManifests()
        XCTAssertEqual(installed, [manifest])
        XCTAssertEqual(BaseImageInstaller.installedManifest(id: manifestID), manifest)
        XCTAssertNil(BaseImageInstaller.installedManifest(id: "nope"))
    }
}
