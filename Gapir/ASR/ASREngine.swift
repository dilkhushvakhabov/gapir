// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import TinyASR

// MARK: - Results

/// One recognized word, as tinyasr reports it.
struct ASRWord: Decodable, Equatable, Sendable {
    /// The word with its punctuation and capitalization.
    let text: String
    /// Seconds from the start of the audio.
    let start: Double
    let end: Double
    /// Written without a space before it (Khmer syllables, Chinese characters).
    let join: Bool

    private enum CodingKeys: String, CodingKey { case text, start, end, join }

    init(text: String, start: Double = 0, end: Double = 0, join: Bool = false) {
        self.text = text
        self.start = start
        self.end = end
        self.join = join
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .text)
        start = try c.decodeIfPresent(Double.self, forKey: .start) ?? 0
        end = try c.decodeIfPresent(Double.self, forKey: .end) ?? 0
        join = try c.decodeIfPresent(Bool.self, forKey: .join) ?? false
    }
}

extension Sequence where Element == ASRWord {
    /// Words as running text: a space before each word unless it is joined to the one before.
    var joinedText: String {
        var out = ""
        for word in self {
            if !out.isEmpty && !word.join { out.append(" ") }
            out.append(word.text)
        }
        return out
    }
}

/// What a live session reports from `tinyasr_session_push` / `tinyasr_session_finish`.
enum ASREvent: Decodable, Equatable, Sendable {
    /// Final words, appended after all earlier ones.
    case commit([ASRWord])
    /// Words not final yet; replaces the previous partial.
    case partial(open: [ASRWord], tail: [ASRWord])
    /// With several languages allowed: the recognizer switched to this one.
    case language(String)
    /// The end-of-turn head at a pause (`probability` > 0.5: the sentence ends).
    case endOfTurn(at: Double, probability: Double)
    /// An event type this wrapper does not know (a newer library).
    case unknown(String)

    private enum CodingKeys: String, CodingKey { case type, words, open, tail, lang, at, p }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "commit":
            self = .commit(try c.decodeIfPresent([ASRWord].self, forKey: .words) ?? [])
        case "partial":
            self = .partial(
                open: try c.decodeIfPresent([ASRWord].self, forKey: .open) ?? [],
                tail: try c.decodeIfPresent([ASRWord].self, forKey: .tail) ?? []
            )
        case "language":
            self = .language(try c.decode(String.self, forKey: .lang))
        case "eou":
            self = .endOfTurn(
                at: try c.decodeIfPresent(Double.self, forKey: .at) ?? 0,
                probability: try c.decodeIfPresent(Double.self, forKey: .p) ?? 0
            )
        default:
            self = .unknown(type)
        }
    }
}

/// The state of a live session after feeding audio.
struct ASRStreamUpdate: Equatable, Sendable {
    /// Committed + open + tail words as text: what to show while the user speaks.
    var text: String
    /// Only the words that are final.
    var committedText: String
    /// False when this push changed nothing on screen.
    var changed: Bool
    /// The language the recognizer is in (its code), when known.
    var language: String?
}

/// The result of a full-context pass over a finished recording.
struct ASRTranscript: Equatable, Sendable {
    var words: [ASRWord]
    var text: String
    /// The language of the last decoded piece.
    var language: String?
    /// Length of the audio that was transcribed, in seconds.
    var audioDuration: Double
    /// Wall time the pass took, in seconds.
    var processingTime: Double
}

struct ASRModelInfo: Equatable, Sendable {
    /// Language codes the model file names, in its order ("uz", "uz_cyrillic", ...).
    var languages: [String]
    /// Streaming chunk of the recognizer.
    var chunkMilliseconds: Int
    /// tinyasr library version (its API and the model formats it reads).
    var libraryVersion: Int
    /// Threads the bigger steps are split over.
    var threads: Int
}

// MARK: - Errors

