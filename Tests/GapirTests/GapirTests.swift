// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import Testing

// The files under test are compiled straight into this bundle (see project.yml), so no app
// is launched and no permission is needed to run these.

// MARK: - Hotkey

@Suite("Hotkey state machine")
struct HotkeyStateMachineTests {
    private let rightOptionDown = ModifierBits.option | ModifierBits.rightOption
    private let leftOptionDown = ModifierBits.option | ModifierBits.leftOption

    private func press(_ machine: inout HotkeyStateMachine) -> HotkeyStateMachine.Output {
        machine.handle(.modifiers(keyCode: KeyCode.rightOption, flags: rightOptionDown))
    }

    private func release(_ machine: inout HotkeyStateMachine) -> HotkeyStateMachine.Output {
        machine.handle(.modifiers(keyCode: KeyCode.rightOption, flags: 0))
    }

    @Test("a hold activates, and its release ends the recording")
    func holdAndRelease() {
        var machine = HotkeyStateMachine(hotkey: .rightOption)
        #expect(press(&machine) == .pressed)
        #expect(machine.state == .arming)
        #expect(machine.handle(.holdElapsed) == .activated)
        #expect(machine.state == .active)
        #expect(release(&machine) == .released)
        #expect(machine.state == .idle)
    }

    @Test("a quick tap never starts a recording")
    func tapIsIgnored() {
        var machine = HotkeyStateMachine(hotkey: .rightOption)
        #expect(press(&machine) == .pressed)
        #expect(release(&machine) == .cancelled(.tooShort))
        // The hold timer firing late must not revive it.
        #expect(machine.handle(.holdElapsed) == .none)
        #expect(machine.state == .idle)
    }

    @Test("Option+letter cancels, before and after activation")
    func combinationCancels() {
        var machine = HotkeyStateMachine(hotkey: .rightOption)
        _ = press(&machine)
        #expect(machine.handle(.keyDown(keyCode: 0)) == .cancelled(.combination))

        _ = press(&machine)
        _ = machine.handle(.holdElapsed)
        #expect(machine.handle(.keyDown(keyCode: 14)) == .cancelled(.combination))
        // The key-up that follows belongs to the combination, not to a recording.
        #expect(release(&machine) == .none)
    }

    @Test("Esc cancels on purpose")
    func escapeCancels() {
        var machine = HotkeyStateMachine(hotkey: .rightOption)
        _ = press(&machine)
        _ = machine.handle(.holdElapsed)
        #expect(machine.handle(.keyDown(keyCode: KeyCode.escape)) == .cancelled(.escape))
    }

    @Test("the other Option key is not the hotkey")
    func leftOptionIsNotRightOption() {
        var machine = HotkeyStateMachine(hotkey: .rightOption)
        #expect(machine.handle(.modifiers(keyCode: KeyCode.leftOption, flags: leftOptionDown)) == .none)
        #expect(machine.state == .idle)
    }

    @Test("the key must go down alone")
    func chordDoesNotArm() {
        var machine = HotkeyStateMachine(hotkey: .rightOption)
        let withShift = rightOptionDown | ModifierBits.shift
        #expect(machine.handle(.modifiers(keyCode: KeyCode.rightOption, flags: withShift)) == .none)

        // Both Option keys together is a chord as well.
        let both = rightOptionDown | ModifierBits.leftOption
        #expect(machine.handle(.modifiers(keyCode: KeyCode.rightOption, flags: both)) == .none)
    }

    @Test("another modifier during the hold cancels")
    func modifierDuringHoldCancels() {
        var machine = HotkeyStateMachine(hotkey: .rightOption)
        _ = press(&machine)
        _ = machine.handle(.holdElapsed)
        let withCommand = rightOptionDown | ModifierBits.command
        #expect(machine.handle(.modifiers(keyCode: 55, flags: withCommand)) == .cancelled(.combination))
    }

    @Test("a click cancels while arming, and is only reported once active")
    func mouseDown() {
        var machine = HotkeyStateMachine(hotkey: .rightOption)
        #expect(machine.handle(.mouseDown) == .none)
        _ = press(&machine)
        #expect(machine.handle(.mouseDown) == .cancelled(.combination))

        _ = press(&machine)
        _ = machine.handle(.holdElapsed)
        #expect(machine.handle(.mouseDown) == .pointerDown)
        #expect(machine.state == .active)
    }

