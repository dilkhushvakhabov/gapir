// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Simulates the seven bars of the capsule, one step per display frame.
///
/// Plain mutable state, not observed: `WaveformView` asks for a frame on every tick of its
/// timeline, so nothing here needs to invalidate SwiftUI.
@MainActor
final class WaveformRenderer {
    enum Mode: Equatable {
        /// Bars follow the microphone.
        case listening
        /// Bars collapse into a row of dots with a light running across.
        case processing
    }

    struct Frame: Equatable {
        /// Height of each bar, 0...1 of the available height.
        var heights: [CGFloat]
        var opacities: [CGFloat]
    }

    static let barCount = 7

    /// How much of the level each bar takes: tallest in the middle.
    private static let profile: [CGFloat] = [0.42, 0.66, 0.88, 1.0, 0.88, 0.66, 0.42]
    /// Each bar hears the level a little later the farther it is from the middle, so sound
    /// seems to spread outwards.
    private static let delayPerStep: TimeInterval = 0.045
    /// Per-bar speeds and phases of the slow drift that keeps the bars from moving in step.
    private static let driftSpeed: [Double] = [6.1, 7.9, 5.3, 8.6, 6.7, 9.2, 5.8]
    private static let driftPhase: [Double] = [0.0, 1.9, 4.1, 0.7, 3.2, 5.4, 2.6]

    private var heights = [CGFloat](repeating: 0.12, count: barCount)
    private var velocities = [CGFloat](repeating: 0, count: barCount)
    private var level: CGFloat = 0
    private var history: [(time: TimeInterval, level: CGFloat)] = []
    private var lastTime: TimeInterval?
    private var mode: Mode = .listening
    private var modeChangedAt: TimeInterval = 0

    func setMode(_ newMode: Mode, at time: TimeInterval = LevelMeter.now) {
        guard newMode != mode else { return }
        mode = newMode
        modeChangedAt = time
    }

    func reset() {
        heights = [CGFloat](repeating: 0.12, count: Self.barCount)
        velocities = [CGFloat](repeating: 0, count: Self.barCount)
        level = 0
        history.removeAll(keepingCapacity: true)
        lastTime = nil
        mode = .listening
    }

    /// Advances the simulation to `time` and returns what to draw.
    func advance(to time: TimeInterval, level input: Float, reduceMotion: Bool) -> Frame {
        // A long gap (the view was off screen) must not turn into one huge step.
        let delta = CGFloat(min(max(time - (lastTime ?? time), 0), 1.0 / 20.0))
        lastTime = time

        // Follow the level: quick to rise, slower to fall, like a level meter.
        let target = CGFloat(input)
        let timeConstant: CGFloat = target > level ? 0.045 : 0.16
        level += (target - level) * (1 - exp(-delta / timeConstant))
        history.append((time, level))
        history.removeAll { time - $0.time > 0.6 }

        switch mode {
        case .listening:
            return listeningFrame(time: time, delta: delta, reduceMotion: reduceMotion)
        case .processing:
            return processingFrame(time: time, delta: delta, reduceMotion: reduceMotion)
        }
    }

    private func listeningFrame(time: TimeInterval, delta: CGFloat, reduceMotion: Bool) -> Frame {
        let center = (Self.barCount - 1) / 2
        for index in 0..<Self.barCount {
            let delay = Double(abs(index - center)) * Self.delayPerStep
            let heard = delayedLevel(at: time - delay)

            // Never fully still: a slow breath even in silence.
            let breath = reduceMotion ? 0 : 0.035 * CGFloat(sin(time * 2.3 + Double(index) * 0.85))
            let rest: CGFloat = 0.13 + breath
            // Uneven drift so neighbours do not move as one block.
            let drift = reduceMotion ? 0.8 : 0.62 + 0.38 * CGFloat(sin(time * Self.driftSpeed[index] + Self.driftPhase[index]))
            let goal = min(1, rest + heard * Self.profile[index] * drift * 0.95)

            if reduceMotion {
                heights[index] += (goal - heights[index]) * (1 - exp(-delta / 0.09))
            } else {
                // A slightly under-damped spring: the bar overshoots a touch, which reads as energy.
                let stiffness: CGFloat = 520
                let damping: CGFloat = 2 * sqrt(stiffness) * 0.62
                let acceleration = -stiffness * (heights[index] - goal) - damping * velocities[index]
                velocities[index] += acceleration * delta
                heights[index] += velocities[index] * delta
            }
            heights[index] = min(1, max(0.05, heights[index]))
        }
        return Frame(heights: heights, opacities: [CGFloat](repeating: 1, count: Self.barCount))
    }

    private func processingFrame(time: TimeInterval, delta: CGFloat, reduceMotion: Bool) -> Frame {
        // Collapse towards dots.
        for index in 0..<Self.barCount {
            heights[index] += (0 - heights[index]) * (1 - exp(-delta / 0.07))
            velocities[index] = 0
        }
        let elapsed = time - modeChangedAt
        var opacities = [CGFloat](repeating: 0.55, count: Self.barCount)
        var result = heights

        if reduceMotion {
            // No travelling light: the whole row breathes.
            let pulse = 0.55 + 0.3 * CGFloat(sin(elapsed * 3.2))
            opacities = [CGFloat](repeating: pulse, count: Self.barCount)
        } else {
            // A soft highlight runs left to right, again and again.
            let period = 1.05
            let phase = (elapsed.truncatingRemainder(dividingBy: period)) / period
            let position = -1.5 + phase * (Double(Self.barCount) + 2.0)
            for index in 0..<Self.barCount {
                let distance = Double(index) - position
                let glow = CGFloat(exp(-(distance * distance) / (2 * 0.95 * 0.95)))
                opacities[index] = 0.3 + 0.7 * glow
                result[index] = heights[index] + 0.16 * glow
            }
        }
        return Frame(heights: result, opacities: opacities)
    }

    /// The smoothed level as it was at `time`.
    private func delayedLevel(at time: TimeInterval) -> CGFloat {
        guard let last = history.last else { return 0 }
        if time >= last.time { return last.level }
        for entry in history.reversed() where entry.time <= time {
            return entry.level
        }
        return history.first?.level ?? 0
    }
}

/// Seven rounded bars that react to the microphone, drawn once per display frame.
struct WaveformView: View {
    let meter: LevelMeter
    let renderer: WaveformRenderer
    var barWidth: CGFloat = 3.4
    var spacing: CGFloat = 3.0
    var height: CGFloat = 24

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var width: CGFloat {
        CGFloat(WaveformRenderer.barCount) * barWidth + CGFloat(WaveformRenderer.barCount - 1) * spacing
    }

    var body: some View {
        TimelineView(.animation) { _ in
            let now = LevelMeter.now
            let frame = renderer.advance(to: now, level: meter.level(at: now), reduceMotion: reduceMotion)
            Canvas { context, size in
                for index in 0..<WaveformRenderer.barCount {
                    let barHeight = max(barWidth, frame.heights[index] * size.height)
                    let rect = CGRect(
                        x: CGFloat(index) * (barWidth + spacing),
                        y: (size.height - barHeight) / 2,
                        width: barWidth,
                        height: barHeight
                    )
                    let path = Path(roundedRect: rect, cornerRadius: barWidth / 2, style: .continuous)
                    context.opacity = frame.opacities[index]
                    context.fill(path, with: .style(.primary))
                }
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }
}
