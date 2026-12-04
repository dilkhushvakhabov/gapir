// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum TextInjectionError: Error, LocalizedError, Equatable {
    case accessibilityDenied
    case secureInputActive
    case eventCreationFailed

    var errorDescription: String? {
        switch self {
        case .accessibilityDenied:
            String(localized: "Matn teriş uçun Accessibility ruxsati kerak")
        case .secureInputActive:
            String(localized: "Parol maydoni faol: bu yerga matn terib bölmaydi")
        case .eventCreationFailed:
            String(localized: "Klaviatura hodisasini yaratib bölmadi")
        }
    }
}

/// Puts text into whatever window has the keyboard focus.
///
/// Two ways:
/// - `type`: key events that carry the text itself (`keyboardSetUnicodeString`). Independent of
///   the keyboard layout, leaves the clipboard alone, works for any script and emoji.
/// - `paste`: the clipboard and ⌘V, restoring the clipboard afterwards. Faster for long text,
///   and a way out for the rare app that ignores text-carrying key events.
@MainActor
struct TextInjector {
    /// Longer text than this is pasted even when typing is preferred.
    static let autoPasteThreshold = 300

    /// How long the pasted text stays on the clipboard before the old content returns.
    static let clipboardRestoreDelay: Duration = .milliseconds(300)

    /// Pause between key events, so slower apps keep up and nothing arrives out of order.
    static let chunkDelay: Duration = .milliseconds(4)

    /// Inserts `text` with the preferred method (long text is always pasted).
    func insert(_ text: String, preferring method: TypingMethod) async throws {
        guard !text.isEmpty else { return }
        guard AXIsProcessTrusted() else { throw TextInjectionError.accessibilityDenied }
        // While a password field has secure input on, macOS drops synthesized key events.
        guard !IsSecureEventInputEnabled() else { throw TextInjectionError.secureInputActive }

        if method == .paste || text.utf16.count > Self.autoPasteThreshold {
            try await paste(text)
        } else {
            try await type(text)
        }
    }

    // MARK: Typing

    func type(_ text: String) async throws {
        let source = try Self.makeSource()
        let lines = TextChunker.lines(of: text)
        for (index, line) in lines.enumerated() {
            for chunk in TextChunker.chunks(of: line) {
                try Self.post(unicode: chunk, source: source)
                try await Task.sleep(for: Self.chunkDelay)
            }
            if index < lines.count - 1 {
                try Self.post(keyCode: CGKeyCode(kVK_Return), flags: [], source: source)
                try await Task.sleep(for: Self.chunkDelay)
            }
        }
    }

    // MARK: Pasting

    func paste(_ text: String) async throws {
        let pasteboard = NSPasteboard.general
        let saved = Self.snapshot(of: pasteboard)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        // Clipboard managers that follow nspasteboard.org skip entries marked transient.
        pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        let ours = pasteboard.changeCount

        let source = try Self.makeSource()
        try Self.post(keyCode: Self.keyCodeForV(), flags: .maskCommand, source: source)

        // The target app reads the clipboard when it handles ⌘V, a little later.
        try? await Task.sleep(for: Self.clipboardRestoreDelay)

        // Put the old content back, unless something else was copied in the meantime.
        if pasteboard.changeCount == ours {
            pasteboard.clearContents()
            if !saved.isEmpty { pasteboard.writeObjects(saved) }
        }
    }

    /// A copy of everything on the pasteboard: every item, every representation.
    private static func snapshot(of pasteboard: NSPasteboard) -> [NSPasteboardItem] {
        (pasteboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    copy.setData(data, forType: type)
                }
            }
            return copy
        }
    }

    // MARK: Events

    private static func makeSource() throws -> CGEventSource {
        // A private source: the events do not pick up modifier keys the user happens to hold.
        guard let source = CGEventSource(stateID: .privateState) else {
            throw TextInjectionError.eventCreationFailed
        }
        // By default macOS ignores the real keyboard for a moment after synthesized events.
        source.localEventsSuppressionInterval = 0
        return source
    }

    private static func post(unicode units: [UniChar], source: CGEventSource) throws {
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else {
            throw TextInjectionError.eventCreationFailed
        }
        for event in [down, up] {
            units.withUnsafeBufferPointer { buffer in
                event.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
            }
            event.flags = []
            event.setIntegerValueField(.eventSourceUserData, value: HotkeyMonitor.syntheticEventTag)
            event.post(tap: .cgSessionEventTap)
        }
    }

    private static func post(keyCode: CGKeyCode, flags: CGEventFlags, source: CGEventSource) throws {
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            throw TextInjectionError.eventCreationFailed
        }
        for event in [down, up] {
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: HotkeyMonitor.syntheticEventTag)
            event.post(tap: .cgSessionEventTap)
        }
    }

    /// The key that types "v" in the current layout. Apps match ⌘V by the character, so the
    /// ANSI key code 9 would be a different shortcut on Dvorak or AZERTY.
    private static func keyCodeForV() -> CGKeyCode {
        let fallback = CGKeyCode(kVK_ANSI_V)
        guard let inputSource = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(inputSource, kTISPropertyUnicodeKeyLayoutData) else {
            return fallback
        }
        let layoutData = unsafeBitCast(property, to: CFData.self) as Data
        return layoutData.withUnsafeBytes { raw -> CGKeyCode in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return fallback }
            for keyCode in 0..<UInt16(128) {
                var deadKeys: UInt32 = 0
                var length = 0
                var characters = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(
                    layout, keyCode, UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                    OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys,
                    characters.count, &length, &characters
                )
                if status == noErr, length == 1, characters[0] == UniChar(UInt8(ascii: "v")) {
                    return CGKeyCode(keyCode)
                }
            }
            return fallback
        }
    }
}