    @Test("a lost key-up is caught by the modifier poll")
    func watchdogReleases() {
        var machine = HotkeyStateMachine(hotkey: .rightOption)
        _ = press(&machine)
        _ = machine.handle(.holdElapsed)
        #expect(machine.handle(.modifierState(flags: ModifierBits.option)) == .none)
        #expect(machine.handle(.modifierState(flags: 0)) == .released)
    }

    @Test("keyboards without device-dependent flags still work")
    func classFlagFallback() {
        var machine = HotkeyStateMachine(hotkey: .rightOption)
        #expect(machine.handle(.modifiers(keyCode: KeyCode.rightOption, flags: ModifierBits.option)) == .pressed)
    }

    @Test("Fn and right Command")
    func otherHotkeys() {
        var function = HotkeyStateMachine(hotkey: .function)
        #expect(function.handle(.modifiers(keyCode: KeyCode.function, flags: ModifierBits.function)) == .pressed)
        #expect(function.handle(.holdElapsed) == .activated)
        #expect(function.handle(.modifiers(keyCode: KeyCode.function, flags: 0)) == .released)

        var command = HotkeyStateMachine(hotkey: .rightCommand)
        let down = ModifierBits.command | ModifierBits.rightCommand
        #expect(command.handle(.modifiers(keyCode: KeyCode.rightCommand, flags: down)) == .pressed)
        // Left Command is a different key.
        var other = HotkeyStateMachine(hotkey: .rightCommand)
        let left = ModifierBits.command | ModifierBits.leftCommand
        #expect(other.handle(.modifiers(keyCode: 55, flags: left)) == .none)
    }
}

// MARK: - Text

@Suite("Text post-processing")
struct TextPostProcessorTests {
    @Test("the new Uzbek alphabet is left exactly as the model wrote it")
    func keepsNewAlphabet() {
        let processor = TextPostProcessor()
        let text = "Bugun tur doirasida beşta uçraşuv bölib ötadi, töğri."
        #expect(processor.process(text, language: "uz-Latn") == text)
    }

    @Test("whitespace is trimmed and empty stays empty")
    func trims() {
        let processor = TextPostProcessor()
        #expect(processor.process("  Salom.  \n", language: "uz-Latn") == "Salom.")
        #expect(processor.process("   ", language: "uz-Latn") == "")
        #expect(processor.process("", language: nil) == "")
    }

    @Test("the cut-off mark is dropped only when asked")
    func ellipsis() {
        var processor = TextPostProcessor(stripTrailingEllipsis: true)
        #expect(processor.process("Men bugun...", language: "uz-Latn") == "Men bugun")
        #expect(processor.process("...", language: "uz-Latn") == "")
        #expect(processor.process("Yaxşi. Keyin...", language: "uz-Latn") == "Yaxşi. Keyin")
        processor.stripTrailingEllipsis = false
        #expect(processor.process("Men bugun...", language: "uz-Latn") == "Men bugun...")
    }

    @Test("apostrophes: keep, modifier letter, ASCII")
    func apostrophes() {
        let source = "Sunʼiy maʼno, sanʼat va san'at."
        #expect(TextPostProcessor(apostropheStyle: .keep).process(source, language: "uz-Latn") == source)
        #expect(TextPostProcessor(apostropheStyle: .modifierLetter).process(source, language: "uz-Latn")
            == "Sunʻiy maʻno, sanʻat va sanʻat.")
        #expect(TextPostProcessor(apostropheStyle: .ascii).process(source, language: "uz-Latn")
            == "Sun'iy ma'no, san'at va san'at.")
    }

    @Test("apostrophes outside Uzbek, and quotation marks, are not touched")
    func apostropheScope() {
        let ascii = TextPostProcessor(apostropheStyle: .modifierLetter)
        #expect(ascii.process("Don’t stop.", language: "en") == "Don’t stop.")
        #expect(ascii.process("Don’t stop.", language: nil) == "Don’t stop.")
        // A quoted word keeps its quotation marks; the apostrophe inside it is still a letter.
        #expect(ascii.process("U ‘yaxşi’ dedi.", language: "uz-Latn") == "U ‘yaxşi’ dedi.")
        #expect(ascii.process("U ‘sanʼat’ dedi.", language: "uz-Latn") == "U ‘sanʻat’ dedi.")
        #expect(TextPostProcessor.isUzbek("uz-Cyrl"))
        #expect(!TextPostProcessor.isUzbek("tr"))
    }
}

