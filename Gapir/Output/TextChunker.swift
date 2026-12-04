// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Cuts text into pieces small enough for one synthesized key event.
enum TextChunker {
    /// A key event carries about this many UTF-16 units reliably.
    static let defaultLimit = 20

    /// Splits `text` into runs of at most `limit` UTF-16 units, never inside a grapheme
    /// cluster: a letter with its combining marks, a surrogate pair, or an emoji sequence
    /// always travels whole. A single cluster longer than the limit becomes its own piece.
    static func chunks(of text: String, limit: Int = defaultLimit) -> [[UniChar]] {
        var result: [[UniChar]] = []
        var current: [UniChar] = []
        current.reserveCapacity(limit)
        for character in text {
            let units = Array(String(character).utf16)
            if !current.isEmpty, current.count + units.count > limit {
                result.append(current)
                current.removeAll(keepingCapacity: true)
            }
            current.append(contentsOf: units)
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// Splits text at line breaks: a line break is typed as the Return key, not as a character.
    static func lines(of text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
    }
}
