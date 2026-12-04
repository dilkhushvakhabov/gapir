// SPDX-License-Identifier: GPL-3.0-or-later

import Accelerate
import AVFoundation
import Foundation

enum AudioRecorderError: Error, LocalizedError, Equatable {
    case microphoneDenied
    case noInputDevice
    case converterUnavailable
    case engineStartFailed(String)

    var errorDescription: String? {
        switch self {
        case .microphoneDenied:
            String(localized: "Mikrofonga ruxsat berilmagan")
        case .noInputDevice:
            String(localized: "Mikrofon topilmadi")
        case .converterUnavailable:
            String(localized: "Ovoz formatini özgartirib bölmadi")
        case .engineStartFailed(let reason):
            String(localized: "Yozişni boşlab bölmadi: \(reason)")
        }
    }
}

/// Records the microphone as 16 kHz mono Float32, the format tinyasr takes.
///
/// Threads:
/// - `start`/`stop` run on a private serial queue. Starting Core Audio can take 100 ms or
///   more, which must not block the main thread while the capsule animates in.
/// - The tap block runs on a Core Audio thread. It converts, measures the level and appends.
/// - Readers (`samples(from:)`) come from the recognizer's queue.
/// The sample buffer is the only state they share, and it sits behind a lock.
final class AudioRecorder: @unchecked Sendable {
    static let sampleRate: Double = 16_000

    /// Silence put before the recording. tinyasr's voice detector needs a moment of quiet
    /// to latch on: without it, speech that starts with the very first sample loses its
    /// first word (measured: 100 ms is already enough).
    static let leadingSilence: TimeInterval = 0.2

    /// Hard limit of one recording.
    static let maximumDuration: TimeInterval = 120

    let meter: LevelMeter

    /// Called once, from the audio thread, when a recording reaches `maximumDuration`.
    private let onLimitReached: @Sendable () -> Void

    private let queue = DispatchQueue(label: "uz.gapir.audio", qos: .userInteractive)

    // Guarded by `lock`.
    private let lock = NSLock()
    private var buffer: [Float] = []
    private var generation = 0
    private var limitReached = false

    // Confined to `queue`.
    private var engine: AVAudioEngine?
    private var isRunning = false
    private var engineIsStale = false
    private var configurationObserver: NSObjectProtocol?

    private static var leadingSamples: Int { Int(leadingSilence * sampleRate) }
    private static var maximumSamples: Int { Int(maximumDuration * sampleRate) + leadingSamples }

    init(meter: LevelMeter, onLimitReached: @escaping @Sendable () -> Void) {
        self.meter = meter
        self.onLimitReached = onLimitReached
    }

    deinit {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
    }

    // MARK: Control

    /// Creates the audio engine ahead of time so the first recording starts faster.
    /// Does nothing without microphone permission (touching the input would prompt).
    func prewarm() {
        queue.async { [self] in
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, engine == nil else { return }
            let engine = makeEngine()
            _ = engine.inputNode.outputFormat(forBus: 0)
            engine.prepare()
        }
    }

    /// Starts recording. Returns once audio is flowing (or throws why it cannot).
    func start() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                do {
                    try startOnQueue()
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Stops recording and returns everything recorded, leading silence included.
    @discardableResult
    func stop() async -> [Float] {
        await withCheckedContinuation { (continuation: CheckedContinuation<[Float], Never>) in
            queue.async { [self] in
                stopOnQueue()
                lock.lock()
                let samples = buffer
                buffer = []
                lock.unlock()
                continuation.resume(returning: samples)
            }
        }
    }

    // MARK: Reading

    /// The samples recorded since `index` (for feeding the live recognizer).
    func samples(from index: Int) -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        guard index < buffer.count else { return [] }
        return Array(buffer[max(0, index)...])
    }

