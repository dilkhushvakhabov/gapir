// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// A recognizer model from the tinyasr repository.
struct ModelDescriptor: Identifiable, Hashable, Sendable {
    /// Short id, also the file's base name ("uz").
    let id: String
    /// Language codes to offer, as the model file names them. Not always everything the file
    /// lists: the `uz` file also names an `en` it was not trained for, and the tinyasr demo
    /// hides it too.
    let languages: [String]
    /// Size of the gzip download, in bytes.
    let downloadSize: Int64
    /// Size on disk once unpacked, in bytes.
    let unpackedSize: Int64
    /// SHA-256 of the gzip download.
    let sha256: String

    /// Name of the unpacked file in the models folder.
    var fileName: String { "\(id).tzf" }

    var downloadURL: URL { ModelCatalog.baseURL.appendingPathComponent("\(fileName).gz") }

    /// The language tinyasr should start in when the user has not chosen.
    var defaultLanguage: String { languages[0] }
}

/// The models Gapir can download, pinned to one revision of the tinyasr repository so the
/// files, their checksums and the library that reads them always match.
enum ModelCatalog {
    /// Commit of github.com/dkaraush/tinyasr the catalog was read from (the submodule's).
    static let revision = "074a32767c4e9a1088355399156372b38ee09354"

    static let baseURL = URL(string: "https://raw.githubusercontent.com/dkaraush/tinyasr/\(revision)/models/")!

    /// Uzbek: Latin, Latin with Russian words left as they are, and Cyrillic.
    static let defaultModelID = "uz"

    /// Silero VAD, needed next to every recognizer.
    static let vadFileName = "silero_vad.onnx"
    static let vadDownloadURL = baseURL.appendingPathComponent("\(vadFileName).gz")
    static let vadDownloadSize: Int64 = 1_936_861
    static let vadSHA256 = "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13"

    static let models: [ModelDescriptor] = [
        ModelDescriptor(
            id: "uz", languages: ["uz-Latn", "uz-Latin-Russian", "uz-Cyrl"],
            downloadSize: 34_192_850, unpackedSize: 39_151_265,
            sha256: "525696fb30a35ca5adb5615faec55553f451b9c2aa5401b33fa15bec2ae833b6"),
        ModelDescriptor(
            id: "en-ru-uk", languages: ["en", "ru", "uk"],
            downloadSize: 33_400_935, unpackedSize: 38_257_705,
            sha256: "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53"),
        ModelDescriptor(
            id: "tr-az", languages: ["tr", "az"],
            downloadSize: 31_313_514, unpackedSize: 37_020_527,
            sha256: "84120b4649fa4d0d44888ef149d03cac9e4cdfd895d3dd17739f07cc63c85f67"),
        ModelDescriptor(
            id: "en-es-it-pt", languages: ["en", "es", "it", "pt"],
            downloadSize: 32_201_841, unpackedSize: 36_923_569,
            sha256: "7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20"),
        ModelDescriptor(
            id: "fr-de", languages: ["fr", "de"],
            downloadSize: 32_274_593, unpackedSize: 37_013_290,
            sha256: "bad824503ae2250abab9004e36e863746e540209e01200a2294314e185a6b226"),
        ModelDescriptor(
            id: "pl-cs-sk", languages: ["pl", "cs", "sk"],
            downloadSize: 31_813_790, unpackedSize: 39_697_123,
            sha256: "571550b959e5214de3d8426db75cf108eda63bb532795200c32f0838fbb91849"),
        ModelDescriptor(
            id: "en-fa", languages: ["en", "fa"],
            downloadSize: 30_111_631, unpackedSize: 34_619_127,
            sha256: "026ec5da9f9eede7619f2c18e1fe2766a389dd6368f998572d2edc7cb9e36411"),
        ModelDescriptor(
            id: "ar", languages: ["ar", "ar-EG", "ar-Levantine", "ar-Gulf", "ar-IQ", "ar-MA", "ar-DZ", "ar-TN", "ar-LY", "ar-SD", "ar-YE", "ar-MR"],
            downloadSize: 31_288_207, unpackedSize: 47_732_701,
            sha256: "5fe1ead077de58c3ad899b9ca8f25bf64797872ca8f8a380d41a8ed927e8cbb4"),
        ModelDescriptor(
            id: "hi-mr-ur", languages: ["hi", "hi-Deva", "mr", "mr-Deva", "ur"],
            downloadSize: 31_845_599, unpackedSize: 42_916_681,
            sha256: "5f537351717b1770462a9d5b5c073e02a8f861b7610afcf517f7b7127cff3840"),
        ModelDescriptor(
            id: "id-ms", languages: ["id", "ms"],
            downloadSize: 31_307_751, unpackedSize: 37_020_915,
            sha256: "6182c427226c7ac59e92690fb86cde8414eba8ecb41af1d048bfb19d0e552756"),
        ModelDescriptor(
            id: "zh", languages: ["zh-Hans", "zh-Hant"],
            downloadSize: 37_248_441, unpackedSize: 49_852_403,
            sha256: "5c381dab6ed388ac485c957835e3fe0d67edaebf00c98163b0666dabab478eea"),
        ModelDescriptor(
            id: "en-km", languages: ["en", "km"],
            downloadSize: 30_127_841, unpackedSize: 34_618_350,
            sha256: "3c967ecf85208ef859f8610084df306b844f01a82f072aeda1413f960774d590"),
    ]

