// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// A release version such as "0.1.2", compared number by number (so 0.1.10 is after 0.1.9).
struct ReleaseVersion: Comparable, Sendable, CustomStringConvertible {
    let components: [Int]

    /// Reads "0.1.2" or a tag such as "v0.1.2". Anything after "-" or "+" is ignored
    /// ("1.0.0-beta.2" reads as 1.0.0). Nil when the text is not a version.
    init?(_ text: String) {
        var text = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        if text.first == "v" || text.first == "V" { text = text.dropFirst() }
        let core = text.prefix { $0 != "-" && $0 != "+" }
        let parts = core.split(separator: ".", omittingEmptySubsequences: false)
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy(\.isASCII), part.allSatisfy(\.isNumber), let number = Int(part) else {
                return nil
            }
            numbers.append(number)
        }
        guard !numbers.isEmpty else { return nil }
        components = numbers
    }

    var description: String { components.map(String.init).joined(separator: ".") }

    static func < (lhs: Self, rhs: Self) -> Bool {
        for index in 0..<max(lhs.components.count, rhs.components.count) {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right { return left < right }
        }
        return false
    }

    /// 1.0 and 1.0.0 are the same version.
    static func == (lhs: Self, rhs: Self) -> Bool { !(lhs < rhs) && !(rhs < lhs) }
}

/// The part of GitHub's "latest release" answer that Gapir reads: the tag, and nothing else.
/// In particular no link from the answer is ever opened.
struct LatestRelease: Decodable, Equatable, Sendable {
    let tagName: String

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
    }

    var version: ReleaseVersion? { ReleaseVersion(tagName) }

    static func decode(_ data: Data) throws -> LatestRelease {
        try JSONDecoder().decode(LatestRelease.self, from: data)
    }

    /// The release's version if it is newer than the one running.
    func update(over current: ReleaseVersion) -> ReleaseVersion? {
        guard let version, version > current else { return nil }
        return version
    }
}
