// SPDX-License-Identifier: GPL-3.0-or-later

// gapir-cli: transcribes an audio file with tinyasr through the same ASREngine the app uses.
//
//   gapir-cli --model uz.tzf[.gz] --vad silero_vad.onnx[.gz] [options] recording.wav
//
// It runs the two passes the app runs: a simulated live stream (partial text) and then the
// full-context pass over the whole recording (the final text).

import AVFoundation
import Foundation

struct Options {
    var model: String?
    var vad: String?
    var languages: [String]?
    var beam = 0
    var threads = ASREngine.recommendedThreadCount
    var stream = true
    var chunkMilliseconds = 100
    var quiet = false
    var files: [String] = []
}

func usage() -> Never {
    let text = """
    Usage: gapir-cli --model <file.tzf[.gz]> --vad <silero_vad.onnx[.gz]> [options] <audio file>...

      --lang <codes>     languages to recognize in, comma-separated (default: the model's first;
                         "all" lets the recognizer pick, at that many times the cost)
      --beam <n>         beam width of the full-context pass (0: library default 4, 1: greedy)
      --threads <n>      threads for the bigger steps (default: \(ASREngine.recommendedThreadCount))
      --chunk-ms <n>     size of the simulated live chunks (default: 100)
      --no-stream        skip the simulated live pass
      --quiet            print only the final text
    """
    FileHandle.standardError.write(Data((text + "\n").utf8))
    exit(2)
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

func parseArguments() -> Options {
    var options = Options()
    var arguments = Array(CommandLine.arguments.dropFirst())
    func value(for flag: String) -> String {
        guard !arguments.isEmpty else { fail("\(flag) needs a value") }
        return arguments.removeFirst()
    }
    while !arguments.isEmpty {
        let argument = arguments.removeFirst()
        switch argument {
        case "--model": options.model = value(for: argument)
        case "--vad": options.vad = value(for: argument)
        case "--lang":
            let codes = value(for: argument)
            options.languages = codes == "all" ? [] : codes.split(separator: ",").map(String.init)
        case "--beam": options.beam = Int(value(for: argument)) ?? 0
        case "--threads": options.threads = Int(value(for: argument)) ?? options.threads
        case "--chunk-ms": options.chunkMilliseconds = max(10, Int(value(for: argument)) ?? 100)
        case "--no-stream": options.stream = false
        case "--quiet": options.quiet = true
        case "-h", "--help": usage()
        default:
            if argument.hasPrefix("--") { fail("unknown option \(argument)") }
            options.files.append(argument)
        }
    }
    return options
}

/// Decodes any file Core Audio can read into 16 kHz mono Float32.
func loadAudio(_ path: String) throws -> [Float] {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    let source = file.processingFormat
    guard let target = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: ASREngine.sampleRate, channels: 1, interleaved: false
    ) else { fail("cannot make the 16 kHz format") }
    guard let converter = AVAudioConverter(from: source, to: target) else {
        fail("cannot convert \(source) to 16 kHz mono")
    }
    guard file.length > 0,
          let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(file.length)) else {
        return []
    }
    try file.read(into: input)

    let ratio = target.sampleRate / source.sampleRate
    let capacity = AVAudioFrameCount(Double(input.frameLength) * ratio) + 4096
    guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return [] }

    var consumed = false
    var conversionError: NSError?
    let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
        if consumed {
            inputStatus.pointee = .endOfStream
            return nil
        }
        consumed = true
        inputStatus.pointee = .haveData
        return input
    }
    if status == .error, let conversionError { throw conversionError }
    guard let channel = output.floatChannelData?[0] else { return [] }
    return Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
}

func milliseconds(_ seconds: Double) -> String {
    String(format: "%.0f ms", seconds * 1000)
}

let options = parseArguments()
guard let modelPath = options.model, let vadPath = options.vad, !options.files.isEmpty else { usage() }

func log(_ message: String) {
    if !options.quiet { print(message) }
}

let engine = ASREngine()
let loadStart = Date()
let info: ASRModelInfo
do {
    info = try engine.load(
        modelURL: URL(fileURLWithPath: modelPath),
        vadURL: URL(fileURLWithPath: vadPath),
        threads: options.threads
    )
} catch {
    fail(error.localizedDescription)
}
log("tinyasr v\(info.libraryVersion) · languages: \(info.languages.joined(separator: ", ")) · chunk \(info.chunkMilliseconds) ms · \(info.threads) threads · loaded in \(milliseconds(Date().timeIntervalSince(loadStart)))")

// One fixed language by default: with several, every full-context pass runs once per language.
let languages = options.languages ?? [info.languages[0]]

for path in options.files {
    do {
        let samples = try loadAudio(path)
        let duration = Double(samples.count) / ASREngine.sampleRate
        log("\n\(path): \(String(format: "%.2f", duration)) s")

        if options.stream {
            // What the app does while the key is held: greedy re-decodes, only for display.
            try engine.startStream(languages: languages, beam: 1)
            let chunk = Int(ASREngine.sampleRate) * options.chunkMilliseconds / 1000
            let streamStart = Date()
            var slowest = 0.0
            var offset = 0
            while offset < samples.count {
                let end = min(offset + chunk, samples.count)
                let pushStart = Date()
                let update = try engine.feed(Array(samples[offset..<end]))
                slowest = max(slowest, Date().timeIntervalSince(pushStart))
                if update.changed {
                    log(String(format: "  [%6.2f s] %@", Double(end) / ASREngine.sampleRate, update.text))
                }
                offset = end
            }
            let streamed = try engine.finishStream()
            let elapsed = Date().timeIntervalSince(streamStart)
            log("  stream : \(streamed.text)")
            log("           \(milliseconds(elapsed)) total, RTF \(String(format: "%.3f", duration > 0 ? elapsed / duration : 0)), slowest push \(milliseconds(slowest))")
        }

        // What the app does on release: the full-context pass over everything.
        let transcript = try engine.transcribe(samples, languages: languages, beam: options.beam)
        if options.quiet {
            print(transcript.text)
        } else {
            print("  final  : \(transcript.text)")
            print("           \(milliseconds(transcript.processingTime)), RTF \(String(format: "%.3f", duration > 0 ? transcript.processingTime / duration : 0)), language \(transcript.language ?? "?")")
        }
    } catch {
        fail("\(path): \(error.localizedDescription)")
    }
}