@Suite("Text chunking")
struct TextChunkerTests {
    private func strings(_ chunks: [[UniChar]]) -> [String] {
        chunks.map { String(utf16CodeUnits: $0, count: $0.count) }
    }

    @Test("chunks stay within the limit and rebuild the text")
    func roundTrip() {
        let text = "Salom, bugun havo juda yaxşi. Привет, как дела? oʻzbek gʻoya maʼno 😀👨‍👩‍👧🇺🇿 tugadi."
        let chunks = TextChunker.chunks(of: text, limit: 20)
        #expect(strings(chunks).joined() == text)
        for chunk in chunks {
            // Only a single grapheme may exceed the limit; none here does.
            #expect(chunk.count <= 20)
        }
    }

    @Test("a grapheme cluster is never split")
    func keepsClustersWhole() {
        let family = "👨‍👩‍👧" // 8 UTF-16 units joined by ZWJ
        let text = "aaaaaaaaaaaaaaaa" + family // 16 + 8: the emoji does not fit in the first chunk
        let chunks = strings(TextChunker.chunks(of: text, limit: 20))
        #expect(chunks == ["aaaaaaaaaaaaaaaa", family])

        let flag = "🇺🇿"
        #expect(strings(TextChunker.chunks(of: "aaa" + flag, limit: 4)) == ["aaa", flag])
        // Uzbek letters with modifier marks are plain BMP characters.
        #expect(Array("oʻ".utf16).count == 2)
    }

    @Test("empty text gives no chunks; line breaks are separated")
    func edges() {
        #expect(TextChunker.chunks(of: "").isEmpty)
        #expect(TextChunker.lines(of: "bir\nikki\r\nuç") == ["bir", "ikki", "uç"])
        #expect(TextChunker.lines(of: "bir") == ["bir"])
    }
}

// MARK: - tinyasr results

@Suite("tinyasr JSON")
struct ASRDecodingTests {
    @Test("words join with spaces unless marked join")
    func joining() {
        let words = [
            ASRWord(text: "Salom,"), ASRWord(text: "dunyo."),
            ASRWord(text: "你"), ASRWord(text: "好", join: true),
        ]
        #expect(words.joinedText == "Salom, dunyo. 你好")
        #expect([ASRWord]().joinedText == "")
    }

    @Test("every event type of the header decodes")
    func events() throws {
        let json = """
        [{"type":"commit","words":[{"text":"Hello,","start":0.52,"end":0.90}]},
         {"type":"partial","open":[{"text":"how","start":1.00,"end":1.20}],"tail":[{"text":"are","start":1.30,"end":1.40,"join":true}]},
         {"type":"language","lang":"uk"},
         {"type":"eou","at":3.10,"p":0.930},
         {"type":"something-new","x":1}]
        """
        let events = try JSONDecoder().decode([ASREvent].self, from: Data(json.utf8))
        #expect(events.count == 5)
        #expect(events[0] == .commit([ASRWord(text: "Hello,", start: 0.52, end: 0.90)]))
        #expect(events[1] == .partial(
            open: [ASRWord(text: "how", start: 1.0, end: 1.2)],
            tail: [ASRWord(text: "are", start: 1.3, end: 1.4, join: true)]))
        #expect(events[2] == .language("uk"))
        #expect(events[3] == .endOfTurn(at: 3.1, probability: 0.93))
        #expect(events[4] == .unknown("something-new"))
    }

    @Test("the engine refuses work without a model instead of crashing")
    func engineWithoutModel() {
        let engine = ASREngine()
        #expect(!engine.isLoaded)
        #expect(engine.partialText == "")
        #expect(throws: ASRError.modelNotLoaded) { try engine.startStream() }
        #expect(throws: ASRError.modelNotLoaded) { _ = try engine.transcribe([0, 0, 0]) }
        #expect(throws: ASRError.noActiveStream) { _ = try engine.feed([0, 0]) }
        #expect(throws: ASRError.noActiveStream) { _ = try engine.finishStream() }
        engine.cancelStream()
        engine.unload()
    }

    @Test("a file that is not a model is reported, with tinyasr's reason")
    func rejectsGarbage() {
        let engine = ASREngine()
        do {
            _ = try engine.load(model: Data("not a model".utf8), vad: Data("not a vad".utf8))
            Issue.record("loading garbage should fail")
        } catch let ASRError.modelLoadFailed(reason) {
            #expect(!reason.isEmpty)
        } catch {
            Issue.record("unexpected error: \(error)")
        }
        #expect(!engine.isLoaded)
        #expect(ASREngine.libraryVersion >= 7)
    }
}