enum ASRError: Error, Equatable, LocalizedError {
    case fileUnreadable(path: String, reason: String)
    case modelLoadFailed(reason: String)
    case modelNotLoaded
    case unsupportedLanguage(requested: [String], available: [String])
    case sessionCreationFailed
    case noActiveStream
    case invalidResponse(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .fileUnreadable(let path, let reason):
            return String(localized: "Faylni öqib bölmadi: \(path) (\(reason))")
        case .modelLoadFailed(let reason):
            return String(localized: "Modelni yuklab bölmadi: \(reason)")
        case .modelNotLoaded:
            return String(localized: "Model hali yuklanmagan")
        case .unsupportedLanguage(let requested, let available):
            return String(localized: "Model bu tilni bilmaydi: \(requested.joined(separator: ", ")). Mavjud tillar: \(available.joined(separator: ", "))")
        case .sessionCreationFailed:
            return String(localized: "Taniş seansini boşlab bölmadi")
        case .noActiveStream:
            return String(localized: "Faol taniş seansi yöq")
        case .invalidResponse(let detail):
            return String(localized: "tinyasr kutilmagan javob qaytardi: \(detail)")
        case .cancelled:
            return String(localized: "Bekor qilindi")
        }
    }
}

// MARK: - Engine

/// A safe Swift wrapper around the tinyasr C API (`Vendor/tinyasr/include/tinyasr.h`).
///
/// Not thread-safe, like the C objects it owns: use one instance from one thread or actor at a
/// time. Every call runs on the caller's thread and blocks until tinyasr returns, so never call
/// it on the main thread; `TranscriptionService` confines an instance to a high-QoS serial queue.
///
/// Lifetime rules of the C API that this class enforces:
/// - sessions and files are freed before the models they use;
/// - JSON strings tinyasr returns are copied before the next call on the same object;
/// - thread settings are changed only while no session or file is running.
final class ASREngine {
    /// Sample rate of all audio in: mono Float32 in [-1, 1].
    static let sampleRate: Double = 16_000

    /// Version of the linked tinyasr library.
    static var libraryVersion: Int { Int(tinyasr_version()) }

