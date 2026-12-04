// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Observation
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let environment = AppEnvironment.shared
        Log.app.info("launched; interface language \(Bundle.main.preferredLocalizations.first ?? "?", privacy: .public)")

        #if DEBUG
        if DebugOptions.demoCapsule {
            // Only the capsule: no hotkey, no model, no windows.
            CapsuleDemo.run(environment: environment)
            return
        }
        if let path = DebugOptions.verifyUpdate {
            // Would the app at this path be accepted as an update of this copy?
            let team = CodeSignature.teamOfRunningApp(requiringDeveloperID: false)
            let requirement = team.flatMap { CodeSignature.requirement(team: $0, identifier: Bundle.main.bundleIdentifier ?? "") }
            do {
                guard let requirement else { throw CodeSignature.Failure(description: "this copy has no team") }
                try CodeSignature.check(URL(fileURLWithPath: path), satisfies: requirement)
                print("[Gapir update] accepted: \(path)")
            } catch {
                print("[Gapir update] refused: \(path): \(error)")
            }
            exit(0)
        }
        if DebugOptions.checkUpdate {
            // Asks GitHub once and prints the answer: no hotkey, no model, no windows.
            Task { @MainActor in
                await environment.updates.checkNow()
                print("[Gapir update] running \(UpdateChecker.currentVersion?.description ?? "?"), "
                    + "repository \(UpdateChecker.repository ?? "none"): \(environment.updates.status)")
                exit(0)
            }
            return
        }
        if let audio = SelfTest.audioPath {
            // The real pipeline on an audio file: no hotkey, no microphone, nothing typed.
            SelfTest.run(environment: environment, audioPath: audio)
            return
        }
        #endif

        menuBar = MenuBarController(environment: environment)
        environment.windows.installSettingsBridge()

        var listensForHotkey = true
        #if DEBUG
        // A trial of the updater runs next to the copy in daily use: only one may dictate.
        if DebugOptions.selfUpdate { listensForHotkey = false }
        #endif
        if listensForHotkey {
            // A permission granted while the app runs takes effect at once.
            environment.permissions.onChange = { [weak environment] in
                environment?.dictation.ensureHotkey()
            }
            environment.dictation.ensureHotkey()
        }
        environment.models.loadSelectedModel()
        observeHotkeyChoice(environment)
        environment.updates.installer.onReady = { [weak environment] in
            #if DEBUG
            if DebugOptions.installUpdate {
                environment?.updates.installer.install()
                return
            }
            #endif
            environment?.windows.showUpdateWhenIdle()
        }
        environment.updates.start()
        #if DEBUG
        if DebugOptions.selfUpdate { Task { await environment.updates.checkNow() } }
        #endif

        var showsOnboarding = !environment.settings.onboardingCompleted
        #if DEBUG
        if DebugOptions.noOnboarding { showsOnboarding = false }
        #endif
        if showsOnboarding {
            environment.windows.showOnboarding()
        }
        #if DEBUG
        if DebugOptions.showSettings || DebugOptions.settingsTab != nil { environment.windows.showSettings() }
        if DebugOptions.showAbout { environment.windows.showAbout() }
        if DebugOptions.onboardingStep != nil { environment.windows.showOnboarding() }
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Opening the app again (Finder, Spotlight) is the way to reach it without the menu bar.
        if !flag { AppEnvironment.shared.windows.showSettings() }
        return true
    }

    /// Re-arms the hotkey monitor whenever the user picks another key in Settings.
    private func observeHotkeyChoice(_ environment: AppEnvironment) {
        withObservationTracking {
            _ = environment.settings.hotkey
        } onChange: { [weak self] in
            Task { @MainActor in
                environment.dictation.ensureHotkey()
                self?.observeHotkeyChoice(environment)
            }
        }
    }
}

/// Opens the app's windows. As a menu bar app Gapir is never active on its own, so each window
/// has to bring the app forward itself.
@MainActor
final class WindowCoordinator {
    private var onboardingWindow: NSWindow?
    private var aboutWindow: NSWindow?
    private var updateWindow: NSWindow?
    private var fallbackSettingsWindow: NSWindow?
    private var bridgeHost: NSView?
    /// SwiftUI's own action for opening the `Settings` scene, captured from a hosted view.
    fileprivate var openSettingsAction: (() -> Void)?

    // MARK: Settings

    /// SwiftUI only hands out its "open Settings" action through the environment of a view.
    /// A menu bar app has no window to take it from, so a hidden view is hosted just for that.
    func installSettingsBridge() {
        guard bridgeHost == nil else { return }
        let host = NSHostingView(rootView: SettingsBridge(coordinator: self))
        host.frame = NSRect(x: 0, y: 0, width: 1, height: 1)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        bridgeHost = host
        bridgeWindow = window
    }

    private var bridgeWindow: NSWindow?

