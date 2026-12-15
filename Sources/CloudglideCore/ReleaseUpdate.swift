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

    // Unknown fields are ignored so that GitHub can extend its release metadata.
    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
            let size: Int
            let digest: String?
        }
        let tag_name: String
        let draft: Bool?
        let prerelease: Bool?
        let assets: [Asset]
    }

    /// Returns the update to offer, or nil when the feed has nothing newer that this build can install.
    /// Throws only for a feed that is not release metadata at all, a missing download, or a malformed checksum.
    public static func available(in data: Data, current: String,
                                 downloadBase: String = Self.downloadBase) throws -> Self? {
        guard let info = try? JSONDecoder().decode(Release.self, from: data) else { throw Failure.badMetadata }
        guard info.draft != true, info.prerelease != true else {
            log.info("Skipping release \(info.tag_name, privacy: .public): draft or prerelease")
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
        func asset(_ filename: String, max: Int) -> Release.Asset? {
            info.assets.first {
                $0.name == filename && $0.browser_download_url == base + filename && (1...max).contains($0.size)
            }
        }
        guard let image = asset(name, max: 256 * 1024 * 1024),
              let url = URL(string: image.browser_download_url) else { throw Failure.missingAsset }
        let checksum = asset(name + ".sha256", max: 4096).flatMap { URL(string: $0.browser_download_url) }
        let hash: String?
        if let digest = image.digest, digest.hasPrefix("sha256:") {
            hash = try parseDigest(String(digest.dropFirst(7)))
        } else {
            if let digest = image.digest {
                log.info("Ignoring unsupported asset digest \(digest.prefix(while: { $0 != ":" }), privacy: .public); using the checksum file")
            }
            guard checksum != nil else { throw Failure.missingAsset }
            hash = nil
        }
        return Self(version: version, imageURL: url, checksumURL: checksum, digest: hash, byteCount: image.size)
    }

    public static func parseDigest(_ text: String) throws -> String {
        guard text.utf8.count == 64, text.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            throw Failure.verification
        }
        return text.lowercased()
    }
}
