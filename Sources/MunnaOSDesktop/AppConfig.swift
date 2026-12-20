import Foundation
import MunnaCore

/// Settings shared by the app.
enum AppConfig {
    /// GitHub owner/repo chosen by the owner (see DECISIONS.md).
    /// The special placeholders "OWNER"/"REPO" mean "not configured yet".
    static let defaultManifestURLString = "https://github.com/arafsk/MunnaOS-Desktop/releases/latest/download/manifest.json"

    /// Environment override for testing: MUNNA_MANIFEST_URL=https://...
    /// User override: the "Advanced" field on the welcome screen (stored in UserDefaults).
    static var manifestURL: URL? {
        if let env = ProcessInfo.processInfo.environment["MUNNA_MANIFEST_URL"],
           !env.isEmpty, let url = URL(string: env) {
            return url
        }
        if let saved = UserDefaults.standard.string(forKey: "manifestURL"),
           !saved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let url = URL(string: saved.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return url
        }
        guard !defaultManifestURLString.contains("/OWNER/"),
              !defaultManifestURLString.contains("/REPO/"),
              let url = URL(string: defaultManifestURLString) else { return nil }
        return url
    }

    /// App version from the bundle's Info.plist (e.g. "0.1.0").
    static var appVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.1.0"
    }

    /// Where the update check asks GitHub for the list of releases.
    /// Environment override for testing: MUNNA_RELEASES_URL=https://...
    static var releasesURL: URL {
        if let env = ProcessInfo.processInfo.environment["MUNNA_RELEASES_URL"],
           !env.isEmpty, let url = URL(string: env) {
            return url
        }
        return UpdateChecker.defaultReleasesURL
    }

    static let profileName = "default"
}
