import Foundation
import CloudglideCore

enum ReleaseUpdateTests {
    private enum Failure: Error { case invalidRelease }

    static func runAll() throws {
        try feedValidation()
        try semanticVersionParsing()
        try semanticVersionPrecedence()
        try releaseCandidates()
        try forwardCompatibility()
        try installedClientCompatibility()
    }

    private static let hash = String(repeating: "a1", count: 32)

    private static func feed(_ tag: String = "v0.10.0", _ repository: String = "zqkra/cloudglide",
                             prerelease: Bool? = false, draft: Bool? = false, digest: String? = nil,
                             sidecar: Bool = false, extra: [String: Any] = [:]) throws -> Data {
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let name = "Cloudglide-\(version)-macos-arm64.dmg"
        let url = "https://github.com/\(repository)/releases/download/\(tag)/\(name)"
        var image: [String: Any] = ["name": name, "browser_download_url": url, "size": 200]
        image["digest"] = digest
        var assets = [image]
        if sidecar {
            assets.append(["name": name + ".sha256", "browser_download_url": url + ".sha256", "size": 128])
        }
        var release: [String: Any] = ["tag_name": tag, "assets": assets]
        release["draft"] = draft
        release["prerelease"] = prerelease
        release.merge(extra) { _, new in new }
        return try JSONSerialization.data(withJSONObject: release)
    }

    private static func expectFailure(_ data: Data, current: String = "0.4.0", _ message: String) throws {
        do {
            _ = try ReleaseUpdate.available(in: data, current: current)
            throw Failure.invalidRelease
        } catch is ReleaseUpdate.Failure {
        } catch {
            throw TestFailure(message: message)
        }
    }

    private static func feedValidation() throws {
        let valid = try feed(digest: "sha256:" + hash)
        guard try ReleaseUpdate.available(in: valid, current: "0.9.9")?.digest == hash,
              try ReleaseUpdate.available(in: feed(sidecar: true), current: "0.4.0")?.checksumURL != nil,
              try ReleaseUpdate.available(in: valid, current: "0.10.0") == nil,
              try ReleaseUpdate.available(in: valid, current: "1.0.0") == nil,
              try ReleaseUpdate.available(in: feed(prerelease: true), current: "0.1.0") == nil,
              try ReleaseUpdate.available(in: feed(draft: true), current: "0.1.0") == nil else {
            throw Failure.invalidRelease
        }
        // A download that is missing, from another repository, named for another version or
        // carrying a malformed SHA-256 digest is still rejected.
        try expectFailure(try feed(), "A release without a digest or checksum file must be rejected")
        try expectFailure(try feed("v0.10.0", "someone/fork", sidecar: true), "Assets from another repository must be rejected")
        try expectFailure(try feed(digest: "sha256:bad", sidecar: true), "A malformed SHA-256 digest must be rejected")
        try expectFailure(Data("<html>rate limited</html>".utf8), "A response that is not release metadata must be reported")
        try expectFailure(try JSONSerialization.data(withJSONObject: ["message": "Not Found"]),
                          "An error object must be reported, not treated as a release")
    }

    private static func semanticVersionParsing() throws {
        let valid = ["0.0.0", "0.6.0", "1.2.3", "10.20.30", "0.7.0-rc.1", "1.0.0-alpha", "1.0.0-alpha.1",
                     "1.0.0-0.3.7", "1.0.0-x.7.z.92", "1.0.0-x-y-z.--", "1.0.0+20130313144700",
                     "1.0.0-beta+exp.sha.5114f85", "1.0.0+21AF26D3----117B344092BD", "2.0.0-rc.1+build.123"]
        for text in valid {
            guard let version = SemanticVersion(text) else { throw TestFailure(message: "\(text) should parse") }
            try expectEqual(version.description, text, "Formatting must round-trip")
        }
        let invalid = ["", "1", "1.2", "1.2.3.4", "v1.2.3", " 1.2.3", "1.2.3 ", "01.2.3", "1.02.3", "1.2.03",
                       "1.2.3-", "1.2.3+", "1.2.3-rc..1", "1.2.3-rc.01", "1.2.3-rc_1", "1.2.3+build..1",
                       "1.2.3-é", "-1.2.3", "1.-2.3", "1.2.3-rc.1+", "1.2.x", "1.2.3-rc.00", "00.1.2"]
        for text in invalid where SemanticVersion(text) != nil {
            throw TestFailure(message: "\(text.debugDescription) should not parse")
        }
        let candidate = try require(SemanticVersion("0.7.0-rc.12+7"))
        try expect(candidate.isPrerelease)
        try expectEqual([candidate.major, candidate.minor, candidate.patch], [0, 7, 0])
        try expectEqual(candidate.prerelease, [.alphanumeric("rc"), .numeric("12")])
        try expectEqual(candidate.build, ["7"])
        try expect(!(try require(SemanticVersion("0.7.0"))).isPrerelease)
    }

