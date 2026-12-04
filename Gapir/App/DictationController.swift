// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Observation

/// Runs one dictation from key-down to typed text, moving `AppState` through its phases.
@MainActor
@Observable
final class DictationController {
    /// Holds shorter than this are ignored without a word.
    private static let minimumHold: TimeInterval = 0.3
    /// The microphone stays open this long after the key is released: the last syllable is
    /// often still in the air, and Core Audio hands audio over in blocks, so stopping at once
    /// would cut the end of the last word.
    private static let releaseTail: Duration = .milliseconds(200)

    /// Whether the hotkey tap is installed (false until a permission allows it).
    private(set) var isHotkeyActive = false

    @ObservationIgnored let state: AppState
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let permissions: PermissionsManager
    @ObservationIgnored private let models: ModelManager
    @ObservationIgnored private let recorder: AudioRecorder
    @ObservationIgnored private let capsule: CapsuleController
    @ObservationIgnored private let hotkey: HotkeyMonitor
    @ObservationIgnored private let injector = TextInjector()

    /// Counts dictations, so late async results of an older one are dropped.
    @ObservationIgnored private var session = 0
    @ObservationIgnored private var pressedAt: Date?
    @ObservationIgnored private var recorderError: Error?
    @ObservationIgnored private var liveTask: Task<Void, Never>?
    @ObservationIgnored private var resetTask: Task<Void, Never>?
    #if DEBUG
    /// Test hook: when set, the final text goes here instead of being typed.
    @ObservationIgnored private var debugOutput: ((String) -> Void)?
    #endif

    init(
        state: AppState,
        settings: AppSettings,
        permissions: PermissionsManager,
        models: ModelManager,
        recorder: AudioRecorder,
        capsule: CapsuleController,
        hotkey: HotkeyMonitor
    ) {
        self.state = state
        self.settings = settings
        self.permissions = permissions
        self.models = models
        self.recorder = recorder
        self.capsule = capsule
        self.hotkey = hotkey
        hotkey.onOutput = { [weak self] output in self?.handle(output) }
    }

    // MARK: Setup

    /// Installs the hotkey tap if a permission allows it. Safe to call again and again: it is
    /// how a permission granted later takes effect without a relaunch.
    func ensureHotkey() {
        hotkey.hotkey = settings.hotkey
        if !hotkey.isRunning,
           permissions.accessibility == .granted || permissions.inputMonitoring == .granted {
            hotkey.start()
        }
        if isHotkeyActive != hotkey.isRunning { isHotkeyActive = hotkey.isRunning }
        if permissions.microphone == .granted { recorder.prewarm() }
    }

    // MARK: Hotkey events

    private func handle(_ output: HotkeyStateMachine.Output) {
        switch output {
        case .none:
            break
        case .pressed:
            beginArming()
        case .activated:
            beginListening()
        case .released:
            finishRecording()
        case .cancelled(let reason):
            cancel(reason)
        case .pointerDown:
            // A click before anything was said is Option-click, not dictation. Once there is
            // text, a click is more likely the user choosing where it should go.
            if state.phase == .listening, state.partialText.isEmpty {
                hotkey.reset()
                cancel(.combination)
            }
        }
    }

    private func beginArming() {
        guard state.canStartDictation else {
            // Still busy with the previous dictation.
            hotkey.reset()
            return
        }
        resetTask?.cancel()
        session += 1
        recorderError = nil
        pressedAt = Date()
        state.transition(to: .arming)
        permissions.refresh()

        // Open the microphone now, before the hold is even confirmed. Starting Core Audio
        // takes time, and people begin to speak the moment they press the key.
        guard models.isReady, permissions.microphone == .granted else { return }
        let id = session
        Task { [recorder] in
            do {
                try await recorder.start()
            } catch {
                self.recorderFailed(error, session: id)
            }
        }
    }

    private func beginListening() {
        guard state.phase == .arming else { return }
        if let problem = blockingProblem() {
            fail(problem)
            return
        }
        if let recorderError {
            fail(recorderError.localizedDescription)
            return
        }
        startListening()
    }

    /// Shows the capsule and starts the live recognizer on whatever the recorder collects.
    private func startListening() {
        state.transition(to: .listening)
        capsule.showListening(placement: settings.capsulePosition)

        let id = session
        let languages = models.activeLanguages
        liveTask = Task { [weak self, service = models.service, recorder] in
            await service.runLive(recorder: recorder, languages: languages) { text, _ in
                Task { @MainActor in self?.livePartial(text, session: id) }
            }
        }
    }

    private func livePartial(_ text: String, session id: Int) {
        guard id == session, state.phase == .listening else { return }
        state.updatePartial(text)
        capsule.setTranscript(text)
    }

    /// The recorder reached its time limit while the key is still down.
    func recordingLimitReached() {
        guard state.phase == .listening else { return }
        Log.app.info("recording limit reached")
        hotkey.reset()
        finishRecording()
    }

