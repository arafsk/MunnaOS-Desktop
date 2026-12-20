import Foundation

/// Where MunnaOS Desktop keeps its files on the Mac.
public enum MunnaPaths {
    public static let appName = "MunnaOS Desktop"

    /// Tests set this to a temporary folder so they never touch real data.
    public static var rootOverride: URL?

    public static var root: URL {
        if let o = rootOverride { return o }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(appName, isDirectory: true)
    }
    public static var images: URL { root.appendingPathComponent("images", isDirectory: true) }
    public static var users: URL { root.appendingPathComponent("users", isDirectory: true) }

    public static func baseDir(id: String) -> URL {
        images.appendingPathComponent(id, isDirectory: true)
    }
    public static func baseImage(id: String) -> URL {
        baseDir(id: id).appendingPathComponent("base.img")
    }
    public static func manifest(id: String) -> URL {
        baseDir(id: id).appendingPathComponent("manifest.json")
    }
    public static func overlayTemplate(id: String) -> URL {
        baseDir(id: id).appendingPathComponent("overlay-template.img")
    }
    public static func downloadsDir(id: String) -> URL {
        images.appendingPathComponent(".downloads-\(id)", isDirectory: true)
    }
    public static func profileDir(name: String) -> URL {
        users.appendingPathComponent(name, isDirectory: true)
    }
    public static func profileInfo(name: String) -> URL {
        profileDir(name: name).appendingPathComponent("profile.json")
    }
    /// Shared folder visible inside Linux at /mnt/macshare.
    public static var sharedFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("MunnaOS Shared", isDirectory: true)
    }
}
