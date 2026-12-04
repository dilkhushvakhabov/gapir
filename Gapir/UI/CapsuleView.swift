// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// The spring every capsule change uses.
private let capsuleSpring = Animation.spring(response: 0.35, dampingFraction: 0.75)

/// Fills the transparent panel and places the capsule against its bottom or top edge.
struct CapsuleRootView: View {
    let model: CapsuleModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: model.placement == .bottom ? .bottom : .top) {
            Color.clear
            if model.isPresented {
                CapsuleView(model: model)
                    .padding(model.placement == .bottom ? .bottom : .top, CapsuleController.edgePadding)
                    .transition(presence)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? .easeInOut(duration: 0.18) : capsuleSpring, value: model.isPresented)
    }

    /// In: grows from 85 % while sliding a few points towards its place. Out: shrinks and fades.
    private var presence: AnyTransition {
        guard !reduceMotion else { return .opacity }
        let slide: CGFloat = model.placement == .bottom ? 12 : -12
        return .asymmetric(
            insertion: .modifier(
                active: PresenceModifier(scale: 0.85, opacity: 0, offset: slide),
                identity: PresenceModifier(scale: 1, opacity: 1, offset: 0)
            ),
            removal: .modifier(
                active: PresenceModifier(scale: 0.8, opacity: 0, offset: 0),
                identity: PresenceModifier(scale: 1, opacity: 1, offset: 0)
            ).animation(.easeIn(duration: 0.2))
        )
    }
}

private struct PresenceModifier: ViewModifier {
    var scale: CGFloat
    var opacity: Double
    var offset: CGFloat

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale)
            .opacity(opacity)
            .offset(y: offset)
    }
}

/// The capsule itself: indicator, waveform and text on glass.
struct CapsuleView: View {
    let model: CapsuleModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let height: CGFloat = 44

    private var stage: CapsuleModel.Stage { model.stage }

    private var showsWaveform: Bool { stage == .listening || stage == .processing }

    /// Text for the stages that explain themselves.
    private var message: String? {
        switch stage {
        case .noSpeech: String(localized: "Nutq aniqlanmadi")
        case .error(let text): text
        case .listening, .processing, .done, .cancelled: nil
        }
    }

    /// Stages that are just an icon collapse the capsule into a circle.
    private var isIconOnly: Bool { stage == .done || stage == .cancelled }

    var body: some View {
        HStack(spacing: 10) {
            indicator

            if showsWaveform {
                HStack(spacing: 0) {
                    WaveformView(meter: model.meter, renderer: model.waveform)
                    // Always there while listening, zero wide until the first word: the line
                    // then grows out of the waveform in one motion instead of popping in.
                    TranscriptTicker(strip: model.transcript, contentWidth: model.transcriptWidth)
                        .opacity(stage == .processing ? 0.55 : 1)
                }
                .transition(collapse)
            }

            if let message {
                Text(message)
                    .font(.system(size: 13.5, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
                    .transition(collapse)
            }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, isIconOnly ? 0 : 16)
        .frame(minWidth: Self.height)
        .frame(height: Self.height)
        // While the capsule is still widening, nothing may be drawn outside its shape.
        .clipShape(Capsule(style: .continuous))
        .modifier(CapsuleSurface(tint: tint))
        .modifier(ShakeEffect(travel: reduceMotion ? 0 : 9, progress: CGFloat(model.shakes)))
        .animation(reduceMotion ? .easeInOut(duration: 0.18) : capsuleSpring, value: stage)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    @ViewBuilder
    private var indicator: some View {
        switch stage {
        case .listening:
            RecordingDot()
                .transition(collapse)
        case .processing:
            EmptyView()
        case .done:
            CheckmarkView()
                .frame(width: 18, height: 18)
                .transition(collapse)
        case .cancelled:
            Image(systemName: "xmark")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.secondary)
                .transition(collapse)
        case .noSpeech:
            Image(systemName: "mic.slash.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .transition(collapse)
        case .error:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold))
                .symbolRenderingMode(.multicolor)
                .transition(collapse)
        }
    }

    /// Parts come and go by scaling with a fade, so the capsule seems to breathe around them.
    private var collapse: AnyTransition {
        reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity)
    }

