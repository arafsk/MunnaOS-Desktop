import Foundation

public enum ManifestError: Error, Equatable, LocalizedError {
    case emptyField(String)
    case unsupportedCompression(String)
    case noParts
    case invalidSize(String)
    case invalidSHA256(String)
    case invalidURL(String)

    public var errorDescription: String? {
        switch self {
        case .emptyField(let field): return "The download list is missing \(field)."
        case .unsupportedCompression(let value): return "Unsupported compression format: \(value)."
        case .noParts: return "The download list has no image parts."
        case .invalidSize(let field): return "Invalid size for \(field)."
        case .invalidSHA256(let field): return "Invalid checksum for \(field)."
        case .invalidURL(let value): return "Invalid download address: \(value)."
        }
    }
}

/// Describes one downloadable base image. Must match docs/04-BASE-IMAGE-PIPELINE.md.
public struct BaseImageManifest: Codable, Equatable {
    public struct Part: Codable, Equatable {
        public let url: URL
        public let sha256: String
        public let size: Int64
        public init(url: URL, sha256: String, size: Int64) {
            self.url = url; self.sha256 = sha256; self.size = size
        }
    }

    public let id: String
    public let distro: String
    public let version: String
    public let arch: String
    public let compression: String          // "gzip"
    public let parts: [Part]
    public let imageSha256: String          // checksum of the decompressed image
    public let imageSize: Int64
    public let overlayDevice: String        // e.g. "/dev/vdb"
    public let overlayTemplate: Part?

    public init(id: String, distro: String, version: String, arch: String,
                compression: String, parts: [Part], imageSha256: String,
                imageSize: Int64, overlayDevice: String, overlayTemplate: Part?) {
        self.id = id; self.distro = distro; self.version = version; self.arch = arch
        self.compression = compression; self.parts = parts; self.imageSha256 = imageSha256
        self.imageSize = imageSize; self.overlayDevice = overlayDevice
        self.overlayTemplate = overlayTemplate
    }

    public static func decode(from data: Data) throws -> BaseImageManifest {
        let manifest = try JSONDecoder().decode(BaseImageManifest.self, from: data)
        try manifest.validate()
        return manifest
    }

    public func validate() throws {
        guard !id.isEmpty, !id.contains("/"), !id.contains("..") else { throw ManifestError.emptyField("id") }
        guard !distro.isEmpty else { throw ManifestError.emptyField("distro") }
        guard !version.isEmpty else { throw ManifestError.emptyField("version") }
        guard !arch.isEmpty else { throw ManifestError.emptyField("arch") }
        guard compression.lowercased() == "gzip" else {
            throw ManifestError.unsupportedCompression(compression)
        }
        guard !parts.isEmpty else { throw ManifestError.noParts }
        guard imageSize > 0 else { throw ManifestError.invalidSize("image") }
        guard Self.isSHA256(imageSha256) else { throw ManifestError.invalidSHA256("image") }
        guard !overlayDevice.isEmpty else { throw ManifestError.emptyField("overlayDevice") }
        for (index, part) in parts.enumerated() {
            guard part.size > 0 else { throw ManifestError.invalidSize("part \(index + 1)") }
            guard Self.isSHA256(part.sha256) else { throw ManifestError.invalidSHA256("part \(index + 1)") }
            try Self.validateURL(part.url)
        }
        if let template = overlayTemplate {
            guard template.size > 0 else { throw ManifestError.invalidSize("overlay template") }
            guard Self.isSHA256(template.sha256) else { throw ManifestError.invalidSHA256("overlay template") }
            try Self.validateURL(template.url)
        }
    }

    private static func validateURL(_ url: URL) throws {
        guard let scheme = url.scheme?.lowercased(),
              ["https", "http", "file"].contains(scheme) else {
            throw ManifestError.invalidURL(url.absoluteString)
        }
    }

    private static func isSHA256(_ value: String) -> Bool {
        guard value.count == 64 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57) ||
            (scalar.value >= 97 && scalar.value <= 102) ||
            (scalar.value >= 65 && scalar.value <= 70)
        }
    }
}
