// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// The live transcript as one long strip of words, each at a fixed place on it.
///
/// Words never move relative to each other: the whole strip slides as one body to keep its
/// end in view, and a new word only fades in where it stands. That is what keeps a growing
/// line calm. (Laying every word out as its own animated view makes them travel at different
/// speeds and run into each other.)
@MainActor
final class TranscriptStrip {
    struct Item {
        let text: String
        /// The word without case and punctuation: what makes it the same word between updates.
        let key: String
        let width: CGFloat
        /// Its leading edge on the strip.
        let x: CGFloat
        /// Where it is drawn right now. Follows `x` when an earlier word changed its width.
        var shownX: CGFloat
        /// When it starts to fade in, and from which opacity.
        var born: TimeInterval
        var fadeFrom: Double
        /// What it read before it grew or got its punctuation, and when that happened.
        var previous: String?
        var changed: TimeInterval = 0
    }

    /// One drawing of a word's text.
    struct Layer: Equatable {
        var text: String
        var opacity: Double
        /// Drawn only from this far into the word on (0: all of it).
        var from: CGFloat = 0
    }

    /// How a word is drawn in one frame.
    struct Look {
        /// How far below its line it still is.
        var drop: CGFloat
        var base: Layer
        /// While the word is changing: the letters that are coming in or going out.
        var over: Layer?
    }

    static let font = NSFont.systemFont(ofSize: 14, weight: .medium)

    private static let fadeDuration: TimeInterval = 0.32
    /// Time a word takes to turn into its longer (or punctuated) self.
    private static let morphDuration: TimeInterval = 0.2
    /// A corrected word starts partly visible: fading from nothing would make the line blink.
    private static let correctionOpacity = 0.4
    /// A word pushed further than this by a correction is redrawn in its new place rather
    /// than slid there, so it never passes through its neighbour.
    private static let largestSlide: CGFloat = 12
    /// Time the strip takes to catch up with its end.
    private static let scrollTime: CGFloat = 0.22

    private static let spaceWidth = (" " as NSString).size(withAttributes: [.font: font]).width

    private(set) var items: [Item] = []

    /// Width of the whole line.
    var width: CGFloat { items.last.map { $0.x + $0.width } ?? 0 }

    private var widths: [String: CGFloat] = [:]
    private var scroll: CGFloat = 0
    private var scrollVelocity: CGFloat = 0
    private var lastTime: TimeInterval = 0

    func reset() {
        items = []
        widths.removeAll(keepingCapacity: true)
        scroll = 0
        scrollVelocity = 0
        lastTime = 0
    }

    /// Takes the recognizer's text so far. Words it has already shown stay as they are; new
    /// ones fade in one after another; a corrected one is replaced in place.
    func update(_ text: String, at now: TimeInterval) {
        let tokens = text.split(whereSeparator: \.isWhitespace)
        var next: [Item] = []
        next.reserveCapacity(tokens.count)
        var x: CGFloat = 0
        var arriving = 0

        for (index, token) in tokens.enumerated() {
            let word = String(token)
            let key = Self.key(for: word)
            let width = measure(word)
            var item = Item(text: word, key: key, width: width, x: x, shownX: x, born: now, fadeFrom: 0)

            if index < items.count {
                let old = items[index]
                let near = abs(old.x - x) <= Self.largestSlide
                if near, old.text == word {
                    // Untouched: as visible as it was. If an earlier word grew or shrank a
                    // little, it glides the few points over.
                    item.born = old.born
                    item.fadeFrom = old.fadeFrom
                    item.shownX = old.shownX
                    item.previous = old.previous
                    item.changed = old.changed
                } else if near, old.key == key || word.hasPrefix(old.text) || old.text.hasPrefix(word) {
                    // The same word going on ("qilmoqçi" → "qilmoqçiman") or getting its comma:
                    // what was there stays, only the difference fades.
                    item.born = old.born
                    item.fadeFrom = old.fadeFrom
                    item.shownX = old.shownX
                    item.previous = old.text
                    item.changed = now
                } else {
                    item.fadeFrom = Self.correctionOpacity
                }
            } else {
                // Several words at once come in as a short cascade.
                item.born = now + min(Double(arriving) * 0.045, 0.27)
                arriving += 1
            }
            next.append(item)
            x += width + Self.spaceWidth
        }
        items = next
    }

    /// Moves the strip on by one frame and returns how far it is scrolled to the left.
    /// - Parameter viewport: the width the line may take when it is long.
    func advance(to now: TimeInterval, viewport: CGFloat, reduceMotion: Bool) -> CGFloat {
        // Half points are whole pixels on a Retina display: the text rests sharp.
        let target = max(0, ((width - viewport) * 2).rounded() / 2)
        let first = lastTime == 0
        let delta = CGFloat(min(max(now - lastTime, 0), 0.1))
        lastTime = now

        guard !reduceMotion, !first else {
            scroll = target
            scrollVelocity = 0
            for index in items.indices { items[index].shownX = items[index].x }
            return scroll
        }
        guard delta > 0 else { return scroll }

        // A critically damped spring: it starts and stops gently, never overshoots, and keeps
        // its speed when the target moves again, so words arriving in a row make one glide.
        let omega = 2 / Self.scrollTime
        let step = omega * delta
        let decay = 1 / (1 + step + 0.48 * step * step + 0.235 * step * step * step)
        let offset = scroll - target
        let push = (scrollVelocity + omega * offset) * delta
        scrollVelocity = (scrollVelocity - omega * push) * decay
        scroll = target + (offset + push) * decay
        if abs(scroll - target) < 0.05, abs(scrollVelocity) < 1 {
            scroll = target
            scrollVelocity = 0
        }

        let ease = 1 - exp(-delta / 0.07)
        for index in items.indices where items[index].shownX != items[index].x {
            let distance = items[index].x - items[index].shownX
            items[index].shownX = abs(distance) < 0.2 ? items[index].x : items[index].shownX + distance * ease
        }
        return scroll
    }