    private func finishRecording() {
        guard state.phase == .listening else { return }
        let held = pressedAt.map { Date().timeIntervalSince($0) } ?? 0
        if held < Self.minimumHold {
            // Too short to be speech: as if nothing happened.
            abandon()
            return
        }
        state.transition(to: .processing)
        capsule.showProcessing()

        let id = session
        let languages = models.activeLanguages
        let beam = settings.beamSearch ? 4 : 1
        let options = settings.textOptions
        let method = settings.typingMethod
        let trailingSpace = settings.addTrailingSpace
        let service = models.service

        Task { [recorder] in
            try? await Task.sleep(for: Self.releaseTail)
            let samples = await recorder.stop()
            liveTask?.cancel()
            await liveTask?.value
            guard id == session, state.phase == .processing else { return }

            do {
                // The whole recording again, with full context: more accurate than the live text.
                let transcript = try await service.transcribe(samples, languages: languages, beam: beam)
                guard id == session, state.phase == .processing else { return }
                let text = options.process(transcript.text, language: transcript.language)
                #if DEBUG
                print("[Gapir] \(transcript.language ?? "?") \(String(format: "%.2f", transcript.audioDuration)) s → \(Int(transcript.processingTime * 1000)) ms: \(text)")
                #endif
                guard !text.isEmpty else {
                    conclude(.noSpeech)
                    return
                }
                state.recordTranscript(text)
                #if DEBUG
                if let debugOutput {
                    debugOutput(text)
                    conclude(.done)
                    return
                }
                #endif
                do {
                    try await injector.insert(trailingSpace ? text + " " : text, preferring: method)
                    conclude(.done)
                } catch {
                    // The words must not be lost: leave them on the clipboard.
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    Log.output.error("typing failed: \(error.localizedDescription, privacy: .public)")
                    conclude(.error(String(localized: "\(error.localizedDescription). Matn buferga nusxalandi.")))
                }
            } catch {
                guard id == session else { return }
                Log.asr.error("final pass failed: \(error.localizedDescription, privacy: .public)")
                conclude(.error(error.localizedDescription))
            }
        }
    }

    private func cancel(_ reason: HotkeyStateMachine.CancelReason) {
        switch state.phase {
        case .arming:
            // A tap or a key combination: nothing was shown, nothing to say.
            stopCapture()
            state.transition(to: .idle)
        case .listening:
            if reason == .escape {
                stopCapture()
                conclude(.cancelled)
            } else {
                abandon()
            }
        case .idle, .processing, .done, .noSpeech, .cancelled, .error:
            break
        }
    }

    // MARK: Endings

    /// Drops the recording and closes the capsule without any message.
    private func abandon() {
        stopCapture()
        capsule.dismissQuietly()
        state.transition(to: .idle)
    }

    private func fail(_ message: String) {
        hotkey.reset()
        stopCapture()
        conclude(.error(message))
    }

    private func stopCapture() {
        liveTask?.cancel()
        liveTask = nil
        Task { [recorder] in await recorder.stop() }
    }

    /// Shows the outcome, then returns to idle once the capsule has had time to close.
    private func conclude(_ outcome: CapsuleController.Outcome) {
        let (phase, rest): (AppState.Phase, Duration) = switch outcome {
        case .done: (.done, .milliseconds(750))
        case .noSpeech: (.noSpeech, .milliseconds(1400))
        case .cancelled: (.cancelled, .milliseconds(800))
        case .error(let message): (.error(message), .milliseconds(2900))
        }
        state.transition(to: phase)
        capsule.finish(outcome, placement: settings.capsulePosition)

        let id = session
        resetTask?.cancel()
        resetTask = Task {
            try? await Task.sleep(for: rest)
            guard !Task.isCancelled, id == session else { return }
            state.transition(to: .idle)
        }
    }

    private func recorderFailed(_ error: Error, session id: Int) {
        guard id == session else { return }
        Log.audio.error("recorder failed: \(error.localizedDescription, privacy: .public)")
        recorderError = error
        if state.phase == .listening { fail(error.localizedDescription) }
    }

    /// What stands in the way of dictating right now, as advice to the user; nil if nothing.
    private func blockingProblem() -> String? {
        switch models.status {
        case .ready:
            break
        case .missing:
            return String(localized: "Model yuklanmagan. Sozlamalardan yuklab oling.")
        case .downloading, .unpacking, .loading:
            return String(localized: "Model hali yuklanmoqda…")
        case .failed(let reason):
            return String(localized: "Model xatosi: \(reason)")
        }
        switch permissions.microphone {
        case .granted:
            return nil
        case .notDetermined:
            // First use: let the system ask now, so the next hold works.
            permissions.request(.microphone)
            return String(localized: "Mikrofonga ruxsat bering")
        case .denied:
            return String(localized: "Mikrofonga ruxsat yöq. System Settings › Privacy & Security › Microphone")
        }
    }
}

#if DEBUG
extension DictationController {
    /// Test hook: runs `samples` through a whole dictation as if they were being spoken, with no
    /// microphone and no hotkey. The text goes to `output` instead of being typed.
    /// - Parameter speed: 1 feeds the audio in real time, as a microphone would.
    func debugDictate(samples: [Float], speed: Double = 1, output: @escaping (String) -> Void) async {
        guard state.canStartDictation, models.isReady else {
            print("[Gapir selftest] cannot start: phase \(state.phase.name), model ready \(models.isReady)")
            return
        }
        debugOutput = output
        defer { debugOutput = nil }

        resetTask?.cancel()
        session += 1
        recorderError = nil
        pressedAt = Date()
        state.transition(to: .arming)
        recorder.debugBegin()
        startListening()

        // 80 ms blocks: about what Core Audio delivers.
        let block = Int(AudioRecorder.sampleRate * 0.08)
        var offset = 0
        while offset < samples.count, state.phase == .listening {
            let end = min(samples.count, offset + block)
            recorder.debugAppend(Array(samples[offset..<end]))
            offset = end
            try? await Task.sleep(for: .seconds(0.08 / speed))
        }
        let released = Date()
        debugOutput = { text in
            print("[Gapir selftest] release → text: \(Int(Date().timeIntervalSince(released) * 1000)) ms")
            output(text)
        }
        finishRecording()
        while state.phase != .idle {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }
}
#endif