    private var tint: Color? {
        switch stage {
        case .done: .green.opacity(0.22)
        case .error: .orange.opacity(0.16)
        case .listening, .processing, .noSpeech, .cancelled: nil
        }
    }

    private var accessibilityText: String {
        switch stage {
        case .listening: String(localized: "Tinglanmoqda")
        case .processing: String(localized: "Qayta işlanmoqda")
        case .done: String(localized: "Tayyor")
        case .cancelled: String(localized: "Bekor qilindi")
        case .noSpeech: String(localized: "Nutq aniqlanmadi")
        case .error(let text): text
        }
    }
}

// MARK: - Surface

/// The capsule's material: Liquid Glass where the system has it, a blur behind the window
/// before that.
private struct CapsuleSurface: ViewModifier {
    var tint: Color?

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !LegacySurface.isForced {
            content
                .glassEffect(tint.map { Glass.regular.tint($0) } ?? .regular, in: .capsule)
        } else {
            content
                .background {
                    ZStack {
                        VisualEffectBlur(material: .hudWindow)
                        if let tint { tint }
                    }
                    .clipShape(Capsule(style: .continuous))
                }
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(.white.opacity(0.16), lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.28), radius: 16, y: 8)
        }
    }
}

/// Lets the pre-macOS 26 look be checked on a newer system: launch with `--legacy-surface`.
enum LegacySurface {
    static let isForced = CommandLine.arguments.contains("--legacy-surface")
}

/// `NSVisualEffectView` for SwiftUI: blurs what is behind the window.
struct VisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        // The capsule's window is never key; without this the blur would look inactive.
        view.state = .active
        view.material = material
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}

// MARK: - Parts

/// The red recording light: a steady dot with a ring that expands and fades.
private struct RecordingDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if !reduceMotion {
                PhaseAnimator([0.0, 1.0]) { phase in
                    Circle()
                        .stroke(Color.red.opacity(0.7), lineWidth: 1.5)
                        .scaleEffect(1 + 1.5 * phase)
                        .opacity(1 - phase)
                } animation: { phase in
                    // Expand slowly, snap back unseen (the ring is transparent by then).
                    phase == 1 ? .easeOut(duration: 1.1) : .linear(duration: 0.01)
                }
            }
            Circle()
                .fill(Color.red)
        }
        .frame(width: 8, height: 8)
        .padding(.horizontal, 3)
    }
}

/// A check mark that draws itself.
private struct CheckmarkView: View {
    @State private var drawn: CGFloat = 0
    @State private var scale: CGFloat = 0.6
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        CheckmarkShape()
            .trim(from: 0, to: drawn)
            .stroke(Color.green, style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
            .scaleEffect(scale)
            .onAppear {
                if reduceMotion {
                    drawn = 1
                    scale = 1
                } else {
                    withAnimation(.easeOut(duration: 0.26).delay(0.04)) { drawn = 1 }
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.58)) { scale = 1 }
                }
            }
    }
}

private struct CheckmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.14, y: rect.minY + rect.height * 0.54))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.40, y: rect.minY + rect.height * 0.80))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.88, y: rect.minY + rect.height * 0.22))
        return path
    }
}

/// A horizontal shake that dies away. Animate `progress` to the next whole number to play it.
private struct ShakeEffect: GeometryEffect {
    var travel: CGFloat
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let fraction = progress - progress.rounded(.down)
        // Three swings, each smaller than the last; exactly zero at rest.
        let x = travel * sin(fraction * .pi * 6) * (1 - fraction)
        return ProjectionTransform(CGAffineTransform(translationX: x, y: 0))
    }
}
