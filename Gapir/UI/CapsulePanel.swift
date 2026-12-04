// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Observation
import SwiftUI

/// What the capsule shows. View state only: the dictation itself is tracked by `AppState`.
@MainActor
@Observable
final class CapsuleModel {
    enum Stage: Equatable {
        case listening
        case processing
        case done
        case noSpeech
        case cancelled
        case error(String)
    }

    var stage: Stage = .listening
    /// Drives the appear / disappear transition.
    var isPresented = false
    /// Width of the live transcript's line, 0 when there is none. This is what the views
    /// observe; the line itself is in `transcript` and is drawn frame by frame.
    private(set) var transcriptWidth: CGFloat = 0
    var placement: CapsulePosition = .bottom
    /// Each increment plays one shake.
    var shakes = 0

    @ObservationIgnored let meter: LevelMeter
    @ObservationIgnored let waveform = WaveformRenderer()
    @ObservationIgnored let transcript = TranscriptStrip()

    var hasTranscript: Bool { transcriptWidth > 0 }

    init(meter: LevelMeter) {
        self.meter = meter
    }

    func setTranscript(_ text: String) {
        transcript.update(text, at: LevelMeter.now)
        let width = transcript.width
        if width != transcriptWidth { transcriptWidth = width }
    }

    func clearTranscript() {
        transcript.reset()
        if transcriptWidth != 0 { transcriptWidth = 0 }
    }
}

/// The window the capsule lives in: floats over everything, belongs to no app's focus.
final class CapsulePanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        level = .floating
        isFloatingPanel = true
        // Clicks fall through to whatever is underneath.
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        // An accessory app is never "active"; without this the panel would hide at once.
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        // The capsule draws its own shadow; a window shadow would outline the whole panel.
        hasShadow = false
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
    }

    // The two overrides that guarantee the panel can never take keyboard focus.
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Shows, updates and hides the capsule, and times its closing animations.
@MainActor
final class CapsuleController {
    enum Outcome: Equatable {
        case done
        case noSpeech
        case cancelled
        case error(String)
    }

    /// Size of the (transparent, click-through) panel. Larger than the capsule ever gets, so
    /// the capsule can grow, shake and cast its shadow without the window being resized.
    private static let panelSize = NSSize(width: 680, height: 150)
    /// Room between the capsule and the panel edge it sits against.
    static let edgePadding: CGFloat = 40
    /// Gap between the capsule and the Dock (or the screen edge when the Dock is hidden).
    private static let gapAboveDock: CGFloat = 80
    private static let gapBelowMenuBar: CGFloat = 14

    let model: CapsuleModel
    private var panel: CapsulePanel?
    private var closing: Task<Void, Never>?

    init(meter: LevelMeter) {
        model = CapsuleModel(meter: meter)
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    // MARK: Stages

    func showListening(placement: CapsulePosition) {
        closing?.cancel()
        closing = nil
        model.placement = placement
        model.clearTranscript()
        model.waveform.reset()
        model.stage = .listening
        present()
    }

    func setTranscript(_ text: String) {
        guard model.stage == .listening else { return }
        model.setTranscript(text)
    }

    func showProcessing() {
        guard model.isPresented else { return }
        model.waveform.setMode(.processing)
        model.stage = .processing
    }

    /// Shows the outcome, then closes the capsule after a time that fits it.
    func finish(_ outcome: Outcome, placement: CapsulePosition) {
        closing?.cancel()
        let hold: Duration
        switch outcome {
        case .done:
            model.stage = .done
            hold = .milliseconds(420)
        case .noSpeech:
            model.stage = .noSpeech
            shake()
            hold = .milliseconds(1100)
        case .cancelled:
            model.stage = .cancelled
            shake()
            hold = .milliseconds(480)
        case .error(let message):
            model.stage = .error(message)
            shake()
            hold = .milliseconds(2600)
        }
        if !model.isPresented {
            // An error before the capsule was up (no model, no permission): show it now.
            model.placement = placement
            model.clearTranscript()
            present()
        }
        closing = Task { [weak self] in
            try? await Task.sleep(for: hold)
            guard !Task.isCancelled else { return }
            await self?.dismiss()
        }
    }

    /// Closes without ceremony: the hold turned out to be a key combination.
    func dismissQuietly() {
        closing?.cancel()
        closing = Task { [weak self] in await self?.dismiss() }
    }

    // MARK: Window

    private func present() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.setFrame(frame(for: model.placement), display: false)
        // orderFrontRegardless shows the window without activating the app or making the
        // panel key: the user's app keeps the keyboard.
        panel.orderFrontRegardless()
        model.isPresented = true
    }

    private func dismiss() async {
        model.isPresented = false
        // Let the exit transition finish before the window goes.
        try? await Task.sleep(for: .milliseconds(320))
        guard !Task.isCancelled, !model.isPresented else { return }
        panel?.orderOut(nil)
    }

    private func shake() {
        withAnimation(.linear(duration: 0.42)) {
            model.shakes += 1
        }
    }

    private func makePanel() -> CapsulePanel {
        let panel = CapsulePanel(contentRect: NSRect(origin: .zero, size: Self.panelSize))
        let host = NSHostingView(rootView: CapsuleRootView(model: model))
        // The window's size is ours to decide, not the content's.
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: Self.panelSize)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        return panel
    }

    /// Bottom-center (or top-center) of the screen the mouse pointer is on.
    private func frame(for placement: CapsulePosition) -> NSRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let screen else { return NSRect(origin: .zero, size: Self.panelSize) }
        // visibleFrame leaves out the menu bar and a visible Dock.
        let visible = screen.visibleFrame
        let size = Self.panelSize
        let x = visible.midX - size.width / 2
        let y: CGFloat = switch placement {
        case .bottom:
            visible.minY + Self.gapAboveDock - Self.edgePadding
        case .top:
            visible.maxY - Self.gapBelowMenuBar + Self.edgePadding - size.height
        }
        return NSRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }

    // MARK: Checks

    /// Where keyboard focus is, for verifying that showing the capsule changes nothing.
    var focusReport: String {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"
        let panelState = panel.map { "visible=\($0.isVisible) key=\($0.isKeyWindow) main=\($0.isMainWindow) canBecomeKey=\($0.canBecomeKey) ignoresMouse=\($0.ignoresMouseEvents) window=\($0.windowNumber) frame=\(Int($0.frame.minX)),\(Int($0.frame.minY)),\(Int($0.frame.width)),\(Int($0.frame.height))" } ?? "no panel"
        return "frontmost=\(front) gapirActive=\(NSApp.isActive) keyWindow=\(NSApp.keyWindow == nil ? "none" : "some") panel[\(panelState)]"
    }
}
