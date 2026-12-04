// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit

/// A made-up voice: feeds speech-like levels to a meter, so the waveform can be shown without
/// a microphone (the onboarding's welcome page, and the capsule demo below).
@MainActor
final class DemoVoice {
    let meter: LevelMeter
    let renderer = WaveformRenderer()
    private var timer: Timer?
    private var startedAt: TimeInterval = 0

    init(meter: LevelMeter = LevelMeter()) {
        self.meter = meter
    }

    func start() {
        guard timer == nil else { return }
        startedAt = LevelMeter.now
        let timer = Timer(timeInterval: LevelMeter.window, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        meter.reset()
    }

    private func tick() {
        let time = LevelMeter.now - startedAt
        // Syllables (fast) inside phrases (slow), with a breath between phrases.
        let syllable = abs(sin(time * 9.5)) * 0.55 + abs(sin(time * 5.1 + 1.3)) * 0.45
        let phrase = max(0, sin(time * 1.15))
        let level = Float(0.12 + 0.78 * syllable * pow(phrase, 0.6))
        meter.push([phrase > 0.04 ? level : 0.03])
    }
}

#if DEBUG
/// Plays the capsule through its states without microphone, model or permissions, and prints
/// where keyboard focus is at each step.
///
///     Gapir --demo-capsule                 every state once, then quit
///     Gapir --demo-capsule --demo-hold listening|processing|done|nospeech|cancelled|error
///     Gapir --demo-capsule --demo-top      at the top of the screen
///     Gapir --demo-capsule --demo-appearance light|dark
///     Gapir --demo-capsule --legacy-surface   the pre-macOS 26 blur instead of Liquid Glass
@MainActor
enum CapsuleDemo {
    /// What a recognizer really sends: words in ones and twos, commas arriving late, a wrong
    /// guess corrected, and enough text to run off the left edge.
    private static let partials = [
        "Salom",
        "Salom bugun",
        "Salom, bugun havo",
        "Salom, bugun havo juda",
        "Salom, bugun havo juda yaxşi",
        "Salom, bugun havo juda yaxşi şuning",
        "Salom, bugun havo juda yaxşi, şuning uçun men",
        "Salom, bugun havo juda yaxşi, şuning uçun men boqqa",
        "Salom, bugun havo juda yaxşi, şuning uçun men bogʼga çiqib",
        "Salom, bugun havo juda yaxşi, şuning uçun men bogʼga çiqib biroz",
        "Salom, bugun havo juda yaxşi, şuning uçun men bogʼga çiqib biroz sayr qilmoqçi",
        "Salom, bugun havo juda yaxşi, şuning uçun men bogʼga çiqib biroz sayr qilmoqçiman.",
        "Salom, bugun havo juda yaxşi, şuning uçun men bogʼga çiqib biroz sayr qilmoqçiman. Keyin",
        "Salom, bugun havo juda yaxşi, şuning uçun men bogʼga çiqib biroz sayr qilmoqçiman. Keyin döstlarim bilan",
        "Salom, bugun havo juda yaxşi, şuning uçun men bogʼga çiqib biroz sayr qilmoqçiman. Keyin döstlarim bilan uçraşib",
        "Salom, bugun havo juda yaxşi, şuning uçun men bogʼga çiqib biroz sayr qilmoqçiman. Keyin döstlarim bilan uçraşib, birga tuşlik",
        "Salom, bugun havo juda yaxşi, şuning uçun men bogʼga çiqib biroz sayr qilmoqçiman. Keyin döstlarim bilan uçraşib, birga tuşlik qilamiz.",
    ]

    static func run(environment: AppEnvironment) {
        let capsule = environment.capsule
        let placement: CapsulePosition = CommandLine.arguments.contains("--demo-top") ? .top : .bottom
        let voice = DemoVoice(meter: environment.meter)
        let hold = argument(after: "--demo-hold")
        switch argument(after: "--demo-appearance") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }

        Task { @MainActor in
            report("before", capsule)
            try? await Task.sleep(for: .milliseconds(600))

            if let hold {
                await show(hold, capsule: capsule, voice: voice, placement: placement)
                report("holding \(hold)", capsule)
                try? await Task.sleep(for: .seconds(6))
            } else {
                await speak(capsule: capsule, voice: voice, placement: placement)
                report("listening", capsule)
                voice.stop()
                capsule.showProcessing()
                try? await Task.sleep(for: .milliseconds(1300))
                capsule.finish(.done, placement: placement)
                try? await Task.sleep(for: .milliseconds(1500))

                for outcome in [CapsuleController.Outcome.noSpeech, .cancelled, .error("Model yuklanmagan. Sozlamalardan yuklab oling.")] {
                    capsule.showListening(placement: placement)
                    voice.start()
                    try? await Task.sleep(for: .milliseconds(1200))
                    voice.stop()
                    capsule.finish(outcome, placement: placement)
                    try? await Task.sleep(for: .milliseconds(outcome == .cancelled ? 1400 : 3400))
                }
            }
            report("after", capsule)
            NSApp.terminate(nil)
        }
    }

    /// Listening with words arriving one by one.
    private static func speak(capsule: CapsuleController, voice: DemoVoice, placement: CapsulePosition) async {
        capsule.showListening(placement: placement)
        report("shown", capsule)
        voice.start()
        try? await Task.sleep(for: .milliseconds(900))
        for partial in partials {
            capsule.setTranscript(partial)
            try? await Task.sleep(for: .milliseconds(320))
        }
        try? await Task.sleep(for: .milliseconds(500))
    }

    private static func show(_ stage: String, capsule: CapsuleController, voice: DemoVoice, placement: CapsulePosition) async {
        switch stage {
        case "processing":
            await speak(capsule: capsule, voice: voice, placement: placement)
            voice.stop()
            capsule.showProcessing()
        case "done", "nospeech", "cancelled", "error":
            capsule.showListening(placement: placement)
            report("shown", capsule)
            voice.start()
            try? await Task.sleep(for: .milliseconds(700))
            voice.stop()
            let outcome: CapsuleController.Outcome = switch stage {
            case "done": .done
            case "nospeech": .noSpeech
            case "cancelled": .cancelled
            default: .error("Model yuklanmagan. Sozlamalardan yuklab oling.")
            }
            capsule.finish(outcome, placement: placement)
        default:
            await speak(capsule: capsule, voice: voice, placement: placement)
        }
    }

    private static func report(_ label: String, _ capsule: CapsuleController) {
        print("[Gapir demo] \(label): \(capsule.focusReport)")
        fflush(stdout)
    }

    private static func argument(after flag: String) -> String? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }
}
#endif
