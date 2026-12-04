// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// First-run walk-through: permissions, the model, and a place to try dictation.
struct OnboardingView: View {
    enum Step: Int, CaseIterable, Identifiable {
        case welcome
        case microphone
        case accessibility
        case inputMonitoring
        case model
        case ready

        var id: Int { rawValue }
    }

    /// Closes the window.
    let onFinish: () -> Void

    @Environment(AppSettings.self) private var settings
    @Environment(PermissionsManager.self) private var permissions
    @Environment(ModelManager.self) private var models
    @Environment(DictationController.self) private var dictation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var step: Step = OnboardingView.initialStep
    /// Which way the pages slide: forward or back.
    @State private var forward = true
    @State private var trial = ""
    @FocusState private var trialFocused: Bool

    private let spring = Animation.spring(response: 0.42, dampingFraction: 0.82)

    private static var initialStep: Step {
        #if DEBUG
        if let raw = DebugOptions.onboardingStep, let step = Step(rawValue: raw) { return step }
        #endif
        return .welcome
    }

    /// Input Monitoring is only a step when the hotkey still does not work with Accessibility.
    private var steps: [Step] {
        Step.allCases.filter { candidate in
            candidate != .inputMonitoring || needsInputMonitoring
        }
    }

    private var needsInputMonitoring: Bool {
        permissions.accessibility == .granted && !dictation.isHotkeyActive
    }

