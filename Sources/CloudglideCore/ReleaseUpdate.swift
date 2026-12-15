import Foundation
import os

/// Accept only production releases for the signed Apple Silicon application.
///
/// The feed is GitHub's latest release, which never contains drafts or prereleases. Versions
/// follow Semantic Versioning 2.0.0, so a build such as 0.7.0-rc.1 is older than 0.7.0 and
/// newer than 0.6.0. Only a stable `vMAJOR.MINOR.PATCH` tag is ever offered. Any other tag,
/// or a running version that cannot be parsed, is logged and treated as "no update" rather
/// than as an error, so a feed entry this build does not understand can never block it.
public struct ReleaseUpdate: Sendable {
    public static let automaticPreference = "automaticallyInstallStableReleases"
    public static let latestURL = URL(string: "https://api.github.com/repos/zqkra/cloudglide/releases/latest")!
    public static let downloadBase = "https://github.com/zqkra/cloudglide/releases/download/"
    private static let log = Logger(subsystem: "dev.cloudglide.desktop", category: "updates")
    public let version: String
    public let imageURL: URL
    public let checksumURL: URL?
    public let digest: String?
    public let byteCount: Int

    public enum Failure: Error, LocalizedError {
        case badMetadata, missingAsset, verification, install
        public var errorDescription: String? {
            switch self {
            case .badMetadata: "Cloudglide couldn’t check for updates right now. Try again later."
            case .missingAsset: "The signed Mac download is not available yet. Try again later."
            case .verification: "Cloudglide could not verify this update. The download was discarded."
            case .install: "Cloudglide could not install this update. Check permissions and free space."
            }
        }
    }

    // Only `tag_name` is required. Unknown fields are ignored and a field or asset of an
    // unexpected shape reads as absent, so a change to metadata this build does not use, or to
    // an unrelated asset, cannot turn an ineligible release into an error.
    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String?
            let browser_download_url: String?
            let size: Int?
            /// Nil when absent or null; an empty string when present but not a string.
            let digest: String?

            private enum CodingKeys: String, CodingKey { case name, browser_download_url, size, digest }

            init(from decoder: any Decoder) throws {
                let fields = try? decoder.container(keyedBy: CodingKeys.self)
                name = try? fields?.decode(String.self, forKey: .name)
                browser_download_url = try? fields?.decode(String.self, forKey: .browser_download_url)
                size = try? fields?.decode(Int.self, forKey: .size)
                if let fields, fields.contains(.digest), (try? fields.decodeNil(forKey: .digest)) == false {
                    digest = (try? fields.decode(String.self, forKey: .digest)) ?? ""
                } else {
                    digest = nil
                }
            }
        }
        let tag_name: String
        /// True only when both flags are absent, null or false. A flag of another type is not trusted.
        let stable: Bool
        let assets: [Asset]

        private enum CodingKeys: String, CodingKey { case tag_name, draft, prerelease, assets }

        init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            tag_name = try fields.decode(String.self, forKey: .tag_name)
            func isFalse(_ key: CodingKeys) -> Bool {
                guard fields.contains(key), (try? fields.decodeNil(forKey: key)) == false else { return true }
                return (try? fields.decode(Bool.self, forKey: key)) == false
            }
            stable = isFalse(.draft) && isFalse(.prerelease)
            assets = (try? fields.decode([Asset].self, forKey: .assets)) ?? []
        }
    }

    /// Returns the update to offer, or nil when the feed has nothing newer that this build can install.
    /// Throws only for a feed that is not release metadata at all, a missing download, or a malformed checksum.
    public static func available(in data: Data, current: String,
                                 downloadBase: String = Self.downloadBase) throws -> Self? {
        guard let info = try? JSONDecoder().decode(Release.self, from: data) else { throw Failure.badMetadata }
        guard info.stable else {
            log.info("Skipping release \(info.tag_name, privacy: .public): draft, prerelease or unreadable flags")
            return nil
        }
        let tag = info.tag_name
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard let running = SemanticVersion(current) else {
            log.error("Skipping the update check: running version \(current, privacy: .public) is not Semantic Versioning")
            return nil
        }
        guard let latest = SemanticVersion(version), !latest.isPrerelease, latest.build.isEmpty else {
            log.error("Skipping release \(tag, privacy: .public): not a stable vMAJOR.MINOR.PATCH tag")
            return nil
        }
        guard running < latest else { return nil }
        let name = "Cloudglide-\(version)-macos-arm64.dmg"
        let base = downloadBase + tag + "/"
        func asset(_ filename: String, max: Int) -> (url: URL, size: Int, digest: String?)? {
            for candidate in info.assets {
                guard candidate.name == filename, let link = candidate.browser_download_url, link == base + filename,
                      let size = candidate.size, (1...max).contains(size), let url = URL(string: link) else { continue }
                return (url, size, candidate.digest)
            }
            return nil
        }
        guard let image = asset(name, max: 256 * 1024 * 1024) else { throw Failure.missingAsset }
        let checksum = asset(name + ".sha256", max: 4096)?.url
        let hash: String?
        switch try digest(image.digest) {
        case .sha256(let value):
            hash = value
        case .unsupported(let algorithm):
            log.info("Ignoring unsupported asset digest \(algorithm, privacy: .public); using the checksum file")
            fallthrough
        case .absent:
            guard checksum != nil else { throw Failure.missingAsset }
            hash = nil
        }
        return Self(version: version, imageURL: image.url, checksumURL: checksum, digest: hash, byteCount: image.size)
    }

    private enum Digest { case absent, sha256(String), unsupported(String) }

    /// Reads GitHub's `algorithm:value` asset digest. A SHA-256 value must be well formed, another
    /// well-formed algorithm defers to the checksum file, and anything else is a verification failure.
    private static func digest(_ text: String?) throws -> Digest {
        guard let text else { return .absent }
        let parts = text.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2,
              !parts[0].isEmpty, parts[0].utf8.allSatisfy({ (0x61...0x7A).contains($0) || (0x30...0x39).contains($0) || $0 == 0x2D }),
              !parts[1].isEmpty, parts[1].utf8.allSatisfy({ (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) ||
                  (0x61...0x7A).contains($0) || $0 == 0x2B || $0 == 0x2F || $0 == 0x3D || $0 == 0x2D || $0 == 0x5F })
        else { throw Failure.verification }
        if parts[0] == "sha256" { return .sha256(try parseDigest(String(parts[1]))) }
        return .unsupported(String(parts[0]))
    }

    public static func parseDigest(_ text: String) throws -> String {
        guard text.utf8.count == 64, text.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            throw Failure.verification
        }
        return text.lowercased()
    }
}