    private static func semanticVersionPrecedence() throws {
        // The example chain from section 11 of the specification, plus Cloudglide's release line.
        let chains = [
            ["1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-alpha.beta", "1.0.0-beta", "1.0.0-beta.2",
             "1.0.0-beta.11", "1.0.0-rc.1", "1.0.0", "2.0.0", "2.1.0", "2.1.1"],
            ["0.4.0", "0.6.0", "0.7.0-rc.1", "0.7.0-rc.2", "0.7.0-rc.10", "0.7.0", "0.7.1", "0.10.0", "1.0.0-0"]
        ]
        for chain in chains {
            let versions = try chain.map { try require(SemanticVersion($0)) }
            for (i, lower) in versions.enumerated() {
                for higher in versions[(i + 1)...] {
                    try expect(lower < higher && !(higher < lower) && lower != higher, "\(lower) must precede \(higher)")
                }
            }
        }
        try expect(try require(SemanticVersion("0.7.0-rc.9")) < require(SemanticVersion("0.7.0-rc.10")),
                   "Numeric identifiers must compare numerically")
        // Numbers have no size limit and still compare numerically.
        let huge = try ["1.0.0-rc.9223372036854775807", "1.0.0-rc.9223372036854775808",
                        "1.0.0-rc.10000000000000000000000", "1.0.0", "9223372036854775807.0.0",
                        "9223372036854775808.0.0", "10000000000000000000000.0.0"].map { try require(SemanticVersion($0)) }
        for (lower, higher) in zip(huge, huge.dropFirst()) {
            try expect(lower < higher, "\(lower) must precede \(higher)")
        }
        try expect(huge[5].major == nil && huge[4].major == Int.max, "Components beyond Int must parse but have no Int value")
        try expectEqual(try ReleaseUpdate.available(in: feed("v1.0.0", digest: "sha256:" + hash),
                                                    current: "1.0.0-rc.9223372036854775808")?.version, "1.0.0")
        try expect(try require(SemanticVersion("1.0.0-9")) < require(SemanticVersion("1.0.0-a")),
                   "Numeric identifiers must rank below alphanumeric ones")
        try expect(try require(SemanticVersion("1.0.0-Z")) < require(SemanticVersion("1.0.0-a")),
                   "Alphanumeric identifiers must compare in ASCII order")
        try expectEqual(try require(SemanticVersion("1.0.0+a")), try require(SemanticVersion("1.0.0+b")),
                        "Build metadata must not affect precedence")
    }

    private static func releaseCandidates() throws {
        let stable = try feed("v0.7.0", digest: "sha256:" + hash)
        let older = try feed("v0.6.0", digest: "sha256:" + hash)
        for current in ["0.7.0-rc.1", "0.7.0-rc.2", "0.7.0-rc.2+8", "0.7.0-beta"] {
            try expectEqual(try ReleaseUpdate.available(in: stable, current: current)?.version, "0.7.0",
                            "\(current) must be offered the stable 0.7.0")
            try expect(try ReleaseUpdate.available(in: older, current: current) == nil,
                       "\(current) is newer than 0.6.0 and must be up to date")
        }
        try expect(try ReleaseUpdate.available(in: stable, current: "0.8.0-rc.1") == nil,
                   "A candidate for a later version must not be offered an older stable release")
        try expect(try ReleaseUpdate.available(in: stable, current: "0.7.0") == nil)
        try expectEqual(try ReleaseUpdate.available(in: stable, current: "0.6.0")?.version, "0.7.0")
        // A release candidate tag must never be offered, even if it was published without the prerelease flag.
        for tag in ["v0.7.0-rc.2", "v0.7.0+8"] {
            try expect(try ReleaseUpdate.available(in: feed(tag, digest: "sha256:" + hash), current: "0.6.0") == nil,
                       "\(tag) must be skipped as a non-stable tag")
        }
    }