    var body: some View {
        ZStack {
            OnboardingBackdrop()

            VStack(spacing: 0) {
                ZStack {
                    page(for: step)
                        .id(step)
                        .transition(pageTransition)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                footer
            }
            .padding(.horizontal, 44)
            .padding(.top, 56)
            .padding(.bottom, 28)
        }
        .frame(width: 560, height: 640)
        .onAppear { permissions.beginWatching() }
        .onDisappear { permissions.endWatching() }
        // Move on by itself once the thing a step asks for is done.
        .onChange(of: isCurrentStepSatisfied) { _, satisfied in
            guard satisfied, step != .welcome, step != .ready else { return }
            advance(after: .milliseconds(700))
        }
    }

    // MARK: Pages

    @ViewBuilder
    private func page(for step: Step) -> some View {
        switch step {
        case .welcome:
            OnboardingPage(
                title: "Gapir’ga xuş kelibsiz",
                subtitle: "Tugmani bosib turing, gapiring, qöyib yuboring: aytganingiz faol oynaga yoziladi. Hammasi şu kompyuterning özida, internetsiz işlaydi."
            ) {
                WelcomeHero()
            } detail: {
                HStack(spacing: 10) {
                    KeyCap(symbol: settings.hotkey.symbol, text: String(localized: settings.hotkey.shortTitle))
                    Image(systemName: "arrow.right")
                        .foregroundStyle(.tertiary)
                    Label("gapiring", systemImage: "waveform")
                    Image(systemName: "arrow.right")
                        .foregroundStyle(.tertiary)
                    Label("matn", systemImage: "text.cursor")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }

        case .microphone:
            PermissionPage(kind: .microphone, status: permissions.microphone) {
                Text("Yozuv faqat tugma bosib turilganda boşlanadi va heç qayerga yuborilmaydi.")
            }

        case .accessibility:
            PermissionPage(kind: .accessibility, status: permissions.accessibility) {
                VStack(alignment: .leading, spacing: 6) {
                    InstructionLine(number: 1, text: "“Ruxsat beriş” ni bosing: System Settings oçiladi.")
                    InstructionLine(number: 2, text: "Privacy & Security › Accessibility röyxatida Gapir’ni yoqing.")
                    InstructionLine(number: 3, text: "Şu oynaga qayting: Gapir özi payqaydi.")
                }
            }

        case .inputMonitoring:
            PermissionPage(
                kind: .inputMonitoring,
                status: dictation.isHotkeyActive ? .granted : permissions.inputMonitoring
            ) {
                Text("Bu Mac’da tezkor tugmani eşitiş uçun yana şu ruxsat kerak ekan. System Settings Gapir’ni qayta oçişni sörasa, rozi böling.")
            }

        case .model:
            OnboardingPage(
                title: "Nutq modeli",
                subtitle: "Gapir nutqni tinyasr modeli bilan taniydi. U bir marta yuklab olinadi va keyin internetsiz işlaydi."
            ) {
                HeroSymbol(name: models.isReady ? "checkmark.seal.fill" : "arrow.down.circle.fill", done: models.isReady)
            } detail: {
                ModelStep()
            }

        case .ready:
            OnboardingPage(
                title: "Hammasi tayyor",
                subtitle: "Gapiriş uçun \(String(localized: settings.hotkey.shortTitle)) tugmasini bosib turing. Quyida sinab köring."
            ) {
                HeroSymbol(name: "checkmark.circle.fill", done: true)
            } detail: {
                VStack(alignment: .leading, spacing: 8) {
                    TextEditor(text: $trial)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .padding(10)
                        .frame(height: 96)
                        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .focused($trialFocused)
                        .overlay(alignment: .topLeading) {
                            if trial.isEmpty {
                                Text("Masalan: “Salom, bugun havo juda yaxşi.”")
                                    .foregroundStyle(.tertiary)
                                    .padding(.horizontal, 15)
                                    .padding(.vertical, 10)
                                    .allowsHitTesting(false)
                            }
                        }
                    Label("Gapir menyu satrida turadi: mikrofon belgisi.", systemImage: "menubar.arrow.up.rectangle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .onAppear { trialFocused = true }
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(spacing: 18) {
            HStack(spacing: 7) {
                ForEach(steps) { candidate in
                    Capsule()
                        .fill(candidate == step ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                        .frame(width: candidate == step ? 20 : 7, height: 7)
                }
            }
            .animation(reduceMotion ? nil : spring, value: step)

            HStack {
                if step != .welcome {
                    Button("Orqaga") { go(to: previousStep) }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if step != .ready, step != .welcome, !isCurrentStepSatisfied {
                    Button("Keyinroq") { go(to: nextStep) }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 8)
                }
                primaryButton
            }
        }
    }

    @ViewBuilder
    private var primaryButton: some View {
        let title: LocalizedStringKey = switch step {
        case .welcome: "Boşlaş"
        case .ready: "Tayyor"
        default: "Davom etiş"
        }
        Button {
            if step == .ready {
                settings.onboardingCompleted = true
                onFinish()
            } else {
                go(to: nextStep)
            }
        } label: {
            Text(title)
                .fontWeight(.semibold)
                .frame(minWidth: 96)
        }
        .keyboardShortcut(.defaultAction)
        .controlSize(.large)
        .prominentGlassButton()
        .disabled(step != .welcome && step != .ready && !isCurrentStepSatisfied)
    }

    // MARK: Navigation

    private var isCurrentStepSatisfied: Bool {
        switch step {
        case .welcome, .ready: true
        case .microphone: permissions.microphone == .granted
        case .accessibility: permissions.accessibility == .granted
        case .inputMonitoring: dictation.isHotkeyActive
        case .model: models.isReady
        }
    }

    private var nextStep: Step {
        let all = steps
        guard let index = all.firstIndex(of: step), index + 1 < all.count else { return .ready }
        return all[index + 1]
    }

    private var previousStep: Step {
        let all = steps
        guard let index = all.firstIndex(of: step), index > 0 else { return .welcome }
        return all[index - 1]
    }

    private func go(to target: Step) {
        forward = target.rawValue > step.rawValue
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : spring) {
            step = target
        }
    }

    private func advance(after delay: Duration) {
        let from = step
        Task {
            try? await Task.sleep(for: delay)
            // Only if the user has not moved on meanwhile.
            guard step == from, isCurrentStepSatisfied else { return }
            go(to: nextStep)
        }
    }

    private var pageTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .offset(x: forward ? 60 : -60).combined(with: .opacity),
            removal: .offset(x: forward ? -60 : 60).combined(with: .opacity)
        )
    }
}

// MARK: - Page building blocks

private struct OnboardingPage<Hero: View, Detail: View>: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    @ViewBuilder var hero: Hero
    @ViewBuilder var detail: Detail

    var body: some View {
        VStack(spacing: 0) {
            hero
                .frame(height: 150)

            Text(title)
                .font(.system(size: 28, weight: .bold))
                .multilineTextAlignment(.center)
                .padding(.top, 22)

            Text(subtitle)
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)

            detail
                .padding(.top, 26)

            Spacer(minLength: 0)
        }
    }
}

private struct PermissionPage<Detail: View>: View {
    let kind: PermissionKind
    let status: PermissionStatus
    @ViewBuilder var detail: Detail

    @Environment(PermissionsManager.self) private var permissions

    private var granted: Bool { status == .granted }

    var body: some View {
        VStack(spacing: 0) {
            HeroSymbol(name: kind.symbol, done: granted)
                .frame(height: 150)

            Text(kind.title)
                .font(.system(size: 28, weight: .bold))
                .padding(.top, 22)

            Text(kind.explanation)
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)

            detail
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 22)

            Group {
                if granted {
                    Label("Ruxsat berilgan", systemImage: "checkmark.circle.fill")
                        .font(.headline)
                        .foregroundStyle(.green)
                        .transition(.scale(scale: 0.7).combined(with: .opacity))
                } else {
                    Button {
                        permissions.request(kind)
                    } label: {
                        Label("Ruxsat beriş", systemImage: "hand.raised.fill")
                            .frame(minWidth: 150)
                    }
                    .controlSize(.large)
                    .transition(.opacity)
                }
            }
            .padding(.top, 26)
            .animation(.spring(response: 0.35, dampingFraction: 0.7), value: granted)

            Spacer(minLength: 0)
        }
    }
}