    /// Performance cores of this Mac, capped: the header advises the cores of the fastest
    /// cluster, and measurements there show no gain past about four threads.
    static var recommendedThreadCount: Int {
        var cores: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &cores, &size, nil, 0) != 0 || cores <= 0 {
            cores = Int32(max(1, ProcessInfo.processInfo.activeProcessorCount / 2))
        }
        return max(1, min(Int(cores), 4))
    }

    // Owning handles. Swift imports all three opaque C structs as `OpaquePointer`, so these
    // small classes keep them apart and free each with the right function.

    private final class Models {
        let pointer: OpaquePointer
        init(_ pointer: OpaquePointer) { self.pointer = pointer }
        deinit { tinyasr_free(pointer) }
    }

    private final class Stream {
        /// Keeps the models alive: `deinit` frees the session first, the reference after.
        let models: Models
        let pointer: OpaquePointer
        var committed: [ASRWord] = []
        var open: [ASRWord] = []
        var tail: [ASRWord] = []
        var language: String?
        var lastText = ""

        init(models: Models, pointer: OpaquePointer) {
            self.models = models
            self.pointer = pointer
        }

        deinit { tinyasr_session_free(pointer) }

        var text: String { (committed + open + tail).joinedText }
    }

    private final class File {
        let models: Models
        let pointer: OpaquePointer
        init(models: Models, pointer: OpaquePointer) {
            self.models = models
            self.pointer = pointer
        }
        deinit { tinyasr_file_free(pointer) }
    }

    private var models: Models?
    private var stream: Stream?
    private let decoder = JSONDecoder()

    private(set) var modelInfo: ASRModelInfo?

    var isLoaded: Bool { models != nil }
    var hasActiveStream: Bool { stream != nil }

    init() {}

    // MARK: Model

    /// Loads the recognizer (`.tzf`) and Silero VAD (`.onnx`) from disk. Either file may still
    /// be gzip-compressed (as in the tinyasr repository); it is then inflated in memory.
    @discardableResult
    func load(modelURL: URL, vadURL: URL, threads: Int = ASREngine.recommendedThreadCount) throws -> ASRModelInfo {
        let model = try Self.readModelFile(modelURL)
        let vad = try Self.readModelFile(vadURL)
        return try load(model: model, vad: vad, threads: threads)
    }

    /// Loads the models from memory. tinyasr copies what it needs, so the data can go afterwards.
    @discardableResult
    func load(model: Data, vad: Data, threads: Int = ASREngine.recommendedThreadCount) throws -> ASRModelInfo {
        var reason = [CChar](repeating: 0, count: 512)
        let pointer: OpaquePointer? = model.withUnsafeBytes { modelBytes in
            vad.withUnsafeBytes { vadBytes in
                tinyasr_load(
                    modelBytes.bindMemory(to: UInt8.self).baseAddress, modelBytes.count,
                    vadBytes.bindMemory(to: UInt8.self).baseAddress, vadBytes.count,
                    &reason, reason.count
                )
            }
        }
        guard let pointer else {
            let text = Self.string(fromCBuffer: reason)
            throw ASRError.modelLoadFailed(reason: text.isEmpty ? "unknown error" : text)
        }
        let loaded = Models(pointer)

        // The model's own language codes; the library knows none itself.
        let count = tinyasr_lang_count(pointer)
        var languages: [String] = []
        languages.reserveCapacity(Int(count))
        for index in 0..<count {
            if let code = tinyasr_lang(pointer, index) {
                languages.append(String(cString: code))
            }
        }
        guard !languages.isEmpty else {
            // `loaded` frees the models on the way out.
            throw ASRError.modelLoadFailed(reason: "the model names no languages")
        }

        // Threads may only be set while no session or file is running: right after load.
        let threadCount = max(1, min(threads, 16))
        tinyasr_set_threads(pointer, UInt32(threadCount))

        // Swap only now, so a failed load leaves the previous model usable.
        stream = nil
        models = loaded
        let info = ASRModelInfo(
            languages: languages,
            chunkMilliseconds: Int(tinyasr_chunk_ms(pointer)),
            libraryVersion: Self.libraryVersion,
            threads: threadCount
        )
        modelInfo = info
        return info
    }

    /// Frees the models (and any session still open on them).
    func unload() {
        stream = nil
        models = nil
        modelInfo = nil
    }

    // MARK: Live streaming

    /// Starts a live session. `languages`: the codes to recognize in; empty means all of the
    /// model's, and then every full-context pass runs once per language (that many times the
    /// cost). `beam`: beam width of the session's own re-decodes (1: greedy, 0: the default 4).
    func startStream(languages: [String] = [], startLanguage: String? = nil, beam: Int = 1, lowCPU: Bool = false) throws {
        guard let models else { throw ASRError.modelNotLoaded }
        stream = nil
        let codes = try resolve(languages)
        guard let pointer = tinyasr_session_new(
            models.pointer,
            codes.joined(separator: ","),
            startLanguage,
            nil, // no clock: the library times its re-decodes itself
            UInt32(clamping: max(0, beam)),
            lowCPU ? 1 : 0
        ) else {
            throw ASRError.sessionCreationFailed
        }
        let session = Stream(models: models, pointer: pointer)
        if let code = tinyasr_session_lang(pointer) {
            session.language = String(cString: code)
        }
        stream = session
    }

    /// Feeds 16 kHz mono samples (any length) and returns the text so far.
    @discardableResult
    func feed(_ samples: UnsafeBufferPointer<Float>) throws -> ASRStreamUpdate {
        guard let stream else { throw ASRError.noActiveStream }
        guard let json = tinyasr_session_push(stream.pointer, samples.baseAddress, samples.count) else {
            throw ASRError.invalidResponse("tinyasr_session_push returned NULL")
        }
        return try apply(json, to: stream)
    }

    @discardableResult
    func feed(_ samples: [Float]) throws -> ASRStreamUpdate {
        try samples.withUnsafeBufferPointer { try feed($0) }
    }

    /// The live text right now (empty without a session).
    var partialText: String { stream?.text ?? "" }

    /// Ends the live session: everything it heard becomes final. Returns the session's own text.
    /// For dictation prefer `transcribe(_:)` over the whole recording; it is more accurate.
    @discardableResult
    func finishStream() throws -> ASRStreamUpdate {
        guard let stream else { throw ASRError.noActiveStream }
        defer { self.stream = nil }
        guard let json = tinyasr_session_finish(stream.pointer) else {
            throw ASRError.invalidResponse("tinyasr_session_finish returned NULL")
        }
        return try apply(json, to: stream)
    }

    /// Drops the live session without finishing it.
    func cancelStream() {
        stream = nil
    }

    // MARK: Full-context pass

    /// Recognizes a finished recording with the full-context pass, piece by piece.
    /// - Parameters:
    ///   - beam: beam width (0: the library default, 4; 1: greedy, fastest).
    ///   - progress: called after each piece with 0...1.
    ///   - shouldCancel: checked between pieces; returning true throws `ASRError.cancelled`.
    func transcribe(
        _ samples: UnsafeBufferPointer<Float>,
        languages: [String] = [],
        beam: Int = 0,
        progress: ((Double) -> Void)? = nil,
        shouldCancel: (() -> Bool)? = nil
    ) throws -> ASRTranscript {
        guard let models else { throw ASRError.modelNotLoaded }
        let codes = try resolve(languages)
        let started = DispatchTime.now().uptimeNanoseconds
        guard let pointer = tinyasr_file_new(
            models.pointer, samples.baseAddress, samples.count,
            codes.joined(separator: ","), UInt32(clamping: max(0, beam))
        ) else {
            throw ASRError.sessionCreationFailed
        }
        let file = File(models: models, pointer: pointer)

        var words: [ASRWord] = []
        while true {
            if shouldCancel?() == true { throw ASRError.cancelled }
            // NULL is the normal end of the file, not an error.
            guard let json = tinyasr_file_next(file.pointer) else { break }
            words.append(contentsOf: try decode([ASRWord].self, from: json))
            progress?(Double(max(0, min(1, tinyasr_file_progress(file.pointer)))))
        }

        var language: String?
        if let code = tinyasr_file_lang(file.pointer) {
            language = String(cString: code)
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000_000
        return ASRTranscript(
            words: words,
            text: words.joinedText,
            language: language,
            audioDuration: Double(samples.count) / Self.sampleRate,
            processingTime: elapsed
        )
    }

    func transcribe(
        _ samples: [Float],
        languages: [String] = [],
        beam: Int = 0,
        progress: ((Double) -> Void)? = nil,
        shouldCancel: (() -> Bool)? = nil
    ) throws -> ASRTranscript {
        try samples.withUnsafeBufferPointer {
            try transcribe($0, languages: languages, beam: beam, progress: progress, shouldCancel: shouldCancel)
        }
    }

    // MARK: Helpers

    /// The requested codes as the model spells them. tinyasr itself silently ignores unknown
    /// codes and then falls back to *all* languages, which multiplies the cost; here a request
    /// the model cannot serve is an error instead.
    private func resolve(_ requested: [String]) throws -> [String] {
        guard let available = modelInfo?.languages else { throw ASRError.modelNotLoaded }
        let wanted = requested.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if wanted.isEmpty { return available }
        let matched = wanted.compactMap { code in
            available.first { $0.caseInsensitiveCompare(code) == .orderedSame }
        }
        guard !matched.isEmpty else {
            throw ASRError.unsupportedLanguage(requested: wanted, available: available)
        }
        return matched
    }

    private func apply(_ json: UnsafePointer<CChar>, to stream: Stream) throws -> ASRStreamUpdate {
        let events = try decode([ASREvent].self, from: json)
        for event in events {
            switch event {
            case .commit(let words):
                stream.committed.append(contentsOf: words)
            case .partial(let open, let tail):
                stream.open = open
                stream.tail = tail
            case .language(let code):
                stream.language = code
            case .endOfTurn, .unknown:
                break
            }
        }
        let text = stream.text
        let changed = text != stream.lastText
        stream.lastText = text
        return ASRStreamUpdate(
            text: text,
            committedText: stream.committed.joinedText,
            changed: changed,
            language: stream.language
        )
    }

    /// Copies and decodes a JSON string that tinyasr owns (valid only until the next call).
    private func decode<T: Decodable>(_ type: T.Type, from json: UnsafePointer<CChar>) throws -> T {
        let data = Data(bytes: json, count: strlen(json))
        do {
            return try decoder.decode(type, from: data)
        } catch {
            let preview = String(decoding: data.prefix(120), as: UTF8.self)
            throw ASRError.invalidResponse("\(error.localizedDescription) in: \(preview)")
        }
    }

    private static func string(fromCBuffer buffer: [CChar]) -> String {
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Reads a model file, memory-mapped; inflates it when it starts with the gzip magic.
    static func readModelFile(_ url: URL) throws -> Data {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw ASRError.fileUnreadable(path: url.path, reason: error.localizedDescription)
        }
        guard Gzip.isGzipped(data) else { return data }
        do {
            return try Gzip.decompress(data)
        } catch {
            throw ASRError.fileUnreadable(path: url.path, reason: error.localizedDescription)
        }
    }
}