    private static func forwardCompatibility() throws {
        // New metadata fields, nested objects and absent flags must not break the check.
        let extended = try feed(digest: "sha256:" + hash, extra: [
            "immutable": true, "channel": "stable", "minimum_os": ["macOS": "14.0"], "assets_url": "https://example.invalid"
        ])
        try expectEqual(try ReleaseUpdate.available(in: extended, current: "0.6.0")?.digest, hash)
        try expectEqual(try ReleaseUpdate.available(in: feed(prerelease: nil, draft: nil, digest: "sha256:" + hash),
                                                    current: "0.6.0")?.version, "0.10.0")
        // An unknown digest algorithm falls back to the checksum file instead of failing,
        // but a malformed digest is still a verification failure.
        let sha512 = try ReleaseUpdate.available(in: feed(digest: "sha512:" + hash + hash, sidecar: true), current: "0.6.0")
        try expect(sha512?.digest == nil && sha512?.checksumURL != nil, "An unknown digest must fall back to the checksum file")
        try expectFailure(try feed(digest: "sha512:" + hash), current: "0.6.0", "An unknown digest without a checksum file must be rejected")
        for malformed in ["", "sha256", "sha256:", ":" + hash, "SHA 256:" + hash, hash, "sha512: ", "sha512::", "sha512:a b"] {
            try expectFailure(try feed(digest: malformed, sidecar: true), current: "0.6.0", "Digest \(malformed.debugDescription) must be rejected")
        }
        var numericDigest = try JSONSerialization.jsonObject(with: feed(sidecar: true)) as! [String: Any]
        var assets = numericDigest["assets"] as! [[String: Any]]
        assets[0]["digest"] = 42
        numericDigest["assets"] = assets
        try expectFailure(try JSONSerialization.data(withJSONObject: numericDigest), current: "0.6.0",
                          "A digest that is not a string must be rejected")
        assets[0]["digest"] = NSNull()
        numericDigest["assets"] = assets
        try expect(try ReleaseUpdate.available(in: JSONSerialization.data(withJSONObject: numericDigest), current: "0.6.0")?.checksumURL != nil,
                   "A null digest must use the checksum file")
        // Channel flags of an unexpected type are not trusted as stable.
        for (key, value) in [("prerelease", "true" as Any), ("draft", 1 as Any), ("prerelease", "false" as Any)] {
            var release = try JSONSerialization.jsonObject(with: feed(digest: "sha256:" + hash)) as! [String: Any]
            release[key] = value
            try expect(try ReleaseUpdate.available(in: JSONSerialization.data(withJSONObject: release), current: "0.6.0") == nil,
                       "\(key)=\(value) must be skipped")
        }
        var nullFlags = try JSONSerialization.jsonObject(with: feed(digest: "sha256:" + hash)) as! [String: Any]
        nullFlags["draft"] = NSNull()
        nullFlags["prerelease"] = NSNull()
        try expectEqual(try ReleaseUpdate.available(in: JSONSerialization.data(withJSONObject: nullFlags), current: "0.6.0")?.version, "0.10.0")
        // An asset of an unexpected shape is ignored: it neither breaks an ineligible release nor hides a valid download.
        let odd: [String: Any] = ["name": 7, "size": "large", "browser_download_url": NSNull()]
        for tag in ["nightly", "v0.10.0-rc.1"] {
            let release = try JSONSerialization.data(withJSONObject: ["tag_name": tag, "assets": [odd, "text", [:]]])
            try expect(try ReleaseUpdate.available(in: release, current: "0.6.0") == nil, "\(tag) with odd assets must be skipped")
        }
        var mixed = try JSONSerialization.jsonObject(with: feed(digest: "sha256:" + hash)) as! [String: Any]
        mixed["assets"] = [odd] + (mixed["assets"] as! [Any])
        try expectEqual(try ReleaseUpdate.available(in: JSONSerialization.data(withJSONObject: mixed), current: "0.6.0")?.digest, hash)
        let unreadableAssets = try JSONSerialization.data(withJSONObject: ["tag_name": "v0.10.0", "assets": "none"])
        try expectFailure(unreadableAssets, current: "0.6.0", "A newer release without a readable download must be reported as missing")
        // Version formats this build does not understand are skipped, never reported as errors.
        for tag in ["v1.0", "v1.0.0.1", "release-2027-01", "v2.0.0-preview", "nightly"] {
            try expect(try ReleaseUpdate.available(in: feed(tag, digest: "sha256:" + hash), current: "0.6.0") == nil,
                       "\(tag) must be skipped")
        }
        for current in ["dev", "0.7", "0.7.0-rc..1", ""] {
            try expect(try ReleaseUpdate.available(in: feed(digest: "sha256:" + hash), current: current) == nil,
                       "An unparseable running version \(current.debugDescription) must mean no update")
        }
    }