// MARK: - Gzip

@Suite("Gzip")
struct GzipTests {
    /// gzip of "Salom, bugun havo juda yaxşi. " repeated 40 times.
    private let fixture = Data(base64Encoded: "H4sIAAAAAAAC/wtOzMnP1VFIKk0vzVPISCzLV8gqTUlUqEysODo/U08heFR6VHpUelR6qEkDAGu6uKnYBAAA")!
    private let expected = String(repeating: "Salom, bugun havo juda yaxşi. ", count: 40)

    @Test("inflates in memory")
    func memory() throws {
        #expect(Gzip.isGzipped(fixture))
        #expect(!Gzip.isGzipped(Data("plain".utf8)))
        let output = try Gzip.decompress(fixture)
        #expect(String(decoding: output, as: UTF8.self) == expected)
    }

    @Test("inflates file to file and reports progress")
    func file() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("gapir-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("text.gz")
        let destination = directory.appendingPathComponent("text")
        try fixture.write(to: source)

        var last = 0.0
        try Gzip.decompress(fileAt: source, to: destination) { last = $0 }
        #expect(last == 1.0)
        #expect(try String(contentsOf: destination, encoding: .utf8) == expected)
        #expect(Gzip.isGzipped(fileAt: source))
        #expect(!Gzip.isGzipped(fileAt: destination))
        // No half-written file is left behind.
        #expect(!FileManager.default.fileExists(atPath: destination.appendingPathExtension("partial").path))
    }

    @Test("a truncated or corrupt archive is an error, not garbage")
    func corrupt() {
        #expect(throws: Gzip.GzipError.truncated) { _ = try Gzip.decompress(fixture.prefix(30)) }
        var broken = fixture
        broken[20] ^= 0xFF
        broken[21] ^= 0xFF
        #expect(throws: (any Error).self) { _ = try Gzip.decompress(broken) }
    }
}

// MARK: - Audio level

@Suite("Level meter")
struct LevelMeterTests {
    @Test("levels play back one window at a time")
    func schedule() {
        let meter = LevelMeter()
        meter.push([0.2, 0.4, 0.6], now: 100)
        #expect(meter.level(at: 100.000) == 0.2)
        #expect(meter.level(at: 100.021) == 0.4)
        #expect(meter.level(at: 100.041) == 0.6)
        // A second block continues after the first, not on top of it.
        meter.push([0.9], now: 100.045)
        #expect(meter.level(at: 100.05) == 0.6)
        #expect(meter.level(at: 100.061) == 0.9)
    }

    @Test("silence after the audio stops, and after reset")
    func silence() {
        let meter = LevelMeter()
        meter.push([0.8], now: 10)
        #expect(meter.level(at: 10.01) == 0.8)
        #expect(meter.level(at: 10.5) == 0)
        meter.push([0.8], now: 20)
        meter.reset()
        #expect(meter.level(at: 20.01) == 0)
    }

    @Test("decibel scale")
    func normalization() {
        #expect(LevelMeter.normalized(rms: 0) == 0)
        #expect(LevelMeter.normalized(rms: .nan) == 0)
        #expect(LevelMeter.normalized(rms: 1) == 1)
        #expect(LevelMeter.normalized(rms: 0.00001) == 0)
        let speech = LevelMeter.normalized(rms: 0.05) // about -26 dBFS
        #expect(speech > 0.5 && speech < 0.8)
    }
}

// MARK: - Catalog

