// SPDX-License-Identifier: GPL-3.0-or-later

#if DEBUG
import AppKit
import AVFoundation

/// Runs an audio file through the app's real pipeline (model manager, live recognizer, final
/// pass, text post-processing, capsule) without microphone, hotkey, permissions or typing,
/// and prints what happened. Downloads the selected model first if it is not on disk.
///
///     Gapir --selftest recording.wav [--selftest-speed 1]
@MainActor
enum SelfTest {
    static var audioPath: String? { argument(after: "--selftest") }

    static func run(environment: AppEnvironment, audioPath: String) {
        Task { @MainActor in
            let ok = await perform(environment: environment, audioPath: audioPath)
            log(ok ? "PASSED" : "FAILED")
            exit(ok ? 0 : 1)
        }
    }

    private static func perform(environment: AppEnvironment, audioPath: String) async -> Bool {
        let models = environment.models
        let started = Date()
        log("memory before the model: \(megabytes(ProcessUsage.footprint)) MB")

        // 1. The model: load it, or download it first, exactly as onboarding would.
        models.loadSelectedModel()
        var lastStatus = ""
        var requestedDownload = false
        let deadline = Date().addingTimeInterval(600)
        while !models.isReady {
            let status = describe(models.status)
            if status != lastStatus {
                log("model: \(status)")
                lastStatus = status
            }
            switch models.status {
            case .missing where !requestedDownload:
                guard let model = models.selectedDescriptor else {
                    log("no catalog model selected")
                    return false
                }
                requestedDownload = true
                log("downloading \(model.id) from \(model.downloadURL.absoluteString)")
                models.download(model)
            case .missing, .failed:
                return false
            case .downloading, .unpacking, .loading, .ready:
                break
            }
            guard Date() < deadline else {
                log("timed out waiting for the model")
                return false
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        let info = models.info
        log("model: ready after \(milliseconds(since: started)) ms; \(models.selectedModelName); languages \(models.activeLanguages) of \(info?.languages ?? []); \(info?.threads ?? 0) threads")
        log("memory with the model loaded: \(megabytes(ProcessUsage.footprint)) MB")

        // 2. The audio, as 16 kHz mono samples.
        let samples: [Float]
        do {
            samples = try loadAudio(URL(fileURLWithPath: audioPath))
        } catch {
            log("cannot read \(audioPath): \(error.localizedDescription)")
            return false
        }
        log("audio: \(String(format: "%.2f", Double(samples.count) / AudioRecorder.sampleRate)) s")

        // 3. A dictation, with the partial text printed as the capsule shows it.
        let state = environment.state
        let watcher = Task { @MainActor in
            var last = ""
            while !Task.isCancelled {
                if state.partialText != last {
                    last = state.partialText
                    log("partial: \(last)")
                }
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
        var result: String?
        let speed = argument(after: "--selftest-speed").flatMap(Double.init) ?? 1
        await environment.dictation.debugDictate(samples: samples, speed: speed) { result = $0 }
        watcher.cancel()
        log("final: \(result ?? "(none)")")
        log("memory after a dictation: \(megabytes(ProcessUsage.footprint)) MB")

        // 4. Idle cost: the process should do nothing when nobody is speaking.
        let cpuBefore = ProcessUsage.cpuTime
        let idleStart = Date()
        try? await Task.sleep(for: .seconds(5))
        let idle = (ProcessUsage.cpuTime - cpuBefore) / Date().timeIntervalSince(idleStart) * 100
        log("idle CPU over 5 s: \(String(format: "%.2f", idle)) %; memory \(megabytes(ProcessUsage.footprint)) MB")

        // For looking at the idle process from outside (vmmap, Activity Monitor).
        if let linger = argument(after: "--selftest-linger").flatMap(Double.init) {
            log("pid \(ProcessInfo.processInfo.processIdentifier): lingering \(Int(linger)) s")
            try? await Task.sleep(for: .seconds(linger))
            log("memory after lingering: \(megabytes(ProcessUsage.footprint)) MB")
        }

        return result?.isEmpty == false
    }

    // MARK: Helpers

    private static func loadAudio(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let source = file.processingFormat
        guard let target = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: AudioRecorder.sampleRate, channels: 1, interleaved: false
        ), let converter = AVAudioConverter(from: source, to: target),
            let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw AudioRecorderError.converterUnavailable
        }
        try file.read(into: input)
        let capacity = AVAudioFrameCount(Double(input.frameLength) * target.sampleRate / source.sampleRate) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else {
            throw AudioRecorderError.converterUnavailable
        }
        var delivered = false
        var failure: NSError?
        converter.convert(to: output, error: &failure) { _, status in
            if delivered {
                status.pointee = .endOfStream
                return nil
            }
            delivered = true
            status.pointee = .haveData
            return input
        }
        if let failure { throw failure }
        guard let channel = output.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
    }

    private static func describe(_ status: ModelManager.Status) -> String {
        switch status {
        case .missing: "missing"
        case .downloading(let fraction): "downloading \(Int(fraction * 10) * 10)%"
        case .unpacking: "unpacking"
        case .loading: "loading"
        case .ready: "ready"
        case .failed(let reason): "failed: \(reason)"
        }
    }

    private static func milliseconds(since date: Date) -> Int {
        Int(Date().timeIntervalSince(date) * 1000)
    }

    private static func megabytes(_ bytes: UInt64) -> String {
        String(format: "%.0f", Double(bytes) / 1_048_576)
    }

    static func log(_ message: String) {
        print("[Gapir selftest] \(message)")
        fflush(stdout)
    }

    private static func argument(after flag: String) -> String? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }
}

/// What this process costs right now.
enum ProcessUsage {
    /// Physical memory footprint in bytes: the number Activity Monitor shows as "Memory".
    static var footprint: UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    /// CPU seconds used so far, user and system, all threads.
    static var cpuTime: Double {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }
}
#endif
