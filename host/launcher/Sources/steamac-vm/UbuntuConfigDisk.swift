import Foundation

/// Transient first-boot payload: a raw disk (`/dev/vdb`) holding a magic,
/// a big-endian UInt32 JSON length, then the JSON. The guest installer reads
/// it once and the host deletes it after the first boot.
enum UbuntuConfigDisk {
    static let magic = Array("MUNNAOS1".utf8)
    static let maxJSON = 1 << 20

    struct Config: Equatable {
        var user: String
        var password: String
        var hostname: String
        var timezone: String
        var keymap: String
        var locale: String
        var testMarker: String?
    }

    static func data(for config: Config) throws -> Data {
        guard !config.user.isEmpty, !config.password.isEmpty else {
            throw OptionError("config disk: user and password are required")
        }
        var object: [String: String] = [
            "user": config.user,
            "password": config.password,
            "hostname": config.hostname,
            "timezone": config.timezone,
            "keymap": config.keymap,
            "locale": config.locale,
        ]
        if let marker = config.testMarker, !marker.isEmpty { object["test_marker"] = marker }
        let json = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        guard json.count > 0, json.count < maxJSON else {
            throw OptionError("config disk: JSON is too large")
        }
        var out = Data(magic)
        var length = UInt32(json.count).bigEndian
        withUnsafeBytes(of: &length) { out.append(contentsOf: $0) }
        out.append(json)
        return out
    }

    static func write(path: String, config: Config) throws {
        var payload = try data(for: config)
        // A block device the kernel can attach: at least one 4 KiB sector.
        if payload.count < 4096 { payload.append(Data(repeating: 0, count: 4096 - payload.count)) }
        try payload.write(to: URL(fileURLWithPath: path), options: .atomic)
        guard chmod(path, 0o600) == 0 else {
            throw OptionError("config disk: chmod \(path): \(String(cString: strerror(errno)))")
        }
    }

    static func read(path: String) throws -> Config {
        let raw = try Data(contentsOf: URL(fileURLWithPath: path))
        let header = magic.count + 4
        guard raw.count >= header, Array(raw.prefix(magic.count)) == magic else {
            throw OptionError("config disk: bad magic")
        }
        let length = raw.subdata(in: magic.count..<header).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        let size = Int(UInt32(bigEndian: length))
        guard size > 0, size < maxJSON, raw.count >= header + size else {
            throw OptionError("config disk: bad length")
        }
        let json = raw.subdata(in: header..<(header + size))
        guard let object = try JSONSerialization.jsonObject(with: json) as? [String: String] else {
            throw OptionError("config disk: invalid JSON")
        }
        return try config(from: object)
    }

    /// The CLI passes the same JSON inline (`--config`); it never touches the config disk.
    static func parse(json: String) throws -> Config {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
            throw OptionError("config: invalid JSON")
        }
        return try config(from: object)
    }

    private static func config(from object: [String: String]) throws -> Config {
        guard let user = object["user"], !user.isEmpty,
              let password = object["password"], !password.isEmpty else {
            throw OptionError("config: user and password are required")
        }
        return Config(user: user,
                      password: password,
                      hostname: object["hostname"] ?? "",
                      timezone: object["timezone"] ?? "",
                      keymap: object["keymap"] ?? "",
                      locale: object["locale"] ?? "",
                      testMarker: object["test_marker"])
    }
}

/// `--selftest-ubuntu-config`: round-trip the payload and reject a bad magic.
enum UbuntuConfigDiskSelfTest {
    static func run() {
        let dir = NSTemporaryDirectory() + "/munnaos-config-\(UUID().uuidString)"
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(atPath: dir) }
            let path = dir + "/config.disk"
            let config = UbuntuConfigDisk.Config(user: "munnaos", password: "secret",
                                                 hostname: "munnaos", timezone: "UTC",
                                                 keymap: "us", locale: "en_US.UTF-8",
                                                 testMarker: "marker")
            try UbuntuConfigDisk.write(path: path, config: config)
            guard try UbuntuConfigDisk.read(path: path) == config else { throw OptionError("round-trip mismatch") }

            try Data("XXXXXXXX".utf8).write(to: URL(fileURLWithPath: path))
            var rejected = false
            do { _ = try UbuntuConfigDisk.read(path: path) } catch { rejected = true }
            guard rejected else { throw OptionError("bad magic was accepted") }
            print("selftest-ubuntu-config: PASS")
            exit(0)
        } catch {
            print("selftest-ubuntu-config: FAIL \(error)")
            exit(1)
        }
    }
}