@Suite("Model catalog")
struct ModelCatalogTests {
    @Test("entries are well formed")
    func entries() {
        let ids = ModelCatalog.models.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(ModelCatalog.model(id: ModelCatalog.defaultModelID) != nil)
        for model in ModelCatalog.models {
            #expect(model.sha256.count == 64)
            #expect(!model.languages.isEmpty)
            #expect(model.downloadSize > 1_000_000)
            #expect(model.downloadURL.absoluteString.hasSuffix("/models/\(model.id).tzf.gz"))
            #expect(model.downloadURL.absoluteString.contains(ModelCatalog.revision))
        }
        #expect(ModelCatalog.vadSHA256.count == 64)
    }

    @Test("the Uzbek model starts in Latin script and hides the untrained English")
    func uzbek() throws {
        let model = try #require(ModelCatalog.model(id: "uz"))
        #expect(model.defaultLanguage == "uz-Latn")
        #expect(!model.languages.contains("en"))
    }

    @Test("language names")
    func names() {
        #expect(ModelCatalog.languageName(for: "uz-Latn", uzbek: true) == "Özbekça (lotin)")
        #expect(ModelCatalog.languageName(for: "uz-Cyrl", uzbek: true) == "Özbekça (kirill)")
        #expect(ModelCatalog.languageName(for: "ru", uzbek: true) == "Rusça")
        #expect(ModelCatalog.languageName(for: "uz-Cyrl", uzbek: false) == "Uzbek (Cyrillic)")
        #expect(ModelCatalog.languageName(for: "en", uzbek: false) == "English")
        let russian = ModelCatalog.model(id: "en-ru-uk")
        #expect(russian.map { ModelCatalog.displayName(for: $0, uzbek: true) } == "Inglizça, Rusça, Ukrainça")
    }
}

@Suite("Transcript strip")
@MainActor
struct TranscriptStripTests {
    @Test("Words already shown keep their place and do not fade again")
    func appendingKeepsEarlierWords() {
        let strip = TranscriptStrip()
        strip.update("Salom bugun", at: 10)
        let before = strip.items
        strip.update("Salom bugun havo juda", at: 11)

        #expect(strip.items.count == 4)
        for index in before.indices {
            #expect(strip.items[index].x == before[index].x)
            #expect(strip.items[index].born == before[index].born)
            #expect(strip.items[index].previous == nil)
        }
        // New words come one after another, never before the update itself.
        #expect(strip.items[2].born == 11)
        #expect(strip.items[3].born > strip.items[2].born)
        #expect(strip.items[3].x > strip.items[2].x + strip.items[2].width)
    }

    @Test("A word that grows or gets punctuation turns in place")
    func growingWordIsNotANewWord() {
        let strip = TranscriptStrip()
        strip.update("Salom qilmoqçi", at: 10)
        let born = strip.items.map(\.born)
        strip.update("Salom, qilmoqçiman.", at: 11)

        #expect(strip.items[0].born == born[0])
        #expect(strip.items[0].previous == "Salom")
        #expect(strip.items[1].born == born[1])
        #expect(strip.items[1].previous == "qilmoqçi")
        #expect(strip.items[1].fadeFrom == 0)

        // Halfway through, the old letters are solid and the new ones partly there.
        let look = strip.look(of: strip.items[1], at: 11.1, reduceMotion: false)
        #expect(look.base == TranscriptStrip.Layer(text: "qilmoqçi", opacity: 1))
        #expect(look.over?.text == "qilmoqçiman.")
        #expect((look.over?.opacity ?? 0) > 0 && (look.over?.opacity ?? 1) < 1)
        // The shared letters are not drawn twice: the new text starts where the old one ends.
        #expect((look.over?.from ?? 0) > 0 && (look.over?.from ?? 0) < strip.items[1].width)
        // Afterwards only the new text is drawn.
        let settled = strip.look(of: strip.items[1], at: 12, reduceMotion: false)
        #expect(settled.base == TranscriptStrip.Layer(text: "qilmoqçiman.", opacity: 1))
        #expect(settled.over == nil)
    }

