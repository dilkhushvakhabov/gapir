// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import ApplicationServices
import AVFoundation
import Observation

enum PermissionKind: String, CaseIterable, Identifiable, Sendable {
    /// Recording speech.
    case microphone
    /// Posting keystrokes into other apps; it also lets the hotkey tap listen.
    case accessibility
    /// Listening to the hotkey when Accessibility alone does not cover it.
    case inputMonitoring

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .microphone: "Mikrofon"
        case .accessibility: "Accessibility"
        case .inputMonitoring: "Input Monitoring"
        }
    }

    var explanation: LocalizedStringResource {
        switch self {
        case .microphone: "Nutqingizni yoziş uçun. Ovoz faqat şu kompyuterda qayta işlanadi."
        case .accessibility: "Tanilgan matnni faol oynaga teriş va tezkor tugmani eşitiş uçun."
        case .inputMonitoring: "Tezkor tugmani boşqa ilovalar oçiq turganda ham eşitiş uçun."
        }
    }

    var symbol: String {
        switch self {
        case .microphone: "mic.fill"
        case .accessibility: "accessibility"
        case .inputMonitoring: "keyboard"
        }
    }

    /// The pane of System Settings > Privacy & Security for this permission.
    var settingsURL: URL? {
        let anchor = switch self {
        case .microphone: "Privacy_Microphone"
        case .accessibility: "Privacy_Accessibility"
        case .inputMonitoring: "Privacy_ListenEvent"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")
    }
}

enum PermissionStatus: Equatable, Sendable {
    case granted
    case denied
    /// Never asked (or macOS does not tell asked-and-refused apart from never asked).
    case notDetermined
}

/// Live status of the permissions Gapir needs, and the way to ask for each.
///
/// Nothing here requires a restart: the status is polled while something is missing, and
/// `onChange` lets the rest of the app (the hotkey tap, the audio engine) pick a new grant up
/// the moment it appears.
@MainActor
@Observable
final class PermissionsManager {
    private(set) var microphone: PermissionStatus = .notDetermined
    private(set) var accessibility: PermissionStatus = .notDetermined
    private(set) var inputMonitoring: PermissionStatus = .notDetermined

    /// Called on the main actor whenever any status changes.
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var watchers = 0
    @ObservationIgnored private var promptedAccessibility = false
    @ObservationIgnored private var promptedInputMonitoring = false

    init() {
        refresh()
    }

    /// Microphone and Accessibility are always needed. Input Monitoring only matters when the
    /// hotkey tap cannot be created without it, which `HotkeyMonitor` reports separately.
    var requiredGranted: Bool {
        microphone == .granted && accessibility == .granted
    }

    func status(of kind: PermissionKind) -> PermissionStatus {
        switch kind {
        case .microphone: microphone
        case .accessibility: accessibility
        case .inputMonitoring: inputMonitoring
        }
    }

    /// Re-reads every status. Cheap; called before each dictation and by the poll timer.
    func refresh() {
        let newMicrophone: PermissionStatus = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .notDetermined
        case .denied, .restricted: .denied
        @unknown default: .denied
        }
        let newAccessibility: PermissionStatus = AXIsProcessTrusted() ? .granted : .notDetermined
        let newInputMonitoring: PermissionStatus = CGPreflightListenEventAccess() ? .granted : .notDetermined

        let changed = newMicrophone != microphone
            || newAccessibility != accessibility
            || newInputMonitoring != inputMonitoring
        // Assign only on change so observers are not invalidated every second.
        if newMicrophone != microphone { microphone = newMicrophone }
        if newAccessibility != accessibility { accessibility = newAccessibility }
        if newInputMonitoring != inputMonitoring { inputMonitoring = newInputMonitoring }
        if changed {
            Log.app.info("permissions: mic \(String(describing: newMicrophone), privacy: .public), accessibility \(String(describing: newAccessibility), privacy: .public), input monitoring \(String(describing: newInputMonitoring), privacy: .public)")
            onChange?()
        }
        updatePolling()
    }

    /// A permissions UI is on screen: keep the status live while it is.
    func beginWatching() {
        watchers += 1
        refresh()
    }

    func endWatching() {
        watchers = max(0, watchers - 1)
        updatePolling()
    }

    /// Polls once a second while a grant is missing or a permissions UI is visible, and not
    /// at all otherwise, so an idle, fully set up app does no work.
    private func updatePolling() {
        let needed = watchers > 0 || !requiredGranted
        if needed, timer == nil {
            let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            timer.tolerance = 0.3
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !needed, let timer {
            timer.invalidate()
            self.timer = nil
        }
    }

    /// Asks for a permission the way macOS allows: a system prompt the first time, the right
    /// pane of System Settings after that (macOS shows each prompt only once).
    func request(_ kind: PermissionKind) {
        switch kind {
        case .microphone:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                Task { @MainActor [weak self] in
                    _ = await AVCaptureDevice.requestAccess(for: .audio)
                    self?.refresh()
                }
            } else {
                openSystemSettings(for: .microphone)
            }
        case .accessibility:
            if promptedAccessibility {
                openSystemSettings(for: .accessibility)
            } else {
                promptedAccessibility = true
                // The key's value, spelled out: the `kAXTrustedCheckOptionPrompt` global is a
                // mutable C variable, which strict concurrency does not let us read.
                let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(options)
            }
        case .inputMonitoring:
            if promptedInputMonitoring {
                openSystemSettings(for: .inputMonitoring)
            } else {
                promptedInputMonitoring = true
                if !CGRequestListenEventAccess() {
                    // Already asked in an earlier launch: no prompt appears, so open the pane.
                    openSystemSettings(for: .inputMonitoring)
                }
            }
        }
        refresh()
    }

    func openSystemSettings(for kind: PermissionKind) {
        guard let url = kind.settingsURL else { return }
        NSWorkspace.shared.open(url)
    }
}
