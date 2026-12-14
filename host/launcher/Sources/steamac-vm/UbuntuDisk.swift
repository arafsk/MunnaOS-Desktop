import Darwin
import Foundation

/// MunnaOS guest disk: one GPT with a fixed ext4 `root` partition (the Ubuntu base
/// image is copied into it) and a last `home` partition the guest formats on first
/// boot and the host grows later.
enum UbuntuDisk {
    static let typeLinux = UUID(uuidString: "0FC63DAF-8483-4772-8E79-3D69D8477DE4")!
    static let mib: UInt64 = 1 << 20
    static let sector: UInt64 = 512

    static func table(rootGiB: Int, homeGiB: Int) -> GPT {
        precondition(rootGiB > 0 && homeGiB > 0, "root and home must be positive")
        let rootSectors = UInt64(rootGiB) * 1024 * 1024 * 1024 / sector
        let homeSectors = UInt64(homeGiB) * 1024 * 1024 * 1024 / sector
        let start = mib / sector
        let entries = [
            GPT.Entry(type: typeLinux, uuid: UUID(), firstLBA: start,
                      lastLBA: start + rootSectors - 1, attributes: 0, name: "root"),
            GPT.Entry(type: typeLinux, uuid: UUID(), firstLBA: start + rootSectors,
                      lastLBA: start + rootSectors + homeSectors - 1, attributes: 0, name: "home"),
        ]
        return GPT(diskGUID: UUID(), sectors: start + rootSectors + homeSectors + mib / sector,
                   entries: entries)
    }

    /// Create `path` as a sparse GPT disk and copy the ext4 base image into `root`.
    static func create(path: String, baseImage: String, rootGiB: Int, homeGiB: Int, overwrite: Bool = false) throws {
        if !overwrite && FileManager.default.fileExists(atPath: path) {
            throw OptionError("\(path) already exists; pass --force to replace it")
        }
        let attrs = try FileManager.default.attributesOfItem(atPath: baseImage)
        let baseBytes = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        guard baseBytes > 0 else { throw OptionError("\(baseImage): empty base image") }

        let table = table(rootGiB: rootGiB, homeGiB: homeGiB)
        guard let root = table.entry("root") else { throw OptionError("internal: no root partition") }
        guard baseBytes <= root.sectors * sector else {
            throw OptionError("\(baseImage): \(baseBytes) bytes does not fit the \(rootGiB) GiB root partition")
        }

        let fd = open(path, O_RDWR | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else { throw OptionError("create \(path): \(String(cString: strerror(errno)))") }
        defer { close(fd) }

        let bytes = table.sectors * sector
        guard ftruncate(fd, off_t(bytes)) == 0 else {
            throw OptionError("truncate \(path): \(String(cString: strerror(errno)))")
        }
        try GPT.pwriteAll(fd, table.backupBytes(), at: (table.sectors - 1 - GPT.entryArraySectors) * sector)
        guard fsync(fd) == 0 else { throw OptionError("sync \(path): \(String(cString: strerror(errno)))") }
        try GPT.pwriteAll(fd, table.primaryBytes(), at: 0)
        guard fsync(fd) == 0 else { throw OptionError("sync \(path): \(String(cString: strerror(errno)))") }

        let src = open(baseImage, O_RDONLY)
        guard src >= 0 else { throw OptionError("open \(baseImage): \(String(cString: strerror(errno)))") }
        defer { close(src) }

        var offset: UInt64 = 0
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        while offset < baseBytes {
            let want = Int(min(UInt64(buffer.count), baseBytes - offset))
            let n = buffer.withUnsafeMutableBytes { pread(src, $0.baseAddress, want, off_t(offset)) }
            if n < 0 {
                if errno == EINTR { continue }
                throw OptionError("read \(baseImage): \(String(cString: strerror(errno)))")
            }
            if n == 0 { throw OptionError("\(baseImage): ended after \(offset) bytes") }
            try GPT.pwriteAll(fd, buffer, at: root.firstLBA * sector + offset)
            offset += UInt64(n)
        }
        guard fsync(fd) == 0 else { throw OptionError("sync \(path): \(String(cString: strerror(errno)))") }
    }

    /// Reset (keep files): rebuild only the `root` partition from `baseImage`. The GPT (and so
    /// every PARTUUID the guest mounts) and the `home` partition are left byte-for-byte alone.
    /// The disk is locked for the rewrite, which refuses while a VM is running.
    static func resetRoot(path: String, baseImage: String, progress: ((Double) -> Void)? = nil) throws {
        let fd = try DiskLock.lock(path, writable: true)
        defer { close(fd) }
        let table = try GPT.readStrict(fd: fd, path: path)
        guard table.entries.count == 2,
              let root = table.entry("root"), let home = table.entry("home"),
              table.entries.last?.name == "home",
              root.firstLBA == mib / sector,
              home.firstLBA == root.lastLBA + 1 else {
            throw OptionError("\(path): not a MunnaOS disk (root, then home); nothing was changed")
        }
        let rootBytes = root.sectors * sector

        // `baseImage` is the compressed release image; only the root partition is rewritten.
        let written = try UbuntuImage.decompress(base: baseImage, into: fd, root: root,
                                                 progress: progress.map { p in { p($0 * 0.9) } })
        // Everything after the base image was the old system (resized ext4, old files): free it.
        try discard(fd, from: root.firstLBA * sector + written, length: rootBytes - written)
        guard fsync(fd) == 0 else { throw OptionError("sync \(path): \(String(cString: strerror(errno)))") }
        progress?(1)
    }

    /// Free `length` bytes at `offset` on APFS (sparse, old data gone); zero them on volumes
    /// without hole punching (exFAT, network volumes) so no old system data survives.
    private static func discard(_ fd: Int32, from offset: UInt64, length: UInt64) throws {
        guard length > 0 else { return }
        var range = fpunchhole_t(fp_flags: 0, reserved: 0, fp_offset: off_t(offset), fp_length: off_t(length))
        if fcntl(fd, F_PUNCHHOLE, &range) == 0 { return }
        let zeros = [UInt8](repeating: 0, count: 1 << 20)
        var done: UInt64 = 0
        while done < length {
            let n = Int(min(UInt64(zeros.count), length - done))
            try zeros.withUnsafeBytes { raw in
                try GPT.pwriteAll(fd, UnsafeRawBufferPointer(rebasing: raw[0..<n]), at: offset + done)
            }
            done += UInt64(n)
        }
    }
}

/// `--selftest-ubuntu-disk`: writes a small disk, then checks the GPT and the copied bytes.
enum UbuntuDiskSelfTest {
    static func run() {
        let dir = NSTemporaryDirectory() + "/munnaos-selftest-\(UUID().uuidString)"
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(atPath: dir) }

