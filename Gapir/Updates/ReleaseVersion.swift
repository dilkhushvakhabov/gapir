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

/// The latest release, as GitHub's website names it.
///
/// `https://github.com/<owner>/<name>/releases/latest` leads on to the release's own page,
/// `…/releases/tag/<tag>`, and the tag is read from that address. Nothing else is taken from
/// the answer, and this is the website, not GitHub's API: the API allows an address on the
/// network only 60 questions an hour, which the people sharing it can use up between them.
struct LatestRelease: Equatable, Sendable {
    let tagName: String

    /// Nil for any address that is not a release's page: for instance `…/releases`, where
    /// "latest" leads while nothing has been released.
    init?(page: URL) {
        let parts = page.pathComponents
        guard page.scheme == "https", page.host() == "github.com",
              parts.count == 6, parts[0] == "/", parts[3] == "releases", parts[4] == "tag",
              !parts[5].isEmpty else { return nil }
        tagName = parts[5]
    }

    var version: ReleaseVersion? { ReleaseVersion(tagName) }

    /// The release's version if it is newer than the one running.
    func update(over current: ReleaseVersion) -> ReleaseVersion? {
        guard let version, version > current else { return nil }
        return version
    }
}

/// Where a release's files are, by the convention the release script and the README set: the
/// tag is `v` and the version, the disk image is `Gapir-<version>.dmg`.
///
/// The addresses are built here from the version alone. A link that comes from the network is
/// never opened or downloaded.
struct ReleaseLocation: Equatable, Sendable {
    let repository: String
    let version: ReleaseVersion

    /// Nil unless `repository` looks like "owner/name".
    init?(repository: String, version: ReleaseVersion) {
        let parts = repository.split(separator: "/", omittingEmptySubsequences: false)
        let allowed = { (part: Substring) in
            !part.isEmpty && part != "." && part != ".."
                && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == ".") }
        }
        guard parts.count == 2, parts.allSatisfy(allowed) else { return nil }
        self.repository = repository
        self.version = version
    }

    var tag: String { "v\(version)" }

    var diskImageName: String { "Gapir-\(version).dmg" }

    /// The release's page, with its notes.
    var page: URL? {
        URL(string: "https://github.com/\(repository)/releases/tag/\(tag)")
    }

    var diskImage: URL? {
        URL(string: "https://github.com/\(repository)/releases/download/\(tag)/\(diskImageName)")
    }
}
