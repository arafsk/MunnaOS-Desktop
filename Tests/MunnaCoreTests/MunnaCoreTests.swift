import XCTest
@testable import MunnaCore

final class MunnaCoreTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("munna-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        MunnaPaths.rootOverride = tmp
    }
    override func tearDownWithError() throws {
        MunnaPaths.rootOverride = nil
        try? FileManager.default.removeItem(at: tmp)
    }

    func testSparseImageIsBigLogicallySmallPhysically() throws {
        let url = tmp.appendingPathComponent("s.img")
        let size: UInt64 = 1024 * 1024 * 1024
        try DiskManager.createSparseImage(at: url, sizeBytes: size)
        XCTAssertEqual(try DiskManager.logicalBytes(of: url), size)
        XCTAssertLessThan(try DiskManager.allocatedBytes(of: url), 10 * 1024 * 1024)
        XCTAssertThrowsError(try DiskManager.createSparseImage(at: url, sizeBytes: size)) { error in
            XCTAssertEqual(error as? DiskError, .alreadyExists(url.path))
        }
    }

    func testExtendAndReadOnly() throws {
        let url = tmp.appendingPathComponent("e.img")
        try DiskManager.createSparseImage(at: url, sizeBytes: 1024 * 1024)
        try DiskManager.extend(url, to: 4 * 1024 * 1024)
        XCTAssertEqual(try DiskManager.logicalBytes(of: url), 4 * 1024 * 1024)
        XCTAssertFalse(DiskManager.isReadOnly(url))
        try DiskManager.markReadOnly(url)
        XCTAssertTrue(DiskManager.isReadOnly(url))
    }

    func testCloneFromTemplate() throws {
        let src = tmp.appendingPathComponent("template.img")
        try Data(repeating: 0xAB, count: 64 * 1024).write(to: src)
        let dst = tmp.appendingPathComponent("overlay.img")
        try DiskManager.clone(from: src, to: dst)
        XCTAssertEqual(try Data(contentsOf: dst), try Data(contentsOf: src))
        XCTAssertThrowsError(try DiskManager.clone(from: src, to: dst)) { error in
            XCTAssertEqual(error as? DiskError, .alreadyExists(dst.path))
        }
    }

    func testSha256KnownValues() throws {
        let abc = tmp.appendingPathComponent("abc.txt")
        try Data("abc".utf8).write(to: abc)
        XCTAssertEqual(try DiskManager.sha256(of: abc),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertNoThrow(try DiskManager.verify(abc, sha256: "BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD", expectedSize: 3))
        XCTAssertThrowsError(try DiskManager.verify(abc, sha256: "00")) { error in
            guard case DiskError.checksumMismatch = error else { return XCTFail("wrong error: \(error)") }
        }
        XCTAssertThrowsError(try DiskManager.verify(abc, sha256: try DiskManager.sha256(of: abc), expectedSize: 4)) { error in
            XCTAssertEqual(error as? DiskError, .sizeMismatch(expected: 4, actual: 3))
        }

        let empty = tmp.appendingPathComponent("empty.txt")
        try Data().write(to: empty)
        XCTAssertEqual(try DiskManager.sha256(of: empty),
                       "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")

        let million = tmp.appendingPathComponent("million-a.txt")
        try Data(repeating: 97, count: 1_000_000).write(to: million)
        XCTAssertEqual(try DiskManager.sha256(of: million),
                       "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")
    }

    func testProfileCreatesOverlayAndResetRemovesIt() throws {
        let p = try ProfileManager.ensureProfile(name: "t", baseImageID: "img-1", overlaySizeBytes: 64 * 1024 * 1024)
        XCTAssertTrue(FileManager.default.fileExists(atPath: p.overlay.path))
        XCTAssertEqual(try DiskManager.logicalBytes(of: p.overlay), 64 * 1024 * 1024)
        let info = ProfileManager.loadInfo(name: "t")
        XCTAssertEqual(info?.baseImageID, "img-1")
        XCTAssertEqual(info?.overlaySizeBytes, 64 * 1024 * 1024)

        // Calling ensure again must not wipe the overlay or recreate it.
        let marker = p.dir.appendingPathComponent("marker")
        try Data("keep".utf8).write(to: marker)
        let again = try ProfileManager.ensureProfile(name: "t", baseImageID: "img-1", overlaySizeBytes: 64 * 1024 * 1024)
        XCTAssertEqual(try Data(contentsOf: marker), Data("keep".utf8))
        XCTAssertEqual(try DiskManager.logicalBytes(of: again.overlay), 64 * 1024 * 1024)

        // Wrong base image is refused.
        XCTAssertThrowsError(try ProfileManager.ensureProfile(name: "t", baseImageID: "img-2", overlaySizeBytes: 64 * 1024 * 1024)) { error in
            XCTAssertEqual(error as? ProfileError, .baseImageMismatch(existing: "img-1", requested: "img-2"))
        }

        // Boot state files are removed by reset too.
        try Data("efi".utf8).write(to: p.efiVars)
        try Data("mid".utf8).write(to: p.machineIdentifier)
        try ProfileManager.resetOverlay(name: "t")
        XCTAssertFalse(FileManager.default.fileExists(atPath: p.overlay.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: p.efiVars.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: p.machineIdentifier.path))
        XCTAssertEqual(ProfileManager.loadInfo(name: "t")?.baseImageID, "img-1")

        // Next ensure creates a clean overlay again.
        let fresh = try ProfileManager.ensureProfile(name: "t", baseImageID: "img-1", overlaySizeBytes: 64 * 1024 * 1024)
        XCTAssertEqual(try DiskManager.logicalBytes(of: fresh.overlay), 64 * 1024 * 1024)

        XCTAssertThrowsError(try ProfileManager.ensureProfile(name: "../evil", baseImageID: "x")) { error in
            XCTAssertEqual(error as? ProfileError, .invalidName("../evil"))
        }
    }

    func testProfileWithTemplateClonesAndExtends() throws {
        let template = tmp.appendingPathComponent("template.img")
        try Data(repeating: 0x5A, count: 128 * 1024).write(to: template)
        let limit: UInt64 = 64 * 1024 * 1024
        let p = try ProfileManager.ensureProfile(name: "clone", baseImageID: "img-1",
                                                 overlaySizeBytes: limit, template: template)
        XCTAssertEqual(try DiskManager.logicalBytes(of: p.overlay), limit)
        XCTAssertLessThan(try DiskManager.allocatedBytes(of: p.overlay), 10 * 1024 * 1024)
        // The cloned bytes are still at the start of the file.
        let handle = try FileHandle(forReadingFrom: p.overlay)
        defer { try? handle.close() }
        let head = try handle.read(upToCount: 128 * 1024) ?? Data()
        XCTAssertEqual(head, try Data(contentsOf: template))
    }

    func testManifestDecodesAndValidates() throws {
        let hash = String(repeating: "a", count: 64)
        let json = """
        {"id":"x","distro":"ubuntu","version":"24.04","arch":"arm64","compression":"gzip",
         "parts":[{"url":"https://example.com/a","sha256":"\(hash)","size":1}],
         "imageSha256":"\(hash)","imageSize":2,"overlayDevice":"/dev/vdb","overlayTemplate":null}
        """
        let m = try BaseImageManifest.decode(from: Data(json.utf8))
        XCTAssertEqual(m.parts.count, 1)
        XCTAssertEqual(m.overlayDevice, "/dev/vdb")

        let badCompression = json.replacingOccurrences(of: "\"gzip\"", with: "\"zstd\"")
        XCTAssertThrowsError(try BaseImageManifest.decode(from: Data(badCompression.utf8))) { error in
            XCTAssertEqual(error as? ManifestError, .unsupportedCompression("zstd"))
        }
        let badHash = json.replacingOccurrences(of: "\"imageSha256\":\"\(hash)\"", with: "\"imageSha256\":\"11\"")
        XCTAssertThrowsError(try BaseImageManifest.decode(from: Data(badHash.utf8))) { error in
            XCTAssertEqual(error as? ManifestError, .invalidSHA256("image"))
        }
        let noParts = json.replacingOccurrences(of: "[{\"url\":\"https://example.com/a\",\"sha256\":\"\(hash)\",\"size\":1}]", with: "[]")
        XCTAssertThrowsError(try BaseImageManifest.decode(from: Data(noParts.utf8))) { error in
            XCTAssertEqual(error as? ManifestError, .noParts)
        }
    }

    func testAvailableSpaceReportsSomething() throws {
        let free = DiskManager.availableSpace(at: tmp)
        XCTAssertNotNil(free)
        if let free { XCTAssertGreaterThan(free, 0) }
    }
}