    @Test("A corrected word is replaced where it stands, partly visible from the start")
    func correctionFadesFromPartial() {
        let strip = TranscriptStrip()
        strip.update("men boqqa", at: 10)
        strip.update("men bogʼga çiqib", at: 11)

        #expect(strip.items[0].born == 10)
        #expect(strip.items[1].text == "bogʼga")
        #expect(strip.items[1].born == 11)
        #expect(strip.items[1].previous == nil)
        #expect(strip.items[1].fadeFrom > 0)
        #expect(strip.look(of: strip.items[1], at: 11, reduceMotion: false).drop == 0)
    }

    @Test("The strip scrolls to its end without ever overshooting or going back")
    func scrollIsMonotonic() {
        let strip = TranscriptStrip()
        let viewport: CGFloat = 120
        strip.update("Salom", at: 0)
        #expect(strip.advance(to: 0.5, viewport: viewport, reduceMotion: false) == 0)

        strip.update("Salom bugun havo juda yaxşi şuning uçun men bogʼga çiqib", at: 0.5)
        let target = strip.width - viewport
        #expect(target > 100)

        var time = 0.5
        var last: CGFloat = 0
        for _ in 0..<240 {
            time += 1.0 / 120
            let scroll = strip.advance(to: time, viewport: viewport, reduceMotion: false)
            #expect(scroll >= last)
            #expect(scroll <= target + 0.5)
            last = scroll
        }
        #expect(abs(last - target) <= 0.5)
    }

    @Test("Reduce Motion: no gliding")
    func reduceMotionSnaps() {
        let strip = TranscriptStrip()
        strip.update("Salom", at: 0)
        _ = strip.advance(to: 0.1, viewport: 60, reduceMotion: true)
        strip.update("Salom bugun havo juda yaxşi", at: 0.2)
        let scroll = strip.advance(to: 0.21, viewport: 60, reduceMotion: true)
        #expect(abs(scroll - (strip.width - 60)) <= 0.5)
        #expect(strip.look(of: strip.items[4], at: 0.2, reduceMotion: true).drop == 0)
    }

    @Test("Reset empties it")
    func reset() {
        let strip = TranscriptStrip()
        strip.update("Salom bugun", at: 0)
        strip.reset()
        #expect(strip.items.isEmpty)
        #expect(strip.width == 0)
    }
}

@Suite("Release versions")
struct ReleaseVersionTests {
    @Test("Tags and plain versions read the same")
    func parsing() {
        #expect(ReleaseVersion("0.1.2")?.components == [0, 1, 2])
        #expect(ReleaseVersion("v0.1.2")?.components == [0, 1, 2])
        #expect(ReleaseVersion(" V2.0 \n")?.components == [2, 0])
        #expect(ReleaseVersion("1.0.0-beta.2")?.components == [1, 0, 0])
        #expect(ReleaseVersion("1.0.0+build7")?.components == [1, 0, 0])
        #expect(ReleaseVersion("v0.1.2")?.description == "0.1.2")
    }

    @Test("What is not a version is refused", arguments: ["", "v", "latest", "1..2", "1.x", "1.-2", "٣.١"])
    func rejects(text: String) {
        #expect(ReleaseVersion(text) == nil)
    }