    /// How a word looks at `now`: fading in, and turning from its earlier text if it had one.
    func look(of item: Item, at now: TimeInterval, reduceMotion: Bool) -> Look {
        let duration = reduceMotion ? 0.12 : Self.fadeDuration
        let progress = min(max((now - item.born) / duration, 0), 1)
        let eased = 1 - pow(1 - progress, 3)
        let opacity = item.fadeFrom + (1 - item.fadeFrom) * eased
        // Only a word that is really new rises into place; a corrected one stays put.
        let drop: CGFloat = reduceMotion || item.fadeFrom > 0 ? 0 : CGFloat(1 - eased) * 2.5
        var look = Look(drop: drop, base: Layer(text: item.text, opacity: opacity))

        guard let previous = item.previous, !reduceMotion else { return look }
        let turned = min(max((now - item.changed) / Self.morphDuration, 0), 1)
        guard turned < 1 else { return look }
        let amount = turned * turned * (3 - 2 * turned)
        // The letters both texts share are drawn once, so they keep their weight; only the
        // part that differs is drawn over them, cut off where the shared part ends.
        if item.text.hasPrefix(previous) {
            look.base = Layer(text: previous, opacity: opacity)
            look.over = Layer(text: item.text, opacity: opacity * amount, from: measure(previous))
        } else if previous.hasPrefix(item.text) {
            look.over = Layer(text: previous, opacity: opacity * (1 - amount), from: item.width)
        } else {
            look.base = Layer(text: previous, opacity: opacity * (1 - amount))
            look.over = Layer(text: item.text, opacity: opacity * amount)
        }
        return look
    }

    private func measure(_ word: String) -> CGFloat {
        if let known = widths[word] { return known }
        let width = (word as NSString).size(withAttributes: [.font: Self.font]).width
        widths[word] = width
        return width
    }

    private static func key(for word: String) -> String {
        let letters = word.lowercased().filter { $0.isLetter || $0.isNumber }
        return letters.isEmpty ? word : letters
    }
}

/// Draws the live transcript: one line that keeps its end in view. When the line is too long
/// its head fades out on the left instead of ending in an ellipsis.
struct TranscriptTicker: View {
    let strip: TranscriptStrip
    /// Width of the whole line; the capsule grows with it up to `maxWidth`.
    let contentWidth: CGFloat
    var maxWidth: CGFloat = 340

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let font = Font(TranscriptStrip.font as CTFont)
    private static let gap: CGFloat = 10
    private static let leadingFade: CGFloat = 28
    private static let trailingFade: CGFloat = 26

    var body: some View {
        TimelineView(.animation) { _ in
            let now = LevelMeter.now
            let scroll = strip.advance(to: now, viewport: maxWidth, reduceMotion: reduceMotion)
            Canvas { context, size in
                // Soft edges instead of hard cuts. Left: the further the line has run off, the
                // more its head fades. Right: a word that has not been scrolled (or grown)
                // into view yet comes in from under a fade rather than being sliced.
                let hidden = strip.width - scroll - size.width
                let leading = min(1, max(0, scroll) / Self.leadingFade)
                let trailing = min(1, max(0, hidden) / 10)
                if leading > 0.01 || trailing > 0.01 {
                    let width = max(size.width, 1)
                    context.clipToLayer { mask in
                        mask.fill(
                            Path(CGRect(origin: .zero, size: size)),
                            with: .linearGradient(
                                Gradient(stops: [
                                    .init(color: .white.opacity(1 - leading), location: 0),
                                    .init(color: .white, location: min(0.45, Self.leadingFade / width)),
                                    .init(color: .white, location: max(0.55, 1 - Self.trailingFade / width)),
                                    .init(color: .white.opacity(1 - trailing), location: 1),
                                ]),
                                startPoint: .zero,
                                endPoint: CGPoint(x: size.width, y: 0)
                            )
                        )
                    }
                }
                // From the newest word back, until they are out of view on the left.
                for item in strip.items.reversed() {
                    let x = item.shownX - scroll
                    if x + item.width < 0 { break }
                    if x > size.width { continue }
                    let look = strip.look(of: item, at: now, reduceMotion: reduceMotion)
                    let point = CGPoint(x: x, y: size.height / 2 + look.drop)
                    for layer in [look.base, look.over] {
                        guard let layer, layer.opacity > 0.01 else { continue }
                        var drawing = context
                        drawing.opacity = layer.opacity
                        if layer.from > 0 {
                            drawing.clip(to: Path(CGRect(
                                x: point.x + layer.from, y: 0, width: size.width, height: size.height
                            )))
                        }
                        drawing.draw(Text(verbatim: layer.text).font(Self.font), at: point, anchor: .leading)
                    }
                }
            }
        }
        // One point of slack: the last glyph's edge must not be clipped.
        .frame(width: contentWidth > 0 ? min(contentWidth + 1, maxWidth) : 0, height: 20)
        // The gap to the waveform exists only once there is text.
        .padding(.leading, contentWidth > 0 ? Self.gap : 0)
        // No bounce here, and it keeps its speed when retargeted, so the capsule widens in
        // one motion while words keep coming.
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .smooth(duration: 0.3), value: contentWidth)
    }
}
