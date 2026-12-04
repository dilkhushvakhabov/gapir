// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Observation

/// The menu bar item: a microphone that animates while Gapir listens, and the app's menu.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private enum Icon: Equatable {
        case ready
        case notReady
        case listening
        case processing

        var symbol: String {
            switch self {
            case .ready: "mic"
            case .notReady: "mic.slash"
            case .listening: "mic.fill"
            case .processing: "waveform"
            }
        }
    }

    private let environment: AppEnvironment
    private let statusItem: NSStatusItem
    /// A separate image view inside the status button: `NSImageView` can run symbol effects,
    /// the button's own image cannot.
    private let imageView = NSImageView()
    private var icon: Icon?
    private var copiedFeedback: Task<Void, Never>?

    init(environment: AppEnvironment) {
        self.environment = environment
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        if let button = statusItem.button {
            imageView.translatesAutoresizingMaskIntoConstraints = false
            imageView.imageScaling = .scaleProportionallyDown
            imageView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
            button.addSubview(imageView)
            NSLayoutConstraint.activate([
                imageView.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                imageView.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            ])
            button.setAccessibilityLabel("Gapir")
        }

        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu

        refreshIcon()
        observe()
    }

    // MARK: Icon

    /// Re-reads the state the icon depends on whenever any of it changes.
    private func observe() {
        withObservationTracking {
            _ = environment.state.phase
            _ = environment.models.status
            _ = environment.permissions.microphone
            _ = environment.permissions.accessibility
            _ = environment.dictation.isHotkeyActive
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.refreshIcon()
                self?.observe()
            }
        }
    }

    private func refreshIcon() {
        let next: Icon = switch environment.state.phase {
        case .listening: .listening
        case .processing: .processing
        case .idle, .arming, .done, .noSpeech, .cancelled, .error:
            environment.isFullySetUp ? .ready : .notReady
        }
        guard next != icon else { return }
        icon = next

        guard let image = NSImage(systemSymbolName: next.symbol, accessibilityDescription: "Gapir") else { return }
        image.isTemplate = true
        imageView.removeAllSymbolEffects(animated: false)
        if imageView.image == nil {
            imageView.image = image
        } else {
            imageView.setSymbolImage(image, contentTransition: .replace.downUp)
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard !reduceMotion else { return }
        switch next {
        case .listening:
            if #available(macOS 15.0, *) {
                imageView.addSymbolEffect(.breathe, options: .repeating)
            } else {
                imageView.addSymbolEffect(.pulse, options: .repeating)
            }
        case .processing:
            imageView.addSymbolEffect(.variableColor.iterative.dimInactiveLayers, options: .repeating)
        case .ready, .notReady:
            break
        }
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        environment.permissions.refresh()
        menu.removeAllItems()

        let status = NSMenuItem(title: statusText, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)

        if !environment.isFullySetUp {
            menu.addItem(item(String(localized: "Sozlaşni yakunlaş…"), #selector(openOnboarding)))
        }
        switch environment.updates.installer.phase {
        case .ready(let version), .installing(let version):
            let install = item(String(localized: "\(version.description) versiyasini örnatiş…"), #selector(openUpdateWindow))
            install.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)
            menu.addItem(install)
        case .preparing:
            let preparing = NSMenuItem(title: String(localized: "Yangilaniş yuklab olinmoqda…"), action: nil, keyEquivalent: "")
            preparing.isEnabled = false
            menu.addItem(preparing)
        case .idle, .failed, .unsupported:
            // This copy does not install updates itself: the page is where to get one.
            if let version = environment.updates.availableVersion {
                let update = item(String(localized: "Yangi versiya bor: \(version.description)"), #selector(openUpdate))
                update.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: nil)
                menu.addItem(update)
            }
        }

        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: String(localized: "Oxirgi matn")))
        if let transcript = environment.state.lastTranscript {
            let entry = item(Self.shortened(transcript), #selector(copyLastTranscript))
            entry.toolTip = String(localized: "Nusxa oliş uçun bosing")
            entry.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
            menu.addItem(entry)
        } else {
            let empty = NSMenuItem(title: String(localized: "Hali heç narsa aytilmagan"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }

        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Sozlamalar…"), #selector(openSettings), key: ","))
        menu.addItem(item(String(localized: "Gapir haqida"), #selector(openAbout)))
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Çiqiş"), #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    /// One line that says what Gapir is doing, or what it still needs.
    private var statusText: String {
        switch environment.state.phase {
        case .listening: return String(localized: "Tinglanmoqda…")
        case .processing: return String(localized: "Qayta işlanmoqda…")
        case .idle, .arming, .done, .noSpeech, .cancelled, .error: break
        }
        switch environment.models.status {
        case .ready: break
        case .missing: return String(localized: "Model yuklanmagan")
        case .downloading(let fraction):
            return String(localized: "Model yuklab olinmoqda… \(Int(fraction * 100))%")
        case .unpacking, .loading: return String(localized: "Model yuklanmoqda…")
        case .failed: return String(localized: "Modelni yuklab bölmadi")
        }
        if environment.permissions.microphone != .granted {
            return String(localized: "Mikrofonga ruxsat kerak")
        }
        if environment.permissions.accessibility != .granted {
            return String(localized: "Accessibility ruxsati kerak")
        }
        if !environment.dictation.isHotkeyActive {
            return String(localized: "Tezkor tugma işlamayapti: Input Monitoring ruxsati kerak")
        }
        let key = String(localized: environment.settings.hotkey.shortTitle)
        return String(localized: "Tayyor: \(key) tugmasini bosib turib gapiring")
    }

    private static func shortened(_ text: String, limit: Int = 60) -> String {
        let singleLine = text.replacingOccurrences(of: "\n", with: " ")
        guard singleLine.count > limit else { return singleLine }
        return String(singleLine.prefix(limit)).trimmingCharacters(in: .whitespaces) + "…"
    }

    // MARK: Actions

    @objc private func copyLastTranscript() {
        guard let transcript = environment.state.lastTranscript else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(transcript, forType: .string)

        // A quick confirmation in the menu bar itself: the menu has just closed.
        guard let check = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil) else { return }
        check.isTemplate = true
        imageView.setSymbolImage(check, contentTransition: .replace.downUp)
        icon = nil
        copiedFeedback?.cancel()
        copiedFeedback = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            self?.refreshIcon()
        }
    }

    @objc private func openSettings() {
        environment.windows.showSettings()
    }

    @objc private func openOnboarding() {
        environment.windows.showOnboarding()
    }

    @objc private func openAbout() {
        environment.windows.showAbout()
    }

    @objc private func openUpdate() {
        environment.updates.openReleasesPage()
    }

    @objc private func openUpdateWindow() {
        environment.windows.showUpdate(byUser: true)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
