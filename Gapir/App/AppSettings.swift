// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation

/// The push-to-talk key.
enum HotkeyChoice: String, CaseIterable, Identifiable, Sendable {
    case rightOption
    case leftOption
    case rightCommand
    case fn

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .rightOption: "Öng Option (⌥)"
        case .leftOption: "Çap Option (⌥)"
        case .rightCommand: "Öng Command (⌘)"
        case .fn: "Fn (🌐)"
        }
    }

    /// Short name for running text ("… tugmasini bosib turing").
    var shortTitle: LocalizedStringResource {
        switch self {
        case .rightOption: "öng Option"
        case .leftOption: "çap Option"
        case .rightCommand: "öng Command"
        case .fn: "Fn"
        }
    }

    var symbol: String {
        switch self {
        case .rightOption, .leftOption: "option"
        case .rightCommand: "command"
        case .fn: "globe"
        }
    }
}

enum TypingMethod: String, CaseIterable, Identifiable, Sendable {
    /// Synthesized key events carrying the text.
    case keystrokes
    /// Clipboard + ⌘V, then the clipboard is restored.
    case paste

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .keystrokes: "Klaviatura orqali teriş"
        case .paste: "Buferdan qöyiş (⌘V)"
        }
    }
}

enum CapsulePosition: String, CaseIterable, Identifiable, Sendable {
    case bottom
    case top

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .bottom: "Pastda, Dock ustida"
        case .top: "Yuqorida, menyu satri ostida"
        }
    }
}

/// Which language the interface uses. macOS has no Uzbek system language, so the app cannot
/// rely on the system choice to show its primary language.
enum InterfaceLanguage: String, CaseIterable, Identifiable, Sendable {
    case uzbek = "uz"
    case english = "en"
    case system

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .uzbek: "Özbekça"
        case .english: "English"
        case .system: "Tizim tili"
        }
    }
}

/// User preferences, stored in UserDefaults. Main-actor only; pass values, not this object,
/// to background work.
@MainActor
@Observable
final class AppSettings {
    private enum Key {
        static let hotkey = "hotkey"
        static let typingMethod = "typingMethod"
        static let addTrailingSpace = "addTrailingSpace"
        static let apostropheStyle = "apostropheStyle"
        static let stripTrailingEllipsis = "stripTrailingEllipsis"
        static let capsulePosition = "capsulePosition"
        static let beamSearch = "beamSearch"
        static let selectedModelID = "selectedModelID"
        static let customModelPath = "customModelPath"
        static let languagesByModel = "languagesByModel"
        static let onboardingCompleted = "onboardingCompleted"
        static let interfaceLanguage = "interfaceLanguage"
        static let checksForUpdates = "checksForUpdates"
    }

    /// `selectedModelID` when the model is a file the user picked.
    static let customModelID = "custom"

    @ObservationIgnored private let defaults: UserDefaults

    var hotkey: HotkeyChoice {
        didSet { defaults.set(hotkey.rawValue, forKey: Key.hotkey) }
    }
    var typingMethod: TypingMethod {
        didSet { defaults.set(typingMethod.rawValue, forKey: Key.typingMethod) }
    }
    var addTrailingSpace: Bool {
        didSet { defaults.set(addTrailingSpace, forKey: Key.addTrailingSpace) }
    }
    var apostropheStyle: ApostropheStyle {
        didSet { defaults.set(apostropheStyle.rawValue, forKey: Key.apostropheStyle) }
    }
    var stripTrailingEllipsis: Bool {
        didSet { defaults.set(stripTrailingEllipsis, forKey: Key.stripTrailingEllipsis) }
    }
    var capsulePosition: CapsulePosition {
        didSet { defaults.set(capsulePosition.rawValue, forKey: Key.capsulePosition) }
    }
    /// Beam search (width 4) in the final pass; off means greedy.
    var beamSearch: Bool {
        didSet { defaults.set(beamSearch, forKey: Key.beamSearch) }
    }
    /// A `ModelCatalog` id, or `customModelID`.
    var selectedModelID: String {
        didSet { defaults.set(selectedModelID, forKey: Key.selectedModelID) }
    }
    /// The `.tzf` file used when `selectedModelID == customModelID`.
    var customModelPath: String? {
        didSet { defaults.set(customModelPath, forKey: Key.customModelPath) }
    }
    /// Languages to recognize in, per model id (each model names its own codes).
    var languagesByModel: [String: [String]] {
        didSet { defaults.set(languagesByModel, forKey: Key.languagesByModel) }
    }
    var onboardingCompleted: Bool {
        didSet { defaults.set(onboardingCompleted, forKey: Key.onboardingCompleted) }
    }
    /// Takes effect on the next launch (see `InterfaceLanguageOverride`).
    var interfaceLanguage: InterfaceLanguage {
        didSet { defaults.set(interfaceLanguage.rawValue, forKey: Key.interfaceLanguage) }
    }

    /// Ask GitHub once a day whether a newer release exists (see `UpdateChecker`).
    var checksForUpdates: Bool {
        didSet { defaults.set(checksForUpdates, forKey: Key.checksForUpdates) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.checksForUpdates: true,
            Key.addTrailingSpace: true,
            Key.stripTrailingEllipsis: true,
            Key.beamSearch: true,
        ])
        hotkey = defaults.string(forKey: Key.hotkey).flatMap(HotkeyChoice.init) ?? .rightOption
        typingMethod = defaults.string(forKey: Key.typingMethod).flatMap(TypingMethod.init) ?? .keystrokes
        addTrailingSpace = defaults.bool(forKey: Key.addTrailingSpace)
        apostropheStyle = defaults.string(forKey: Key.apostropheStyle).flatMap(ApostropheStyle.init) ?? .keep
        stripTrailingEllipsis = defaults.bool(forKey: Key.stripTrailingEllipsis)
        capsulePosition = defaults.string(forKey: Key.capsulePosition).flatMap(CapsulePosition.init) ?? .bottom
        beamSearch = defaults.bool(forKey: Key.beamSearch)
        selectedModelID = defaults.string(forKey: Key.selectedModelID) ?? ModelCatalog.defaultModelID
        customModelPath = defaults.string(forKey: Key.customModelPath)
        languagesByModel = defaults.dictionary(forKey: Key.languagesByModel) as? [String: [String]] ?? [:]
        onboardingCompleted = defaults.bool(forKey: Key.onboardingCompleted)
        interfaceLanguage = defaults.string(forKey: Key.interfaceLanguage).flatMap(InterfaceLanguage.init) ?? .uzbek
        checksForUpdates = defaults.bool(forKey: Key.checksForUpdates)
    }

    var textOptions: TextPostProcessor {
        TextPostProcessor(apostropheStyle: apostropheStyle, stripTrailingEllipsis: stripTrailingEllipsis)
    }
}

/// Applies the interface language before anything is localized.
///
/// macOS picks an app's language from the user's preferred languages, and Uzbek is rarely
/// among them (the system itself is not localized into Uzbek), so by default Gapir would come
/// up in English. The per-app `AppleLanguages` default overrides that choice.
enum InterfaceLanguageOverride {
    static func apply(defaults: UserDefaults = .standard) {
        let stored = defaults.string(forKey: "interfaceLanguage").flatMap(InterfaceLanguage.init) ?? .uzbek
        switch stored {
        case .system:
            defaults.removeObject(forKey: "AppleLanguages")
        case .uzbek, .english:
            defaults.set([stored.rawValue], forKey: "AppleLanguages")
        }
    }
}
