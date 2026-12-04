// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Runs tinyasr off the main thread.
///
/// tinyasr's objects are not thread-safe and its calls block, so one `ASREngine` lives inside
/// this actor, and the actor runs on its own serial queue instead of Swift's shared pool: the
/// library asks for a thread of high quality-of-service, and a long recognition must not tie
/// up a pool thread that other async work is waiting for.
actor TranscriptionService {
    private let queue = DispatchSerialQueue(label: "uz.gapir.asr", qos: .userInteractive)

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    private let engine = ASREngine()
    private var liveGeneration = 0

    var modelInfo: ASRModelInfo? { engine.modelInfo }

    /// Loads a recognizer and the VAD. On failure the previous model, if any, stays loaded.
    func load(modelURL: URL, vadURL: URL) throws -> ASRModelInfo {
        let started = Date()
        let info = try engine.load(modelURL: modelURL, vadURL: vadURL)
        Log.asr.info("model loaded in \(Int(Date().timeIntervalSince(started) * 1000), privacy: .public) ms: \(info.languages.joined(separator: ","), privacy: .public), \(info.threads, privacy: .public) threads")
        return info
    }

    func unload() {
        engine.unload()
    }

    /// The live pass: feeds the recorder's audio to a streaming session as it arrives and
    /// reports the text so far. Runs until the task is cancelled.
    ///
    /// The session's own re-decodes are greedy (`beam: 1`): this text is only shown while the
    /// user speaks, and the final pass replaces it.
    func runLive(
        recorder: AudioRecorder,
        languages: [String],
        onUpdate: @escaping @Sendable (_ text: String, _ language: String?) -> Void
    ) async {
        do {
            try engine.startStream(languages: languages, beam: 1)
        } catch {
            Log.asr.error("live session not started: \(error.localizedDescription, privacy: .public)")
            return
        }
        // This method suspends, so another live pass may start before this one notices it was
        // cancelled. The engine holds one session: only the newest pass may touch it.
        liveGeneration += 1
        let generation = liveGeneration
        defer {
            if liveGeneration == generation { engine.cancelStream() }
        }

        // At least 80 ms per push; when recognition falls behind, a push simply takes
        // everything that has piled up since the last one.
        let minimumChunk = Int(ASREngine.sampleRate * 0.08)
        var cursor = 0
        while !Task.isCancelled, liveGeneration == generation {
            let chunk = recorder.samples(from: cursor)
            guard chunk.count >= minimumChunk else {
                // Sleeping suspends the actor, which also lets a waiting call in.
                try? await Task.sleep(for: .milliseconds(30))
                continue
            }
            cursor += chunk.count
            do {
                let update = try engine.feed(chunk)
                if update.changed { onUpdate(update.text, update.language) }
            } catch ASRError.noActiveStream {
                // Another call replaced the session while this one slept.
                return
            } catch {
                Log.asr.error("live push failed: \(error.localizedDescription, privacy: .public)")
                return
            }
            await Task.yield()
        }
    }

    /// The final pass: full context over the whole recording.
    func transcribe(_ samples: [Float], languages: [String], beam: Int) throws -> ASRTranscript {
        // A live session still open on these models would only waste memory now.
        liveGeneration += 1
        engine.cancelStream()
        let transcript = try engine.transcribe(samples, languages: languages, beam: beam)
        Log.asr.info("final pass: \(String(format: "%.2f", transcript.audioDuration), privacy: .public) s of audio in \(Int(transcript.processingTime * 1000), privacy: .public) ms, \(transcript.words.count, privacy: .public) words")
        return transcript
    }
}