            let base = dir + "/base.img"
            var data = Data(count: 4 << 20)
            data.withUnsafeMutableBytes { raw in
                if let p = raw.baseAddress { memset(p, 0xAB, raw.count) }
            }
            try data.write(to: URL(fileURLWithPath: base))

            let disk = dir + "/disk.img"
            try UbuntuDisk.create(path: disk, baseImage: base, rootGiB: 1, homeGiB: 1, overwrite: true)
            let table = try GPT.read(path: disk)
            guard table.entries.count == 2,
                  let root = table.entry("root"), let home = table.entry("home") else {
                throw OptionError("expected root+home, got \(table.entries.map(\.name))")
            }
            guard root.firstLBA * UbuntuDisk.sector == UbuntuDisk.mib else {
                throw OptionError("root starts at \(root.firstLBA * 512), expected 1 MiB")
            }
            guard root.lastLBA + 1 == home.firstLBA else { throw OptionError("root/home are not adjacent") }
            guard table.entries.last?.name == "home" else { throw OptionError("home is not last") }

            guard AppBundle.isDiskImage(disk) else { throw OptionError("AppBundle rejects the MunnaOS disk") }
            guard !AppBundle.isDiskImage(base) else { throw OptionError("AppBundle accepts a non-GPT base image") }

            let fd = open(disk, O_RDONLY)
            guard fd >= 0 else { throw OptionError("open \(disk)") }
            defer { close(fd) }
            let got = try GPT.preadAll(fd, 16, at: root.firstLBA * UbuntuDisk.sector)
            guard got.allSatisfy({ $0 == 0xAB }) else { throw OptionError("base image bytes missing at root offset") }

            print("selftest-ubuntu-disk: PASS (root \((root.sectors * 512) >> 30) GiB, home \((home.sectors * 512) >> 30) GiB)")
            exit(0)
        } catch {
            print("selftest-ubuntu-disk: FAIL \(error)")
            exit(1)
        }
    }
}
