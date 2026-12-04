// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// What to do with apostrophes in Uzbek text (the tutuq belgisi, as in "maʼno").
enum ApostropheStyle: String, CaseIterable, Identifiable, Sendable {
    /// Leave the text as the model wrote it.
    case keep
    /// U+02BB MODIFIER LETTER TURNED COMMA: ʻ
    case modifierLetter
    /// U+0027 APOSTROPHE: '
    case ascii

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .keep: "Özgarişsiz qoldiriş"
        case .modifierLetter: "ʻ belgisiga keltiriş (U+02BB)"
        case .ascii: "Oddiy ' belgisiga keltiriş (ASCII)"
        }
    }

    var replacement: Character? {
        switch self {
        case .keep: nil
        case .modifierLetter: "\u{02BB}"
        case .ascii: "'"
        }
    }
}

/// Turns the recognizer's text into the text to type.
///
/// It does not touch the letters themselves: the Uzbek model writes the new Latin alphabet
/// (ö, ğ, ş, ç) and that is kept as it is.
struct TextPostProcessor: Equatable, Sendable {
    var apostropheStyle: ApostropheStyle = .keep
    /// tinyasr ends a recording that stops mid-sentence with "..." (its end-of-turn head
    /// thinks the speaker would go on). When dictating in several short holds that mark is
    /// noise, so it is dropped by default.
    var stripTrailingEllipsis = true

    /// Characters people and models use for an apostrophe inside a word.
    static let apostropheLike: Set<Character> = ["'", "\u{2018}", "\u{2019}", "\u{02BB}", "\u{02BC}", "`", "\u{00B4}"]

    /// - Parameter language: the recognizer's language code ("uz-Latn"); apostrophes are only
    ///   normalized in Uzbek, where they are a letter, not in English contractions or quotes.
    func process(_ text: String, language: String?) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { return "" }

        if stripTrailingEllipsis, result.hasSuffix("...") {
            result = String(result.dropLast(3)).trimmingCharacters(in: .whitespaces)
            // Nothing but the mark: no speech.
            if !result.contains(where: { $0.isLetter || $0.isNumber }) { return "" }
        }

        if let replacement = apostropheStyle.replacement, Self.isUzbek(language) {
            result = Self.normalizeApostrophes(in: result, to: replacement)
        }
        return result
    }

    static func isUzbek(_ language: String?) -> Bool {
        guard let language else { return false }
        return language.lowercased().hasPrefix("uz")
    }

    /// Replaces apostrophe-like characters that follow a letter: the apostrophe inside or at
    /// the end of a word. Quotation marks are left alone: one that does not follow a letter
    /// opens a quote, and the next one at the end of a word closes it.
    static func normalizeApostrophes(in text: String, to replacement: Character) -> String {
        let characters = Array(text)
        var output = ""
        output.reserveCapacity(characters.count)
        var quoteIsOpen = false
        for (index, character) in characters.enumerated() {
            guard apostropheLike.contains(character) else {
                output.append(character)
                continue
            }
            let followsLetter = index > 0 && characters[index - 1].isLetter
            let precedesLetter = index + 1 < characters.count && characters[index + 1].isLetter
            if !followsLetter {
                quoteIsOpen = true
                output.append(character)
            } else if quoteIsOpen && !precedesLetter {
                quoteIsOpen = false
                output.append(character)
            } else {
                output.append(replacement)
            }
        }
        return output
    }
}
