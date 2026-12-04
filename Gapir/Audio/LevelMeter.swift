// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import os

/// Carries microphone levels from the audio thread to the waveform, smoothing out their timing.
///
/// Core Audio hands over audio in blocks of roughly 100 ms. Drawing one level per block would
/// make the waveform step ten times a second. Instead each block is measured in 20 ms windows,
/// and the windows are replayed on a schedule: the display asks "what is the level now" on
/// every frame and gets the window whose time has come.
final class LevelMeter: Sendable {
    private struct Entry: Sendable {
        var time: TimeInterval
        var level: Float
    }

    private struct State: Sendable {
        var pending: [Entry] = []
        var current: Float = 0
        /// When the last scheduled window plays.
        var scheduledUntil: TimeInterval = 0
        /// When a level last played; older than this and the meter falls silent.
        var lastPlayed: TimeInterval = 0
    }

    /// Length of one measured window, in seconds.
    static let window: TimeInterval = 0.02

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// The clock both sides use (the same one as `CACurrentMediaTime`).
    static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Schedules the levels of one audio block, one per `window`. Audio thread.
    func push(_ levels: [Float], now: TimeInterval = LevelMeter.now) {
        guard !levels.isEmpty else { return }
        state.withLock { state in
            // Continue where the previous block ends, unless that is already in the past
            // (the first block, or a gap in the audio).
            var time = max(now, state.scheduledUntil)
            // Never run more than a block and a half behind real time.
            if time - now > 0.25 { time = now }
            for level in levels {
                state.pending.append(Entry(time: time, level: level))
                time += Self.window
            }
            state.scheduledUntil = time
        }
    }

    /// The level to draw at `time`, 0...1. Display thread, once per frame.
    func level(at time: TimeInterval = LevelMeter.now) -> Float {
        state.withLock { state in
            var played = 0
            for entry in state.pending where entry.time <= time {
                state.current = entry.level
                state.lastPlayed = entry.time
                played += 1
            }
            if played > 0 { state.pending.removeFirst(played) }
            // No audio for a while (recording stopped): fall to silence.
            if time - state.lastPlayed > 0.15 { state.current = 0 }
            return state.current
        }
    }

    func reset() {
        state.withLock { $0 = State() }
    }

    /// Maps a root-mean-square amplitude to 0...1 on a decibel scale, so quiet and loud
    /// speech both move the bars: -52 dBFS and below is 0, -12 dBFS and above is 1.
    static func normalized(rms: Float) -> Float {
        guard rms.isFinite, rms > 0 else { return 0 }
        let decibels = 20 * log10(rms)
        let level = (decibels + 52) / 40
        return min(1, max(0, level))
    }
}