    /// Seconds of microphone audio so far, not counting the leading silence.
    var recordedDuration: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return Double(max(0, buffer.count - Self.leadingSamples)) / Self.sampleRate
    }

    // MARK: Engine (on `queue`)

    private func makeEngine() -> AVAudioEngine {
        let engine = AVAudioEngine()
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
        // The input device changed (AirPods connected, another microphone picked): the engine
        // stops itself and its formats are no longer valid.
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            self?.queue.async { [weak self] in self?.configurationChangedOnQueue() }
        }
        self.engine = engine
        engineIsStale = false
        return engine
    }

    private func startOnQueue() throws {
        if isRunning { stopOnQueue() }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw AudioRecorderError.microphoneDenied
        }

        lock.lock()
        generation += 1
        let current = generation
        limitReached = false
        buffer.removeAll(keepingCapacity: true)
        buffer.append(contentsOf: repeatElement(0, count: Self.leadingSamples))
        lock.unlock()
        meter.reset()

        do {
            try startEngine(generation: current)
        } catch {
            // One retry with a fresh engine: a stale one is the usual reason for a failure.
            Log.audio.error("engine start failed, retrying: \(error.localizedDescription, privacy: .public)")
            engine = nil
            try startEngine(generation: current)
        }
        isRunning = true
    }

    private func startEngine(generation: Int) throws {
        let engine = (engineIsStale ? nil : self.engine) ?? makeEngine()
        let input = engine.inputNode
        let hardwareFormat = input.outputFormat(forBus: 0)
        guard hardwareFormat.sampleRate > 0, hardwareFormat.channelCount > 0 else {
            throw AudioRecorderError.noInputDevice
        }
        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: Self.sampleRate, channels: 1, interleaved: false
        ), let converter = AVAudioConverter(from: hardwareFormat, to: targetFormat) else {
            throw AudioRecorderError.converterUnavailable
        }
        // An interface with many inputs: take the first channel instead of a mix of all.
        if hardwareFormat.channelCount > 2 {
            converter.channelMap = [0]
        }

        let context = CaptureContext(
            converter: converter,
            targetFormat: targetFormat,
            ratio: Self.sampleRate / hardwareFormat.sampleRate,
            generation: generation
        )
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: hardwareFormat) { [weak self] buffer, _ in
            self?.process(buffer, context: context)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw AudioRecorderError.engineStartFailed(error.localizedDescription)
        }
        Log.audio.debug("recording at \(hardwareFormat.sampleRate, privacy: .public) Hz, \(hardwareFormat.channelCount, privacy: .public) ch")
    }

    private func stopOnQueue() {
        guard isRunning else { return }
        isRunning = false
        lock.lock()
        generation += 1 // late tap blocks of this recording are dropped
        lock.unlock()
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            if engineIsStale {
                self.engine = nil
            } else {
                engine.prepare() // stay warm for the next recording
            }
        }
        meter.reset()
    }

    private func configurationChangedOnQueue() {
        engineIsStale = true
        guard isRunning else {
            engine = nil
            return
        }
        // Mid-recording: carry on with the new device, into the same buffer.
        lock.lock()
        let current = generation
        lock.unlock()
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        do {
            try startEngine(generation: current)
            Log.audio.info("input device changed: recording continues")
        } catch {
            Log.audio.error("input device changed and recording could not continue: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Audio thread

    /// What one recording's tap block needs. Used only on the audio thread.
    private final class CaptureContext {
        let converter: AVAudioConverter
        let targetFormat: AVAudioFormat
        let ratio: Double
        let generation: Int

        init(converter: AVAudioConverter, targetFormat: AVAudioFormat, ratio: Double, generation: Int) {
            self.converter = converter
            self.targetFormat = targetFormat
            self.ratio = ratio
            self.generation = generation
        }
    }

    private func process(_ input: AVAudioPCMBuffer, context: CaptureContext) {
        guard input.frameLength > 0 else { return }
        let capacity = AVAudioFrameCount((Double(input.frameLength) * context.ratio).rounded(.up)) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: context.targetFormat, frameCapacity: capacity) else { return }

        // The converter keeps its resampler state between calls, so after this block the answer
        // is "nothing more for now", not the end of the stream.
        let (status, _) = context.converter.convert(input, into: output, thenReport: .noDataNow)
        guard status != .error, output.frameLength > 0, let channel = output.floatChannelData?[0] else { return }
        append(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)), generation: context.generation)
    }

    /// Adds converted audio to the recording `generation` belongs to, and its loudness to the meter.
    private func append(_ samples: UnsafeBufferPointer<Float>, generation recording: Int) {
        guard let base = samples.baseAddress, !samples.isEmpty else { return }
        let count = samples.count

        // One level per 20 ms window.
        let window = Int(Self.sampleRate * LevelMeter.window)
        var levels: [Float] = []
        levels.reserveCapacity(count / window + 1)
        var offset = 0
        while offset < count {
            let length = min(window, count - offset)
            var rms: Float = 0
            vDSP_rmsqv(base + offset, 1, &rms, vDSP_Length(length))
            levels.append(LevelMeter.normalized(rms: rms))
            offset += length
        }

        lock.lock()
        guard generation == recording, !limitReached else {
            lock.unlock()
            return
        }
        let room = Self.maximumSamples - buffer.count
        buffer.append(contentsOf: samples.prefix(max(0, room)))
        let reachedLimit = buffer.count >= Self.maximumSamples
        if reachedLimit { limitReached = true }
        lock.unlock()

        meter.push(levels)
        if reachedLimit { onLimitReached() }
    }
}

#if DEBUG
/// Test hooks: a recording without a microphone (see `SelfTest`).
extension AudioRecorder {
    /// Begins an empty recording, exactly as `start()` does, but opens no audio device.
    func debugBegin() {
        lock.lock()
        generation += 1
        limitReached = false
        buffer.removeAll(keepingCapacity: true)
        buffer.append(contentsOf: repeatElement(0, count: Self.leadingSamples))
        lock.unlock()
        meter.reset()
    }

    /// Adds samples as if the microphone had just delivered them.
    func debugAppend(_ samples: [Float]) {
        lock.lock()
        let current = generation
        lock.unlock()
        samples.withUnsafeBufferPointer { append($0, generation: current) }
    }
}
#endif

// MARK: - Converting one buffer

extension AVAudioConverter {
    /// Converts `input` into `output` in one call.
    ///
    /// The converter asks for its input through a block: this hands it `input` once and then
    /// answers `drained` (`.noDataNow` when more audio will follow, `.endOfStream` for a whole
    /// file).
    func convert(
        _ input: AVAudioPCMBuffer, into output: AVAudioPCMBuffer, thenReport drained: AVAudioConverterInputStatus
    ) -> (status: AVAudioConverterOutputStatus, error: NSError?) {
        let source = SingleBuffer(input)
        var error: NSError?
        let status = convert(to: output, error: &error) { _, inputStatus in
            guard let buffer = source.take() else {
                inputStatus.pointee = drained
                return nil
            }
            inputStatus.pointee = .haveData
            return buffer
        }
        return (status, error)
    }
}

/// One buffer for a converter's input block, given out once.
///
/// `convert(to:error:withInputFrom:)` calls its block during the call, before it returns, so
/// this is never used from two threads at once. The macOS 26 SDK declares that block
/// `@Sendable` all the same (the macOS 27 SDK no longer does), and there a captured `var` or
/// buffer does not compile without warnings. That is the only reason this is a class marked
/// `@unchecked Sendable`.
private final class SingleBuffer: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?

    init(_ buffer: AVAudioPCMBuffer) {
        self.buffer = buffer
    }

    func take() -> AVAudioPCMBuffer? {
        defer { buffer = nil }
        return buffer
    }
}
