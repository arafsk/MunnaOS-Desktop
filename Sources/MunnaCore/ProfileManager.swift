import Foundation

public enum ProfileError: Error, Equatable, LocalizedError {
    case invalidName(String)
    case baseImageMismatch(existing: String, requested: String)

    public var errorDescription: String? {
        switch self {
        case .invalidName(let name):
            return "The profile name \"\(name)\" is not valid."
        case .baseImageMismatch(let existing, let requested):
            return "This profile was created with a different Linux image (\(existing), not \(requested)). Reset the system to use the new image."
        }
    }
}

public struct ProfileInfo: Codable, Equatable {
    public var baseImageID: String
    public var overlaySizeBytes: UInt64
    public var createdAt: Date
    public var updatedAt: Date

    public init(baseImageID: String, overlaySizeBytes: UInt64, createdAt: Date = Date(), updatedAt: Date = Date()) {
        self.baseImageID = baseImageID
        self.overlaySizeBytes = overlaySizeBytes
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct ProfilePaths {
    public let dir: URL
    public let overlay: URL
    public let efiVars: URL
    public let machineIdentifier: URL
    public let info: URL
}

/// A "profile" = one user's private changes: overlay disk + boot settings.
public enum ProfileManager {
    public static let defaultOverlaySize: UInt64 = 256 * 1024 * 1024 * 1024   // 256 GiB logical, ~0 real

    public static func validateName(_ name: String) throws {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        guard !name.isEmpty, name.count <= 64, name.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            throw ProfileError.invalidName(name)
        }
    }

    public static func paths(name: String) -> ProfilePaths {
        let dir = MunnaPaths.profileDir(name: name)
        return ProfilePaths(
            dir: dir,
            overlay: dir.appendingPathComponent("overlay.img"),
            efiVars: dir.appendingPathComponent("efi-vars.fd"),
            machineIdentifier: dir.appendingPathComponent("machine-id.bin"),
            info: dir.appendingPathComponent("profile.json")
        )
    }

    public static func loadInfo(name: String) -> ProfileInfo? {
        let url = MunnaPaths.profileInfo(name: name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ProfileInfo.self, from: data)
    }

    public static func saveInfo(_ info: ProfileInfo, name: String) throws {
        let url = MunnaPaths.profileInfo(name: name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(info).write(to: url, options: .atomic)
    }

    /// Creates the profile folder and overlay disk if they do not exist yet.
    /// - Parameter template: small pre-formatted ext4 image shipped in the GitHub Release.
    ///   If nil, a blank sparse file is created (the guest then needs to format it; see docs/03).
    public static func ensureProfile(name: String,
                                     baseImageID: String,
                                     overlaySizeBytes: UInt64 = defaultOverlaySize,
                                     template: URL? = nil) throws -> ProfilePaths {
        try validateName(name)
        let fm = FileManager.default
        let p = paths(name: name)
        try fm.createDirectory(at: p.dir, withIntermediateDirectories: true)

        if let existing = loadInfo(name: name) {
            if !existing.baseImageID.isEmpty, !baseImageID.isEmpty, existing.baseImageID != baseImageID {
                throw ProfileError.baseImageMismatch(existing: existing.baseImageID, requested: baseImageID)
            }
            if fm.fileExists(atPath: p.overlay.path), existing.overlaySizeBytes != overlaySizeBytes,
               overlaySizeBytes > existing.overlaySizeBytes {
                // The user increased the size limit: grow the logical file; the guest resizes ext4 at boot.
                try DiskManager.extend(p.overlay, to: overlaySizeBytes)
                var updated = existing
                updated.overlaySizeBytes = overlaySizeBytes
                updated.updatedAt = Date()
                try saveInfo(updated, name: name)
            }
        }

        if !fm.fileExists(atPath: p.overlay.path) {
            if let t = template, fm.fileExists(atPath: t.path) {
                try DiskManager.clone(from: t, to: p.overlay)
                if overlaySizeBytes > (try DiskManager.logicalBytes(of: p.overlay)) {
                    try DiskManager.extend(p.overlay, to: overlaySizeBytes)
                }
            } else {
                try DiskManager.createSparseImage(at: p.overlay, sizeBytes: overlaySizeBytes)
            }
            if loadInfo(name: name) == nil {
                try saveInfo(ProfileInfo(baseImageID: baseImageID, overlaySizeBytes: overlaySizeBytes), name: name)
            }
        } else if loadInfo(name: name) == nil {
            try saveInfo(ProfileInfo(baseImageID: baseImageID, overlaySizeBytes: overlaySizeBytes), name: name)
        }

        return p
    }

    /// "Reset system": delete the overlay and boot state so the next start is a clean system.
    public static func resetOverlay(name: String) throws {
        try validateName(name)
        let fm = FileManager.default
        let p = paths(name: name)
        for url in [p.overlay, p.efiVars, p.machineIdentifier] where fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
        if var info = loadInfo(name: name) {
            info.updatedAt = Date()
            try? saveInfo(info, name: name)
        }
    }

    /// Deletes the whole profile folder (overlay, boot state and settings).
    public static func deleteProfile(name: String) throws {
        try validateName(name)
        let dir = MunnaPaths.profileDir(name: name)
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
    }
}
