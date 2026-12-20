import Foundation

/// Settings shared by the app.
enum AppConfig {
    /// GitHub owner/repo chosen by the owner (see DECISIONS.md).
    /// The special placeholders "OWNER"/"REPO" mean "not configured yet".
    static let defaultManifestURLString = "https://github.com/arafsk/munnaos-images/releases/latest/download/manifest.json"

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

    static let profileName = "default"
}
