import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import MunnaCore

final class UpdateCheckerTests: XCTestCase {
    override func tearDown() {
        MockURLProtocol.handler = nil
        super.tearDown()
    }

    private func mockConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return config
    }

    private func releaseJSON(tag: String, draft: Bool = false, prerelease: Bool = false,
                             assets: [(name: String, url: String)] = []) -> String {
        let assetJSON = assets.map {
            "{\"name\":\"\($0.name)\",\"browser_download_url\":\"\($0.url)\"}"
        }.joined(separator: ",")
        return """
        {"tag_name":"\(tag)","name":"Release \(tag)","body":"Notes for \(tag)",
         "html_url":"https://github.com/arafsk/MunnaOS-Desktop/releases/tag/\(tag)",
         "draft":\(draft),"prerelease":\(prerelease),"assets":[\(assetJSON)]}
        """
    }

    private func releasesData(_ items: [String]) -> Data {
        Data("[\(items.joined(separator: ","))]".utf8)
    }

    func testVersionParsingAndOrdering() {
        XCTAssertEqual(AppVersion("1")?.description, "1.0.0")
        XCTAssertEqual(AppVersion("1.2")?.description, "1.2.0")
        XCTAssertEqual(AppVersion("v0.10.3")?.description, "0.10.3")
        XCTAssertEqual(AppVersion("0.2.0-beta.1")?.description, "0.2.0")
        XCTAssertNil(AppVersion(""))
        XCTAssertNil(AppVersion("abc"))
        XCTAssertNil(AppVersion("1.2.3.4"))
        XCTAssertNil(AppVersion("1.x"))
        XCTAssertLessThan(AppVersion("0.9.9")!, AppVersion("0.10.0")!)
        XCTAssertLessThan(AppVersion("0.10.0")!, AppVersion("1.0.0")!)
        XCTAssertFalse(AppVersion("0.1.0")! < AppVersion("0.1.0")!)
    }

    func testVersionFromTag() {
        XCTAssertEqual(UpdateChecker.version(fromTag: "app-v0.2.0"), AppVersion("0.2.0"))
        XCTAssertEqual(UpdateChecker.version(fromTag: "APP-1.0"), AppVersion("1.0"))
        XCTAssertNil(UpdateChecker.version(fromTag: "base-20261220-1"))
        XCTAssertNil(UpdateChecker.version(fromTag: "app-v"))
    }

    func testLatestAppUpdatePicksNewestStableAppRelease() throws {
        let data = releasesData([
            releaseJSON(tag: "base-20261220-1", assets: [("manifest.json", "https://example.com/manifest.json")]),
            releaseJSON(tag: "app-v0.1.0"),
            releaseJSON(tag: "app-v0.9.0"),
            releaseJSON(tag: "app-v0.10.0", assets: [
                ("notes.txt", "https://example.com/notes.txt"),
                ("MunnaOS-Desktop.dmg", "https://example.com/MunnaOS-Desktop.dmg")
            ]),
            releaseJSON(tag: "app-v9.0.0", draft: true),
            releaseJSON(tag: "app-v8.0.0", prerelease: true)
        ])
        let releases = try JSONDecoder().decode([GitHubRelease].self, from: data)
        let update = try XCTUnwrap(UpdateChecker.latestAppUpdate(in: releases))
        XCTAssertEqual(update.version, AppVersion("0.10.0"))
        XCTAssertEqual(update.tag, "app-v0.10.0")
        XCTAssertEqual(update.title, "Release app-v0.10.0")
        XCTAssertEqual(update.notes, "Notes for app-v0.10.0")
        XCTAssertEqual(update.downloadURL?.absoluteString, "https://example.com/MunnaOS-Desktop.dmg")
        XCTAssertEqual(update.pageURL?.absoluteString,
                       "https://github.com/arafsk/MunnaOS-Desktop/releases/tag/app-v0.10.0")
    }

    func testLatestAppUpdateFallsBackToReleasePageWithoutDMG() throws {
        let data = releasesData([releaseJSON(tag: "app-v0.3.0")])
        let releases = try JSONDecoder().decode([GitHubRelease].self, from: data)
        let update = try XCTUnwrap(UpdateChecker.latestAppUpdate(in: releases))
        XCTAssertEqual(update.downloadURL?.absoluteString,
                       "https://github.com/arafsk/MunnaOS-Desktop/releases/tag/app-v0.3.0")
    }

    func testLatestAppUpdateIgnoresBaseImageReleasesOnly() throws {
        let data = releasesData([releaseJSON(tag: "base-20261220-1")])
        let releases = try JSONDecoder().decode([GitHubRelease].self, from: data)
        XCTAssertNil(UpdateChecker.latestAppUpdate(in: releases))
    }

    func testCheckForUpdateSendsOnlyVersionAndFindsUpdate() async throws {
        var seenRequest: URLRequest?
        let body = releasesData([
            releaseJSON(tag: "base-20261220-1"),
            releaseJSON(tag: "app-v0.2.0", assets: [("MunnaOS-Desktop.dmg", "https://example.com/app.dmg")])
        ])
        MockURLProtocol.handler = { request in
            seenRequest = request
            return MockURLProtocol.Stub(status: 200, headers: [:], body: body)
        }
        let url = URL(string: "https://api.github.com/repos/arafsk/MunnaOS-Desktop/releases?per_page=30")!
        let result = try await UpdateChecker.checkForUpdate(currentVersion: "0.1.0",
                                                           releasesURL: url,
                                                           retry: RetryPolicy(maxAttempts: 1),
                                                           sessionConfiguration: mockConfiguration())
        guard case .updateAvailable(let update) = result else {
            return XCTFail("expected an update, got \(result)")
        }
        XCTAssertEqual(update.version, AppVersion("0.2.0"))
        XCTAssertEqual(update.downloadURL?.absoluteString, "https://example.com/app.dmg")

        let request = try XCTUnwrap(seenRequest)
        XCTAssertEqual(request.url, url)
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "MunnaOS-Desktop/0.1.0")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
    }

    func testCheckForUpdateUpToDateAndNoAppReleases() async throws {
        let url = URL(string: "https://api.github.com/repos/arafsk/MunnaOS-Desktop/releases?per_page=30")!
        MockURLProtocol.handler = { _ in
            MockURLProtocol.Stub(status: 200, headers: [:],
                                 body: self.releasesData([self.releaseJSON(tag: "app-v0.1.0")]))
        }
        let same = try await UpdateChecker.checkForUpdate(currentVersion: "0.1.0",
                                                          releasesURL: url,
                                                          retry: RetryPolicy(maxAttempts: 1),
                                                          sessionConfiguration: mockConfiguration())
        XCTAssertEqual(same, .upToDate(current: AppVersion("0.1.0")!))

        let newer = try await UpdateChecker.checkForUpdate(currentVersion: "0.2.0",
                                                           releasesURL: url,
                                                           retry: RetryPolicy(maxAttempts: 1),
                                                           sessionConfiguration: mockConfiguration())
        XCTAssertEqual(newer, .upToDate(current: AppVersion("0.2.0")!))

        MockURLProtocol.handler = { _ in
            MockURLProtocol.Stub(status: 200, headers: [:],
                                 body: self.releasesData([self.releaseJSON(tag: "base-20261220-1")]))
        }
        let none = try await UpdateChecker.checkForUpdate(currentVersion: "0.1.0",
                                                          releasesURL: url,
                                                          retry: RetryPolicy(maxAttempts: 1),
                                                          sessionConfiguration: mockConfiguration())
        XCTAssertEqual(none, .upToDate(current: AppVersion("0.1.0")!))
    }

    func testCheckForUpdateErrors() async throws {
        let url = URL(string: "https://api.github.com/repos/arafsk/MunnaOS-Desktop/releases?per_page=30")!
        MockURLProtocol.handler = { _ in
            MockURLProtocol.Stub(status: 403, headers: [:], body: Data("{\"message\":\"rate limited\"}".utf8))
        }
        do {
            _ = try await UpdateChecker.checkForUpdate(currentVersion: "0.1.0",
                                                       releasesURL: url,
                                                       retry: RetryPolicy(maxAttempts: 1),
                                                       sessionConfiguration: mockConfiguration())
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? DownloadError, .badStatus(403))
        }

        MockURLProtocol.handler = { _ in
            MockURLProtocol.Stub(status: 200, headers: [:], body: Data("not json".utf8))
        }
        do {
            _ = try await UpdateChecker.checkForUpdate(currentVersion: "0.1.0",
                                                       releasesURL: url,
                                                       retry: RetryPolicy(maxAttempts: 1),
                                                       sessionConfiguration: mockConfiguration())
            XCTFail("expected a decoding error")
        } catch {
            XCTAssertTrue(error is DecodingError, "expected DecodingError, got \(error)")
        }

        do {
            _ = try await UpdateChecker.checkForUpdate(currentVersion: "not-a-version",
                                                       releasesURL: url,
                                                       retry: RetryPolicy(maxAttempts: 1),
                                                       sessionConfiguration: mockConfiguration())
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? UpdateCheckError, .invalidCurrentVersion("not-a-version"))
        }
    }

    func testCheckForUpdateRetriesTransientError() async throws {
        var calls = 0
        let body = releasesData([releaseJSON(tag: "app-v0.2.0")])
        MockURLProtocol.handler = { _ in
            calls += 1
            if calls == 1 {
                return MockURLProtocol.Stub(status: 503, headers: [:], body: Data())
            }
            return MockURLProtocol.Stub(status: 200, headers: [:], body: body)
        }
        let url = URL(string: "https://api.github.com/repos/arafsk/MunnaOS-Desktop/releases?per_page=30")!
        let result = try await UpdateChecker.checkForUpdate(currentVersion: "0.1.0",
                                                           releasesURL: url,
                                                           retry: RetryPolicy(maxAttempts: 3, initialDelay: 0, maxDelay: 0),
                                                           sessionConfiguration: mockConfiguration())
        XCTAssertEqual(calls, 2)
        guard case .updateAvailable(let update) = result else {
            return XCTFail("expected an update, got \(result)")
        }
        XCTAssertEqual(update.version, AppVersion("0.2.0"))
    }
}
