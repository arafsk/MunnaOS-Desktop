import Foundation

/// Reset (keep files): rebuild the root partition from the pinned base image, keep the GPT and
/// `home`, and leave a fresh config disk so the next boot reinstalls the desktop and recreates
/// the user (with the same password) over the existing home.
enum UbuntuReset {
    static let pendingName = "reset.disk"
    /// Overall progress share spent downloading (when the cached base image is missing or stale);
    /// the rest is the root rebuild.
    static let downloadShare = 0.45

    /// Rebuild a stopped disk. The base image is reused from `<disk>.zst` when it still matches
    /// the pinned manifest.
    static func reset(disk: String, manifest: UbuntuImageManifest, config: UbuntuConfigDisk.Config,
                      progress: ((Double) -> Void)? = nil) throws {
        let base = disk + ".zst"
        let image = try blockingAwait {
            try await UbuntuImage.download(manifest: manifest, to: base) { progress?($0 * downloadShare) }
        }
        try UbuntuDisk.resetRoot(path: disk, baseImage: image.path) {
            progress?(downloadShare + $0 * (1 - downloadShare))
        }
        try UbuntuConfigDisk.write(path: disk + ".config", config: config)
    }

    /// Settings queues a reset for the running VM; the supervisor applies it once the guest is off.
    static func queue(config: UbuntuConfigDisk.Config, runDir: String) throws {
        let path = (runDir as NSString).appendingPathComponent(pendingName)
        try UbuntuConfigDisk.write(path: path, config: config)
    }

    static func pending(runDir: String) -> UbuntuConfigDisk.Config? {
        let path = (runDir as NSString).appendingPathComponent(pendingName)
        return try? UbuntuConfigDisk.read(path: path)
    }

    static func clearPending(runDir: String) {
        try? FileManager.default.removeItem(atPath: (runDir as NSString).appendingPathComponent(pendingName))
    }

    /// `--reset-ubuntu PATH --image-manifest FILE --config JSON`: the same rewrite without a VM.
    static func run(path: String, manifestPath: String?, configJSON: String?) throws {
        guard let manifestPath else { throw OptionError("--reset-ubuntu requires --image-manifest FILE") }
        guard let configJSON else { throw OptionError("--reset-ubuntu requires --config JSON") }
        let manifest = try UbuntuImage.loadManifest(path: manifestPath)
        let config = try UbuntuConfigDisk.parse(json: configJSON)
        var last = -1
        try reset(disk: path, manifest: manifest, config: config) { fraction in
            let percent = Int((min(max(fraction, 0), 1) * 100).rounded())
            guard percent != last else { return }
            last = percent
            print("reset: \(percent)")
            fflush(stdout)
        }
        print("reset: \(path) rebuilt; home is kept")
        print("config: \(path).config")
    }
}