    func showSettings() {
        activate()
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        openSettingsAction?()

        // Make sure it worked; if SwiftUI did not open its window, show our own.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            // Only windows that can take the keyboard: AppKit's own helper windows (status
            // bar, menus, glass effects) are in this list as well, and must never be picked.
            let candidates = NSApp.windows.filter { window in
                window.isVisible && window.canBecomeKey
                    && window !== self.onboardingWindow && window !== self.aboutWindow
                    && window !== self.updateWindow
                    && !(window is CapsulePanel) && window !== self.bridgeWindow
            }
            let settingsWindow = candidates.first { $0.identifier?.rawValue.contains("Settings") == true }
                ?? candidates.first { !before.contains(ObjectIdentifier($0)) }
            if let settingsWindow {
                self.bringForward(settingsWindow)
            } else {
                self.showFallbackSettings()
            }
        }
    }

    private func showFallbackSettings() {
        if fallbackSettingsWindow == nil {
            let controller = NSHostingController(rootView: SettingsView().appEnvironment(.shared))
            let window = NSWindow(contentViewController: controller)
            window.title = String(localized: "Sozlamalar")
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.center()
            fallbackSettingsWindow = window
        }
        if let fallbackSettingsWindow { bringForward(fallbackSettingsWindow) }
    }

    // MARK: Onboarding

    func showOnboarding() {
        if onboardingWindow == nil {
            let controller = NSHostingController(
                rootView: OnboardingView { [weak self] in self?.closeOnboarding() }
                    .appEnvironment(.shared)
            )
            let window = NSWindow(contentViewController: controller)
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.title = "Gapir"
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.setContentSize(NSSize(width: 560, height: 640))
            window.center()
            onboardingWindow = window
        }
        if let onboardingWindow { bringForward(onboardingWindow) }
    }

    private func closeOnboarding() {
        onboardingWindow?.close()
        onboardingWindow = nil
    }

    // MARK: About

    func showAbout() {
        if aboutWindow == nil {
            let controller = NSHostingController(rootView: AboutView())
            let window = NSWindow(contentViewController: controller)
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.title = String(localized: "Gapir haqida")
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.center()
            aboutWindow = window
        }
        if let aboutWindow { bringForward(aboutWindow) }
    }

    // MARK: Update

    /// The window that asks about a downloaded update.
    ///
    /// Opened by the user it comes forward like any window. When it comes up on its own it is
    /// only put in front: whatever the user is typing into keeps the keyboard.
    func showUpdate(byUser: Bool) {
        if updateWindow == nil {
            let controller = NSHostingController(
                rootView: UpdateView { [weak self] in self?.closeUpdate() }
                    .appEnvironment(.shared)
            )
            let window = NSWindow(contentViewController: controller)
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.title = String(localized: "Gapir yangilanişi")
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            // Stays visible until it is answered, like a dialog.
            window.level = .floating
            window.center()
            updateWindow = window
        }
        guard let updateWindow else { return }
        if byUser {
            bringForward(updateWindow)
        } else {
            updateWindow.orderFrontRegardless()
        }
    }

    /// Shows the update window as soon as no dictation is going on.
    func showUpdateWhenIdle() {
        let state = AppEnvironment.shared.state
        guard state.phase != .idle else {
            showUpdate(byUser: false)
            return
        }
        withObservationTracking {
            _ = state.phase
        } onChange: { [weak self] in
            Task { @MainActor in self?.showUpdateWhenIdle() }
        }
    }

    private func closeUpdate() {
        updateWindow?.close()
    }

    private func activate() {
        NSApp.activate()
    }

    /// Shows a window in front. Activation is cooperative since macOS 14 and the app in front
    /// may not yield, so the window is also ordered front on its own: it must never open
    /// behind what the user is looking at.
    private func bringForward(_ window: NSWindow) {
        activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}

/// An invisible view whose only job is to pick SwiftUI's settings action out of the environment.
private struct SettingsBridge: View {
    let coordinator: WindowCoordinator
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .onAppear { coordinator.openSettingsAction = { openSettings() } }
            .task { coordinator.openSettingsAction = { openSettings() } }
    }
}

#if DEBUG
/// Launch arguments for checking the app by hand.
enum DebugOptions {
    /// `--demo-capsule`: plays every capsule state with a synthetic voice, no permissions needed.
    static let demoCapsule = CommandLine.arguments.contains("--demo-capsule")
    /// `--no-onboarding`: do not open onboarding at launch even if it was never finished.
    static let noOnboarding = CommandLine.arguments.contains("--no-onboarding")
    /// `--show-settings`, `--show-about`: open that window at launch.
    static let showSettings = CommandLine.arguments.contains("--show-settings")
    static let showAbout = CommandLine.arguments.contains("--show-about")
    /// `--onboarding-step <0...5>`: open onboarding on that page.
    static let onboardingStep = integer(after: "--onboarding-step")
    /// `--settings-tab <0...3>`: with `--show-settings`, the tab to open.
    static let settingsTab = integer(after: "--settings-tab")
    /// `--check-update`: ask GitHub for the latest release once, print the result and quit.
    static let checkUpdate = CommandLine.arguments.contains("--check-update")
    /// `--pretend-version <x.y.z>`: the version the update check compares against.
    static let pretendedVersion = string(after: "--pretend-version")
    /// `--self-update`: let this development build replace itself, and check at launch.
    static let selfUpdate = CommandLine.arguments.contains("--self-update")
    /// `--install-update`: install a prepared update at once instead of asking.
    static let installUpdate = CommandLine.arguments.contains("--install-update")
    /// `--update-from <file.dmg>`: take the update from this disk image instead of GitHub.
    static let updateSource = string(after: "--update-from")
    /// `--verify-update <Some.app>`: say whether that app would be accepted as an update, and quit.
    static let verifyUpdate = string(after: "--verify-update")

    private static func string(after flag: String) -> String? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    private static func integer(after flag: String) -> Int? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return Int(arguments[index + 1])
    }
}
#endif