private struct InstructionLine: View {
    let number: Int
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: "\(number)")
                .font(.caption.weight(.bold))
                .frame(width: 20, height: 20)
                .background(.quaternary, in: Circle())
            Text(text)
        }
    }
}

/// The big symbol at the top of a page. It turns green and bounces when the step is done.
private struct HeroSymbol: View {
    let name: String
    let done: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: done ? "checkmark" : name)
            .font(.system(size: 54, weight: .semibold))
            .foregroundStyle(done ? AnyShapeStyle(.green) : AnyShapeStyle(.tint))
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce, options: .nonRepeating, value: done)
            .frame(width: 124, height: 124)
            .heroGlass()
            .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.7), value: done)
    }
}

/// The welcome page's hero: the capsule's own waveform, moved by a synthetic voice.
private struct WelcomeHero: View {
    @State private var demo = DemoVoice()

    var body: some View {
        WaveformView(meter: demo.meter, renderer: demo.renderer, barWidth: 9, spacing: 8, height: 64)
            .foregroundStyle(.tint)
            .frame(width: 190, height: 124)
            .heroGlass(shape: .capsule)
            .onAppear { demo.start() }
            .onDisappear { demo.stop() }
    }
}

private struct KeyCap: View {
    let symbol: String
    let text: String

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.callout.weight(.medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// The model step: download with progress, or pick a file.
private struct ModelStep: View {
    @Environment(ModelManager.self) private var models

    var body: some View {
        VStack(spacing: 14) {
            switch models.status {
            case .ready:
                Label("\(models.selectedModelName) modeli tayyor", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(.green)
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
            case .downloading(let fraction):
                VStack(spacing: 8) {
                    ProgressView(value: fraction)
                        .frame(width: 280)
                    Text("Yuklab olinmoqda… \(Int(fraction * 100))%")
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Button("Bekor qiliş") { models.cancelDownload() }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
            case .unpacking, .loading:
                VStack(spacing: 8) {
                    ProgressView()
                    Text("Model tayyorlanmoqda…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            case .missing, .failed:
                if case .failed(let reason) = models.status {
                    Label(reason, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let model = models.selectedDescriptor ?? ModelCatalog.model(id: ModelCatalog.defaultModelID) {
                    Button {
                        models.download(model)
                    } label: {
                        Label(
                            "\(ModelCatalog.displayName(for: model)) modelini yuklab oliş (\(ModelSettingsSize.megabytes(model.downloadSize)))",
                            systemImage: "arrow.down.circle.fill"
                        )
                        .frame(minWidth: 240)
                    }
                    .controlSize(.large)
                }
                Button("Kompyuterdagi faylni tanlaş…") { models.chooseLocalFile() }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: models.status)
    }
}

enum ModelSettingsSize {
    static func megabytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

// MARK: - Look

/// A slow, soft wash of colour behind the onboarding pages.
private struct OnboardingBackdrop: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Rectangle().fill(.background)
            if #available(macOS 15.0, *) {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
                    let time = timeline.date.timeIntervalSinceReferenceDate
                    MeshGradient(
                        width: 3, height: 3,
                        points: [
                            [0, 0], [0.5, 0], [1, 0],
                            [0, 0.5],
                            [Float(0.5 + 0.12 * sin(time * 0.45)), Float(0.45 + 0.1 * cos(time * 0.37))],
                            [1, 0.5],
                            [0, 1], [0.5, 1], [1, 1],
                        ],
                        colors: [
                            .accentColor.opacity(0.30), .purple.opacity(0.16), .clear,
                            .blue.opacity(0.14), .accentColor.opacity(0.10), .clear,
                            .clear, .clear, .clear,
                        ]
                    )
                }
            } else {
                LinearGradient(
                    colors: [.accentColor.opacity(0.22), .clear],
                    startPoint: .topLeading, endPoint: .center
                )
            }
        }
        .ignoresSafeArea()
    }
}

private extension View {
    /// The hero's plate: Liquid Glass on macOS 26 and later, a material before that.
    @ViewBuilder
    func heroGlass(shape: HeroShape = .circle) -> some View {
        if #available(macOS 26.0, *) {
            switch shape {
            case .circle: glassEffect(.regular, in: .circle)
            case .capsule: glassEffect(.regular, in: .capsule)
            }
        } else {
            switch shape {
            case .circle:
                background(.regularMaterial, in: Circle())
                    .overlay { Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.5) }
            case .capsule:
                background(.regularMaterial, in: Capsule())
                    .overlay { Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.5) }
            }
        }
    }

    /// The main button: the glass prominent style where it exists.
    @ViewBuilder
    func prominentGlassButton() -> some View {
        if #available(macOS 26.0, *) {
            buttonStyle(.glassProminent)
        } else {
            buttonStyle(.borderedProminent)
        }
    }
}

private enum HeroShape {
    case circle
    case capsule
}
