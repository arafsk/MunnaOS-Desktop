import Foundation

/// Base-image install: download and verify the pinned image, write a fresh sparse GPT disk,
/// and leave the transient first-boot config disk next to it. Shared by the CLI
/// (`--install-ubuntu`) and the in-app installer (`InstallWindow`); booting the VM stays with
/// the caller.
enum UbuntuInstall {
    enum Step: Equatable {
        case download
        case check
        case write
    }

    struct Installed: Equatable {
        let disk: String
        let config: String
    }

    /// Prepare `diskPath` and `<diskPath>.config`. A failure (or cancellation) leaves no disk:
    /// both files are written as `.installing` temporaries and moved into place last.
    static func prepare(diskPath: String, manifest: UbuntuImageManifest, config: UbuntuConfigDisk.Config,
                        rootGiB: Int, homeGiB: Int, force: Bool,
                        progress: @escaping (Step, Double) -> Void) async throws -> Installed {
        if FileManager.default.fileExists(atPath: diskPath), !force {
            throw OptionError("\(diskPath) already exists; pass --force to replace it")
        }

        // The verified compressed image stays beside the disk so a reset can rebuild root
        // without downloading it again.
        let base = diskPath + ".zst"
        let configPath = diskPath + ".config"
        let staging = diskPath + ".installing"
        let stagingConfig = configPath + ".installing"
        defer {
            try? FileManager.default.removeItem(atPath: staging)
            try? FileManager.default.removeItem(atPath: stagingConfig)
        }

        // Download first: a failed or poisoned download must leave no disk behind.
        let image = try await UbuntuImage.download(manifest: manifest, to: base) { progress(.download, $0) }
        progress(.check, 1)
        try Task.checkCancellation()

        try UbuntuImage.write(base: image.path, to: staging, rootGiB: rootGiB, homeGiB: homeGiB) {
            progress(.write, $0)
        }
        try Task.checkCancellation()
        try UbuntuConfigDisk.write(path: stagingConfig, config: config)

        if FileManager.default.fileExists(atPath: diskPath) {
            try FileManager.default.removeItem(atPath: diskPath)
        }
        if FileManager.default.fileExists(atPath: configPath) {
            try FileManager.default.removeItem(atPath: configPath)
        }
        try FileManager.default.moveItem(atPath: staging, toPath: diskPath)
        try FileManager.default.moveItem(atPath: stagingConfig, toPath: configPath)
        return Installed(disk: diskPath, config: configPath)
    }

    /// Command line: same work, `install: <pct>` lines, then exit.
    static func install(path: String, manifestPath: String?, configJSON: String?,
                        rootGiB: Int, homeGiB: Int, force: Bool) throws {
        guard let manifestPath else { throw OptionError("--install-ubuntu requires --image-manifest FILE") }
        guard let configJSON else { throw OptionError("--install-ubuntu requires --config JSON") }
        let manifest = try UbuntuImage.loadManifest(path: manifestPath)
        let config = try UbuntuConfigDisk.parse(json: configJSON)

        var lastPercent = -1
        func report(_ fraction: Double) {
            let percent = Int((min(max(fraction, 0), 1) * 100).rounded())
            guard percent != lastPercent else { return }
            lastPercent = percent
            print("install: \(percent)")
            fflush(stdout)
        }

        report(0)
        let installed = try runBlocking {
            try await prepare(diskPath: path, manifest: manifest, config: config,
                              rootGiB: rootGiB, homeGiB: homeGiB, force: force) { step, fraction in
                switch step {
                case .download: report(fraction * 0.45)
                case .check: report(0.5)
                case .write: report(0.5 + fraction * 0.5)
                }
            }
        }
        report(1)
        print("installed: \(installed.disk) (root \(rootGiB) GiB + home \(homeGiB) GiB)")
        print("config: \(installed.config)")
    }

    /// Run an async body to completion from the synchronous CLI entry point.
    private static func runBlocking<T>(_ body: @escaping () async throws -> T) throws -> T {
        var result: Result<T, Error>!
        let done = DispatchSemaphore(value: 0)
        Task {
            do { result = .success(try await body()) } catch { result = .failure(error) }
            done.signal()
        }
        done.wait()
        return try result.get()
    }
}
