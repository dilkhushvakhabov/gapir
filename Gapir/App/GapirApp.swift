// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

@main
struct GapirApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        // Before anything is localized.
        InterfaceLanguageOverride.apply()
        // A menu bar app must start silently: without this, macOS reopens the Settings
        // window at launch if it was open when the app last quit.
        UserDefaults.standard.register(defaults: ["NSQuitAlwaysKeepsWindows": false])
    }

    var body: some Scene {
        // The only scene: Gapir lives in the menu bar and has no main window.
        Settings {
            SettingsView()
                .appEnvironment(.shared)
        }
    }
}

/// Everything the app is made of, created once and wired together here.
@MainActor
final class AppEnvironment {
    static let shared = AppEnvironment()

    let settings: AppSettings
    let state: AppState
    let permissions: PermissionsManager
    let service: TranscriptionService
    let models: ModelManager
    let meter: LevelMeter
    let recorder: AudioRecorder
    let capsule: CapsuleController
    let hotkey: HotkeyMonitor
    let dictation: DictationController
    let windows: WindowCoordinator
    let updates: UpdateChecker

    private init() {
        let settings = AppSettings()
        let state = AppState()
        let permissions = PermissionsManager()
        let service = TranscriptionService()
        let models = ModelManager(settings: settings, service: service)
        let meter = LevelMeter()
        let recorder = AudioRecorder(meter: meter) {
            // Audio thread: hop to the main actor.
            Task { @MainActor in AppEnvironment.shared.dictation.recordingLimitReached() }
        }
        let capsule = CapsuleController(meter: meter)
        let hotkey = HotkeyMonitor(hotkey: settings.hotkey)

        self.settings = settings
        self.state = state
        self.permissions = permissions
        self.service = service
        self.models = models
        self.meter = meter
        self.recorder = recorder
        self.capsule = capsule
        self.hotkey = hotkey
        self.dictation = DictationController(
            state: state, settings: settings, permissions: permissions, models: models,
            recorder: recorder, capsule: capsule, hotkey: hotkey
        )
        self.windows = WindowCoordinator()
        self.updates = UpdateChecker(settings: settings)
    }

    /// Whether dictation can work right now.
    var isFullySetUp: Bool {
        permissions.requiredGranted && models.isReady && dictation.isHotkeyActive
    }
}

extension View {
    /// Puts the app's observable objects into the SwiftUI environment.
    @MainActor
    func appEnvironment(_ environment: AppEnvironment) -> some View {
        self
            .environment(environment.settings)
            .environment(environment.state)
            .environment(environment.permissions)
            .environment(environment.models)
            .environment(environment.dictation)
            .environment(environment.updates)
    }
}