    static func model(id: String) -> ModelDescriptor? {
        models.first { $0.id == id }
    }

    // MARK: Names

    /// Uzbek names of the languages the models know (new Latin alphabet).
    private static let uzbekNames: [String: String] = [
        "uz": "Özbekça", "en": "Inglizça", "ru": "Rusça", "uk": "Ukrainça", "tr": "Turkça",
        "az": "Ozarbayjonça", "es": "Ispança", "it": "Italyança", "pt": "Portugalça",
        "fr": "Fransuzça", "de": "Nemisça", "pl": "Polyakça", "cs": "Çexça", "sk": "Slovakça",
        "fa": "Forsça", "ar": "Arabça", "hi": "Hindça", "mr": "Marathça", "ur": "Urduça",
        "id": "Indonezça", "ms": "Malayça", "zh": "Xitoyça", "km": "Kxmerça",
    ]

    private static let uzbekVariants: [String: String] = [
        "uz-Latn": "lotin", "uz-Cyrl": "kirill", "uz-Latin-Russian": "lotin, rusça sözlar özgarişsiz",
        "zh-Hans": "soddalaştirilgan", "zh-Hant": "anʼanaviy",
        "hi-Deva": "faqat devanagari", "mr-Deva": "faqat devanagari",
    ]

    private static let englishVariants: [String: String] = [
        "uz-Latin-Russian": "Latin, Russian words kept",
        "ar-Levantine": "Levantine", "ar-Gulf": "Gulf",
        "hi-Deva": "Devanagari only", "mr-Deva": "Devanagari only",
    ]

    /// A language code as people read it: "Özbekça (lotin)" / "Uzbek (Latin)".
    static func languageName(for code: String, uzbek: Bool = prefersUzbek) -> String {
        let base = code.split(separator: "-").first.map { String($0).lowercased() } ?? code
        let hasVariant = code.contains("-")
        let english = Locale(identifier: "en")

        if uzbek, let name = uzbekNames[base] {
            guard hasVariant else { return name }
            if let variant = uzbekVariants[code] { return "\(name) (\(variant))" }
            // A region or dialect without an Uzbek name here: show its code.
            return "\(name) (\(code.dropFirst(base.count + 1)))"
        }

        let name = english.localizedString(forLanguageCode: base) ?? base
        guard hasVariant else { return name }
        if let variant = englishVariants[code] { return "\(name) (\(variant))" }
        // "uz-Cyrl" → "Uzbek (Cyrillic)", "ar-EG" → "Arabic (Egypt)".
        if let full = english.localizedString(forIdentifier: code), full != name { return full }
        return "\(name) (\(code.dropFirst(base.count + 1)))"
    }

    /// A model's name: its languages, each once ("Inglizça, Rusça, Ukrainça").
    static func displayName(for model: ModelDescriptor, uzbek: Bool = prefersUzbek) -> String {
        var seen: [String] = []
        for code in model.languages {
            let base = String(code.split(separator: "-").first ?? Substring(code))
            if !seen.contains(base) { seen.append(base) }
        }
        return seen.map { languageName(for: $0, uzbek: uzbek) }.joined(separator: ", ")
    }

    /// Whether the interface is running in Uzbek.
    static var prefersUzbek: Bool {
        Bundle.main.preferredLocalizations.first?.hasPrefix("uz") ?? true
    }
}
