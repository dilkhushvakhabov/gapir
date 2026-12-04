// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Asks about a downloaded update: install it and start again, or later.
struct UpdateView: View {
    @Environment(UpdateChecker.self) private var updates
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    let close: () -> Void

    var body: some View {
        let phase = updates.installer.phase
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 92, height: 92)
                .overlay(alignment: .bottomTrailing) { badge(for: phase) }
                .padding(.top, 30)

            title(for: phase)
                .font(.system(size: 21, weight: .bold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
                .padding(.horizontal, 28)

            message(for: phase)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
                .padding(.horizontal, 30)

            actions(for: phase)
                .frame(height: 36)
                .padding(.top, 22)
                .padding(.horizontal, 24)

            footnote(for: phase)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(height: 16)
                .padding(.top, 12)
                .padding(.bottom, 18)
        }
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: phase)
        .onAppear { appeared = true }
    }

    // MARK: Pieces

    @ViewBuilder
    private func badge(for phase: UpdateInstaller.Phase) -> some View {
        Group {
            switch phase {
            case .failed, .unsupported:
                Image(systemName: "exclamationmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .orange)
            case .idle, .preparing, .ready, .installing:
                Image(systemName: "arrow.down.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .tint)
                    .symbolEffect(.bounce, options: .nonRepeating, value: appeared && !reduceMotion)
            }
        }
        .font(.system(size: 28))
        .background(Circle().fill(.background).padding(-2))
        .offset(x: 4, y: 2)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func title(for phase: UpdateInstaller.Phase) -> some View {
        switch phase {
        case .ready(let version), .installing(let version):
            Text("Gapir \(version.description) tayyor")
        case .failed, .unsupported:
            Text("Yangilanişni örnatib bölmadi")
        case .idle, .preparing:
            Text("Yangilaniş yuklab olinmoqda…")
        }
    }

    @ViewBuilder
    private func message(for phase: UpdateInstaller.Phase) -> some View {
        switch phase {
        case .ready, .installing, .idle, .preparing:
            Text("Yangi versiya yuklab olindi va tekşirildi. Örnatiş uçun Gapir bir zumga yopilib, qayta oçiladi.")
        case .failed, .unsupported:
            Text("Gapir özgarmadi. Yangi versiyani sahifadan yuklab olib, qölda örnatişingiz mumkin.")
        }
    }

    @ViewBuilder
    private func actions(for phase: UpdateInstaller.Phase) -> some View {
        switch phase {
        case .ready:
            HStack(spacing: 10) {
                Button("Keyinroq", action: close)
                    .buttonStyle(UpdateButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button {
                    updates.installer.install()
                } label: {
                    Text("Örnatiş va qayta oçiş").frame(maxWidth: .infinity)
                }
                .buttonStyle(UpdateButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
            }
        case .installing, .preparing, .idle:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Örnatilmoqda…").foregroundStyle(.secondary)
            }
        case .failed, .unsupported:
            HStack(spacing: 10) {
                Button("Yopiş", action: close)
                    .buttonStyle(UpdateButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button {
                    updates.openReleasesPage()
                    close()
                } label: {
                    Text("Sahifani oçiş").frame(maxWidth: .infinity)
                }
                .buttonStyle(UpdateButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    @ViewBuilder
    private func footnote(for phase: UpdateInstaller.Phase) -> some View {
        HStack(spacing: 6) {
            if let current = UpdateChecker.currentVersion {
                Text("Sizdagi versiya: \(current.description)")
            }
            if case .ready(let version) = phase, let page = updates.notesPage(for: version) {
                Text(verbatim: "·")
                Link("Nimalar yangi?", destination: page)
            }
        }
    }
}

/// The window's buttons, drawn here rather than by the system.
///
/// This window comes up while another app is in front, and in a window that is not the active
/// one the system's prominent button, and tinted glass as well, lose their color: the main
/// button then looks switched off. A plain fill keeps its color.
private struct UpdateButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(prominent ? .semibold : .regular)
            .foregroundStyle(prominent ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 18)
            .frame(height: 34)
            .modifier(Plate(prominent: prominent))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }

    private struct Plate: ViewModifier {
        let prominent: Bool

        func body(content: Content) -> some View {
            if prominent {
                content
                    .background(.tint, in: Capsule())
                    .overlay {
                        // A little light from above, so that the fill does not look flat.
                        Capsule()
                            .fill(LinearGradient(colors: [.white.opacity(0.16), .clear], startPoint: .top, endPoint: .bottom))
                            .allowsHitTesting(false)
                    }
            } else if #available(macOS 26.0, *) {
                content.glassEffect(.regular.interactive(), in: .capsule)
            } else {
                content.background(.quaternary, in: Capsule())
            }
        }
    }
}