    @Test("Versions compare number by number, not letter by letter")
    func ordering() throws {
        func version(_ text: String) throws -> ReleaseVersion { try #require(ReleaseVersion(text)) }
        #expect(try version("0.1.10") > version("0.1.9"))
        #expect(try version("0.2") > version("0.1.9"))
        #expect(try version("1.0") == version("1.0.0"))
        #expect(try version("1.0.1") > version("1.0"))
        #expect(try !(version("0.1.0") > version("0.1.0")))
    }

    @Test("Where \"latest\" leads: only a newer release is an update")
    func latestRelease() throws {
        let page = try #require(URL(string: "https://github.com/someone/gapir/releases/tag/v0.2.0"))
        let release = try #require(LatestRelease(page: page))
        #expect(release.tagName == "v0.2.0")
        #expect(release.update(over: try #require(ReleaseVersion("0.1.0")))?.description == "0.2.0")
        #expect(release.update(over: try #require(ReleaseVersion("0.2.0"))) == nil)
        #expect(release.update(over: try #require(ReleaseVersion("0.3.0"))) == nil)
    }

    @Test("A release whose tag is not a version is not an update")
    func strangeTag() throws {
        let page = try #require(URL(string: "https://github.com/someone/gapir/releases/tag/nightly"))
        let release = try #require(LatestRelease(page: page))
        #expect(release.update(over: try #require(ReleaseVersion("0.1.0"))) == nil)
    }

    @Test("An address that is not a release's page names no release", arguments: [
        "https://github.com/someone/gapir/releases",
        "https://github.com/someone/gapir/releases/latest",
        "https://github.com/someone/gapir/releases/tag/",
        "https://github.com/someone/gapir/tree/v9.9.9",
        "https://github.com/login?return_to=/someone/gapir/releases/tag/v9.9.9",
        "http://github.com/someone/gapir/releases/tag/v9.9.9",
        "https://example.com/someone/gapir/releases/tag/v9.9.9",
        "https://github.com.example.com/someone/gapir/releases/tag/v9.9.9",
    ])
    func notAReleasePage(address: String) throws {
        #expect(LatestRelease(page: try #require(URL(string: address))) == nil)
    }
}

@Suite("Where a release is, and who may have signed it")
struct ReleaseLocationTests {
    @Test("Addresses follow from the repository and the version")
    func addresses() throws {
        let version = try #require(ReleaseVersion("v0.1.2"))
        let location = try #require(ReleaseLocation(repository: "someone/gapir", version: version))
        #expect(location.tag == "v0.1.2")
        #expect(location.diskImageName == "Gapir-0.1.2.dmg")
        #expect(location.page?.absoluteString == "https://github.com/someone/gapir/releases/tag/v0.1.2")
        #expect(location.diskImage?.absoluteString
            == "https://github.com/someone/gapir/releases/download/v0.1.2/Gapir-0.1.2.dmg")
    }

    @Test("What is not owner/name is refused", arguments: [
        "", "gapir", "a/b/c", "/gapir", "someone/", "some one/gapir", "someone/../gapir", "someone/gapir?x=1",
        "someone/gapir#top", "evil.example/@someone",
    ])
    func rejectsRepository(repository: String) throws {
        let version = try #require(ReleaseVersion("1.0"))
        #expect(ReleaseLocation(repository: repository, version: version) == nil)
    }

    @Test("The requirement names the app, a Developer ID and the team")
    func requirement() throws {
        let text = try #require(CodeSignature.requirement(team: "AB12CD34EF", identifier: "uz.gapir.Gapir"))
        #expect(text.hasPrefix("identifier \"uz.gapir.Gapir\" and anchor apple generic"))
        #expect(text.contains("certificate 1[field.1.2.840.113635.100.6.2.6] exists"))
        #expect(text.contains("certificate leaf[field.1.2.840.113635.100.6.1.13] exists"))
        #expect(text.hasSuffix("certificate leaf[subject.OU] = \"AB12CD34EF\""))
    }

    @Test("Nothing odd gets into a requirement", arguments: [
        ("", "uz.gapir.Gapir"), ("AB12CD34E", "uz.gapir.Gapir"), ("ab12cd34ef", "uz.gapir.Gapir"),
        ("AB12CD34E\"", "uz.gapir.Gapir"), ("AB12 CD34E", "uz.gapir.Gapir"), ("AB12CD34EF", ""),
        ("AB12CD34EF", "uz.gapir\" or anchor apple"), ("AB12CD34EF", "uz gapir"),
    ])
    func rejectsRequirementParts(team: String, identifier: String) {
        #expect(CodeSignature.requirement(team: team, identifier: identifier) == nil)
    }

    @Test("An app that is not signed that way is refused")
    func refusesOtherSigners() throws {
        // Any app of the system's will do: it is signed by Apple, not with a Developer ID.
        let calculator = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        try #require(FileManager.default.fileExists(atPath: calculator.path))
        let requirement = try #require(CodeSignature.requirement(team: "AB12CD34EF", identifier: "com.apple.calculator"))
        #expect(throws: CodeSignature.Failure.self) {
            try CodeSignature.check(calculator, satisfies: requirement)
        }
        // And it does pass a requirement it meets, so the refusal above is a real answer.
        try CodeSignature.check(calculator, satisfies: "identifier \"com.apple.calculator\" and anchor apple")
    }
}
