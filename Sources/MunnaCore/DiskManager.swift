import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum DiskError: Error, Equatable, LocalizedError {
    case alreadyExists(String)
    case createFailed(String)
    case checksumMismatch(expected: String, actual: String)
    case sizeMismatch(expected: Int64, actual: Int64)
    case permissionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .alreadyExists(let path):
            return "A file already exists at \(path)."
        case .createFailed(let path):
            return "Could not create the file at \(path)."
        case .checksumMismatch(let expected, let actual):
            return "The download was damaged (checksum mismatch: expected \(expected.prefix(12))…, got \(actual.prefix(12))…)."
        case .sizeMismatch(let expected, let actual):
            return "The file has the wrong size (expected \(expected) bytes, got \(actual) bytes)."
        case .permissionFailed(let path):
            return "Could not change the permissions of \(path)."
        }
    }
}

/// Helpers for the sparse overlay disk and for verifying downloads.
public enum DiskManager {

    /// Creates an empty file whose *logical* size is `sizeBytes` but which uses
    /// almost no real disk space until data is written (a "sparse" file).
    public static func createSparseImage(at url: URL, sizeBytes: UInt64) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard !fm.fileExists(atPath: url.path) else { throw DiskError.alreadyExists(url.path) }
        guard fm.createFile(atPath: url.path, contents: nil) else { throw DiskError.createFailed(url.path) }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: sizeBytes)
    }

    /// Extends a file's logical size (used after cloning the small overlay template).
    public static func extend(_ url: URL, to sizeBytes: UInt64) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: sizeBytes)
    }

    public static func logicalBytes(of url: URL) throws -> UInt64 {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs[.size] as? NSNumber)?.uint64Value ?? 0
    }

    /// Real space used on disk (what grows over time).
    public static func allocatedBytes(of url: URL) throws -> UInt64 {
        #if canImport(Darwin)
        let v = try url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
        return UInt64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
        #else
        var st = stat()
        guard stat(url.path, &st) == 0 else { return 0 }
        return UInt64(max(0, st.st_blocks)) * 512
        #endif
    }

    /// Copy a file. On APFS this is an instant copy-on-write clone.
    public static func clone(from src: URL, to dst: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: src.path) else { throw DiskError.createFailed(src.path) }
        guard !fm.fileExists(atPath: dst.path) else { throw DiskError.alreadyExists(dst.path) }
        try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if canImport(Darwin)
        if clonefile(src.path, dst.path, 0) == 0 { return }
        #endif
        try fm.copyItem(at: src, to: dst)
    }

    /// Marks a file read-only so the base image can never be modified by accident.
    public static func markReadOnly(_ url: URL) throws {
        do {
            try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        } catch {
            throw DiskError.permissionFailed(url.path)
        }
    }

    public static func isReadOnly(_ url: URL) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let perms = attrs[.posixPermissions] as? NSNumber else { return false }
        return (perms.intValue & 0o222) == 0
    }

    public static func sha256(of url: URL) throws -> String {
        try SHA256File.hex(of: url)
    }

    public static func verify(_ url: URL, sha256 expected: String, expectedSize: Int64? = nil) throws {
        if let expectedSize {
            let actualSize = Int64(try logicalBytes(of: url))
            guard actualSize == expectedSize else {
                throw DiskError.sizeMismatch(expected: expectedSize, actual: actualSize)
            }
        }
        let actual = try sha256(of: url)
        guard actual.lowercased() == expected.lowercased() else {
            throw DiskError.checksumMismatch(expected: expected, actual: actual)
        }
    }

    /// Free space available for "important" writes (respects APFS purgeable space on macOS).
    /// Returns nil when the system cannot report it.
    public static func availableSpace(at url: URL) -> Int64? {
        #if canImport(Darwin)
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        if let capacity = values?.volumeAvailableCapacityForImportantUsage { return capacity }
        return nil
        #else
        var st = statvfs()
        guard statvfs(url.path, &st) == 0 else { return nil }
        return Int64(st.f_bavail) * Int64(st.f_frsize)
        #endif
    }
}