    /// Copies already installed run the 0.6.0 parser. The stable feed must keep working for them.
    private static func installedClientCompatibility() throws {
        let digest = String(repeating: "b2", count: 32)
        let published = Data(ReleaseFeedFixtures.publishedV060.utf8)
        let next = ReleaseFeedFixtures.stable("0.7.0", digest: digest)

        try expect(try LegacyReleaseUpdate060.available(in: published, current: "0.6.0") == nil,
                   "The fixture must be today's feed as 0.6.0 sees it")
        let legacy = try require(try LegacyReleaseUpdate060.available(in: next, current: "0.6.0"))
        try expectEqual(legacy.version, "0.7.0")
        try expectEqual(legacy.digest, digest)
        try expectEqual(legacy.imageURL.absoluteString,
                        "https://github.com/zqkra/cloudglide/releases/download/v0.7.0/Cloudglide-0.7.0-macos-arm64.dmg")
        let current = try require(try ReleaseUpdate.available(in: next, current: "0.6.0"))
        try expect(current.version == legacy.version && current.imageURL == legacy.imageURL &&
                   current.digest == legacy.digest && current.byteCount == legacy.byteCount,
                   "The new and 0.6.0 parsers must agree on the stable release")
        try expectEqual(try ReleaseUpdate.available(in: next, current: "0.7.0-rc.2")?.version, "0.7.0")

        // A release candidate published as a GitHub prerelease is invisible to 0.6.0 ...
        let candidate = try feed("v0.7.0-rc.2", prerelease: true, digest: "sha256:" + digest)
        try expect(try LegacyReleaseUpdate060.available(in: candidate, current: "0.6.0") == nil)
        // ... but the same tag published as a stable release makes 0.6.0 report an error.
        // This is why a candidate must never become the Latest release.
        do {
            _ = try LegacyReleaseUpdate060.available(in: feed("v0.7.0-rc.2", prerelease: false, digest: "sha256:" + digest),
                                                     current: "0.6.0")
            throw TestFailure(message: "0.6.0 was expected to reject a candidate tag marked as stable")
        } catch is LegacyReleaseUpdate060.Failure {}
    }

    private static func require<T>(_ value: T?, file: String = #fileID, line: Int = #line) throws -> T {
        guard let value else { throw TestFailure(message: "\(file):\(line) - Unexpected nil") }
        return value
    }
}

/// The release check shipped in 0.6.0 (`Sources/CloudglideCore/ReleaseUpdate.swift` at tag v0.6.0),
/// kept verbatim apart from its name so that feed changes are tested against installed copies.
private struct LegacyReleaseUpdate060 {
    let version: String
    let imageURL: URL
    let checksumURL: URL?
    let digest: String?
    let byteCount: Int

    enum Failure: Error { case badMetadata, missingAsset, verification }

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
            let size: Int
            let digest: String?
        }
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    private static func parts(_ text: String) throws -> [Int] {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { throw Failure.badMetadata }
        return try parts.map {
            guard let n = Int($0), n >= 0, String(n) == $0 else { throw Failure.badMetadata }
            return n
        }
    }

    static func available(in data: Data, current: String) throws -> Self? {
        guard let info = try? JSONDecoder().decode(Release.self, from: data) else { throw Failure.badMetadata }
        guard !info.draft, !info.prerelease else { return nil }
        let tag = info.tag_name
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard try parts(current).lexicographicallyPrecedes(parts(version)) else { return nil }
        let name = "Cloudglide-\(version)-macos-arm64.dmg"
        let base = "https://github.com/zqkra/cloudglide/releases/download/\(tag)/"
        func asset(_ filename: String, max: Int) -> Release.Asset? {
            info.assets.first {
                $0.name == filename && $0.browser_download_url == base + filename && (1...max).contains($0.size)
            }
        }
        guard let image = asset(name, max: 256 * 1024 * 1024),
              let url = URL(string: image.browser_download_url) else { throw Failure.missingAsset }
        let checksum = asset(name + ".sha256", max: 4096).flatMap { URL(string: $0.browser_download_url) }
        let hash: String?
        if let digest = image.digest {
            guard digest.hasPrefix("sha256:") else { throw Failure.verification }
            hash = try parseDigest(String(digest.dropFirst(7)))
        } else {
            guard checksum != nil else { throw Failure.missingAsset }
            hash = nil
        }
        return Self(version: version, imageURL: url, checksumURL: checksum, digest: hash, byteCount: image.size)
    }

    static func parseDigest(_ text: String) throws -> String {
        guard text.utf8.count == 64, text.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            throw Failure.verification
        }
        return text.lowercased()
    }
}
