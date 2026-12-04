// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation
import os

/// The dictation state machine: the one place that says what the app is doing right now.
///
///     idle → arming → listening → processing → done ─┐
///              │          │            │    noSpeech ─┤
///              │          └────────────┴──→ cancelled ┼→ idle
///              └──────────────────────────→ error ────┘
@MainActor
@Observable
final class AppState {
    enum Phase: Equatable, Sendable {
        /// Nothing is happening.
        case idle
        /// The hotkey is down; waiting to see whether it is a hold or a tap.
        case arming
        /// Recording and showing live text.
        case listening
        /// The key was released; the final pass is running.
        case processing
        /// The text was typed.
        case done
        /// The recording had no speech in it.
        case noSpeech
        /// The user cancelled (Esc), or the hold turned into a key combination.
        case cancelled
        /// Something is missing or failed; the message says what to do.
        case error(String)

        /// A short-lived result state that falls back to `idle` by itself.
        var isTerminal: Bool {
            switch self {
            case .done, .noSpeech, .cancelled, .error: true
            case .idle, .arming, .listening, .processing: false
            }
        }

        var name: String {
            switch self {
            case .idle: "idle"
            case .arming: "arming"
            case .listening: "listening"
            case .processing: "processing"
            case .done: "done"
            case .noSpeech: "noSpeech"
            case .cancelled: "cancelled"
            case .error: "error"
            }
        }
    }

    private(set) var phase: Phase = .idle
    /// Live text while listening.
    private(set) var partialText = ""
    /// The last text that was typed (the menu offers it for copying).
    private(set) var lastTranscript: String?

    /// A new dictation may start from rest, or while the previous result is still on screen.
    var canStartDictation: Bool { phase == .idle || phase.isTerminal }

    /// Moves to `next` if the state machine allows it. Returns false (and changes nothing)
    /// for a transition that makes no sense, e.g. a late callback of an older dictation.
    @discardableResult
    func transition(to next: Phase) -> Bool {
        guard Self.isAllowed(from: phase, to: next) else {
            Log.app.debug("ignored transition \(self.phase.name, privacy: .public) → \(next.name, privacy: .public)")
            return false
        }
        Log.app.debug("phase \(self.phase.name, privacy: .public) → \(next.name, privacy: .public)")
        if next == .arming || next == .idle { partialText = "" }
        phase = next
        return true
    }

    func updatePartial(_ text: String) {
        guard phase == .listening else { return }
        partialText = text
    }

    func recordTranscript(_ text: String) {
        lastTranscript = text
    }

    static func isAllowed(from current: Phase, to next: Phase) -> Bool {
        switch (current, next) {
        case (_, .error):
            // Anything can fail.
            return true
        case (.idle, .arming):
            return true
        case (.arming, .listening), (.arming, .idle), (.arming, .cancelled):
            return true
        case (.listening, .processing), (.listening, .cancelled), (.listening, .idle):
            return true
        case (.processing, .done), (.processing, .noSpeech), (.processing, .cancelled), (.processing, .idle):
            return true
        case (.done, .idle), (.noSpeech, .idle), (.cancelled, .idle), (.error, .idle):
            return true
        case (.done, .arming), (.noSpeech, .arming), (.cancelled, .arming), (.error, .arming):
            // Pressing the key again while the last result is still fading out.
            return true
        default:
            return false
        }
    }
}

/// Unified logging. Read it with:
///   log stream --predicate 'subsystem == "uz.gapir.Gapir"' --level debug
enum Log {
    static let subsystem = "uz.gapir.Gapir"
    static let app = Logger(subsystem: subsystem, category: "app")
    static let hotkey = Logger(subsystem: subsystem, category: "hotkey")
    static let audio = Logger(subsystem: subsystem, category: "audio")
    static let asr = Logger(subsystem: subsystem, category: "asr")
    static let output = Logger(subsystem: subsystem, category: "output")
    static let ui = Logger(subsystem: subsystem, category: "ui")
    static let updates = Logger(subsystem: subsystem, category: "updates")
}
