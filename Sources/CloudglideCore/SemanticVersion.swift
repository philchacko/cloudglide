import Foundation

/// A version string parsed and ordered according to Semantic Versioning 2.0.0.
///
/// Precedence follows section 11 of https://semver.org/spec/v2.0.0.html: build metadata is
/// ignored, a pre-release ranks below its normal version, numeric identifiers compare
/// numerically and rank below alphanumeric identifiers, and a longer identifier list wins
/// when every preceding identifier is equal. Equality is precedence equality. Numeric pre-release
/// identifiers have no size limit; MAJOR, MINOR and PATCH must fit in `Int`, as in earlier releases.
public struct SemanticVersion: Comparable, Sendable, CustomStringConvertible {
    public enum Identifier: Comparable, Sendable, CustomStringConvertible {
        /// Canonical decimal digits, compared by length and then digit by digit.
        case numeric(String)
        case alphanumeric(String)

        public static func < (lhs: Self, rhs: Self) -> Bool {
            switch (lhs, rhs) {
            case let (.numeric(a), .numeric(b)): a.utf8.count != b.utf8.count ? a.utf8.count < b.utf8.count : Array(a.utf8).lexicographicallyPrecedes(Array(b.utf8))
            case (.numeric, .alphanumeric): true
            case (.alphanumeric, .numeric): false
            case let (.alphanumeric(a), .alphanumeric(b)): Array(a.utf8).lexicographicallyPrecedes(Array(b.utf8))
            }
        }

        public var description: String {
            switch self {
            case .numeric(let value), .alphanumeric(let value): value
            }
        }
    }

    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: [Identifier]
    public let build: [String]

    public var isPrerelease: Bool { !prerelease.isEmpty }

    /// Parses `MAJOR.MINOR.PATCH[-PRERELEASE][+BUILD]` and returns nil for anything else,
    /// including a leading "v", surrounding whitespace and leading zeros in numeric identifiers.
    public init?(_ text: String) {
        var remainder = Substring(text)
        var build: [String] = []
        if let plus = remainder.firstIndex(of: "+") {
            let identifiers = remainder[remainder.index(after: plus)...].split(separator: ".", omittingEmptySubsequences: false)
            guard identifiers.allSatisfy(Self.isIdentifier) else { return nil }
            build = identifiers.map(String.init)
            remainder = remainder[..<plus]
        }
        var prerelease: [Identifier] = []
        if let dash = remainder.firstIndex(of: "-") {
            let identifiers = remainder[remainder.index(after: dash)...].split(separator: ".", omittingEmptySubsequences: false)
            for identifier in identifiers {
                guard Self.isIdentifier(identifier) else { return nil }
                if identifier.utf8.allSatisfy(Self.isDigit) {
                    guard identifier == "0" || identifier.first != "0" else { return nil }
                    prerelease.append(.numeric(String(identifier)))
                } else {
                    prerelease.append(.alphanumeric(String(identifier)))
                }
            }
            remainder = remainder[..<dash]
        }
        let core = remainder.split(separator: ".", omittingEmptySubsequences: false)
        guard core.count == 3,
              let major = Self.number(core[0]),
              let minor = Self.number(core[1]),
              let patch = Self.number(core[2]) else { return nil }
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
        self.build = build
    }

    public var description: String {
        var text = "\(major).\(minor).\(patch)"
        if isPrerelease { text += "-" + prerelease.map(\.description).joined(separator: ".") }
        if !build.isEmpty { text += "+" + build.joined(separator: ".") }
        return text
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        let left = [lhs.major, lhs.minor, lhs.patch]
        let right = [rhs.major, rhs.minor, rhs.patch]
        if left != right { return left.lexicographicallyPrecedes(right) }
        switch (lhs.isPrerelease, rhs.isPrerelease) {
        case (false, _): return false
        case (true, false): return true
        case (true, true): return lhs.prerelease.lexicographicallyPrecedes(rhs.prerelease)
        }
    }

    private static func isDigit(_ byte: UInt8) -> Bool { (0x30...0x39).contains(byte) }

    private static func isIdentifier(_ text: Substring) -> Bool {
        !text.isEmpty && text.utf8.allSatisfy { isDigit($0) || (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) || $0 == 0x2D }
    }

    /// A numeric identifier: ASCII digits without a leading zero that fit in `Int`.
    private static func number(_ text: Substring) -> Int? {
        guard !text.isEmpty, text.utf8.allSatisfy(isDigit), text == "0" || text.first != "0" else { return nil }
        return Int(text)
    }
}
