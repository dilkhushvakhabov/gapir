// SPDX-License-Identifier: GPL-3.0-or-later

import ServiceManagement
import SwiftUI

struct SettingsView: View {
    enum Tab: Int {
        case general, model, text, permissions
    }

    @State private var tab: Tab = SettingsView.initialTab

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettingsTab()
                .tabItem { Label("Umumiy", systemImage: "gearshape") }
                .tag(Tab.general)
            ModelSettingsTab()
                .tabItem { Label("Model", systemImage: "cpu") }
                .tag(Tab.model)
            TextSettingsTab()
                .tabItem { Label("Matn", systemImage: "textformat") }
                .tag(Tab.text)
            PermissionsSettingsTab()
                .tabItem { Label("Ruxsatlar", systemImage: "lock.shield") }
                .tag(Tab.permissions)
        }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private extension SettingsView {
    static var initialTab: Tab {
        #if DEBUG
        if let raw = DebugOptions.settingsTab, let tab = Tab(rawValue: raw) { return tab }
        #endif
        return .general
    }
}

// MARK: - General

private struct GeneralSettingsTab: View {
    @Environment(AppSettings.self) private var settings
    @Environment(UpdateChecker.self) private var updates
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchError: String?
    @State private var languageAtLaunch: InterfaceLanguage?

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Picker("Tezkor tugma", selection: $settings.hotkey) {
                    ForEach(HotkeyChoice.allCases) { choice in
                        Label { Text(choice.title) } icon: { Image(systemName: choice.symbol) }
                            .tag(choice)
                    }
                }
                if settings.hotkey == .fn {
                    Text("Fn tugmasi boşqa narsani oçmasligi uçun System Settings › Keyboard › “Press 🌐 key to” ni “Do Nothing” qilib qöying.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text("Tugmani bosib turing, gapiring va qöyib yuboring. Esc yozuvni bekor qiladi.")
            }

            Section {
                Picker("Matn kiritiş usuli", selection: $settings.typingMethod) {
                    ForEach(TypingMethod.allCases) { method in
                        Text(method.title).tag(method)
                    }
                }
                Toggle("Matndan keyin böş joy qöşiş", isOn: $settings.addTrailingSpace)
            } footer: {
                Text("300 belgidan uzun matn doim buferdan qöyiladi; buferdagi avvalgi narsa şu zahoti qaytariladi.")
            }

            Section {
                Picker("Kapsula joyi", selection: $settings.capsulePosition) {
                    ForEach(CapsulePosition.allCases) { position in
                        Text(position.title).tag(position)
                    }
                }
                Picker("Interfeys tili", selection: $settings.interfaceLanguage) {
                    ForEach(InterfaceLanguage.allCases) { language in
                        Text(language.title).tag(language)
                    }
                }
                if let languageAtLaunch, languageAtLaunch != settings.interfaceLanguage {
                    HStack {
                        Text("Til Gapir qayta işga tuşganda özgaradi.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Qayta işga tuşiriş", action: relaunch)
                    }
                }
            }

            Section {
                Toggle("Tizimga kirganda işga tuşiriş", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        setLaunchAtLogin(enabled)
                    }
                if let launchError {
                    Text(launchError)
                        .font(.callout)
                        .foregroundStyle(.red)
                }
            }

            Section {
                Toggle("Yangilanişlarni avtomatik tekşiriş", isOn: $settings.checksForUpdates)
                LabeledContent {
                    switch updates.installer.phase {
                    case .ready, .installing:
                        Button("Örnatiş…") { AppEnvironment.shared.windows.showUpdate(byUser: true) }
                    case .preparing:
                        ProgressView().controlSize(.small)
                    case .idle, .failed, .unsupported:
                        if updates.availableVersion != nil {
                            Button("Yuklab oliş") { updates.openReleasesPage() }
                        } else {
                            Button("Hozir tekşiriş") { Task { await updates.checkNow() } }
                                .disabled(updates.status == .checking)
                        }
                    }
                } label: {
                    updateStatus
                }
            } footer: {
                Text("Kuniga bir marta GitHub’dan yangi versiya bor-yöqligi söraladi; boşqa heç narsa yuborilmaydi. Yangi versiya özi yuklab olinadi, lekin örnatişdan oldin sizdan söraladi.")
            }
        }
        .formStyle(.grouped)
        .onAppear {
            if languageAtLaunch == nil { languageAtLaunch = settings.interfaceLanguage }
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    @ViewBuilder
    private var updateStatus: some View {
        switch updates.installer.phase {
        case .preparing:
            Text("Yangilaniş yuklab olinmoqda…").foregroundStyle(.secondary)
        case .ready(let version), .installing(let version):
            Label("Yangi versiya tayyor: \(version.description)", systemImage: "arrow.down.circle.fill")
                .foregroundStyle(.tint)
        case .idle, .failed, .unsupported:
            checkStatus
        }
    }

    @ViewBuilder
    private var checkStatus: some View {
        switch updates.status {
        case .unknown:
            Text("Versiya \(UpdateChecker.currentVersion?.description ?? "?")")
        case .checking:
            Text("Tekşirilmoqda…").foregroundStyle(.secondary)
        case .upToDate:
            Label("Sizda eng yangi versiya", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .available(let version):
            Label("Yangi versiya bor: \(version.description)", systemImage: "arrow.down.circle.fill")
                .foregroundStyle(.tint)
        case .failed:
            Label("Tekşirib bölmadi", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        guard enabled != (service.status == .enabled) else { return }
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
            launchError = nil
        } catch {
            launchError = error.localizedDescription
            launchAtLogin = service.status == .enabled
        }
    }

    private func relaunch() {
        AppRelaunch.relaunch()
    }
}

// MARK: - Model

private struct ModelSettingsTab: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ModelManager.self) private var models

    private var selection: Binding<String> {
        Binding {
            settings.selectedModelID
        } set: { id in
            if let model = ModelCatalog.model(id: id) { models.select(model) }
        }
    }

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                LabeledContent("Joriy model") {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(models.selectedModelName)
                        ModelStatusLabel(status: models.status)
                    }
                }

                Picker("Model", selection: selection) {
                    ForEach(ModelCatalog.models) { model in
                        Text(ModelCatalog.displayName(for: model)).tag(model.id)
                    }
                    if models.usesCustomModel {
                        Divider()
                        Text("Mahalliy fayl").tag(AppSettings.customModelID)
                    }
                }

                modelActions
            } footer: {
                Text("Modellar tinyasr loyihasidan olinadi va şu kompyuterda saqlanadi. Internet faqat yuklab oliş paytida kerak.")
            }

            Section {
                ForEach(models.availableLanguages, id: \.self) { code in
                    Toggle(ModelCatalog.languageName(for: code), isOn: languageBinding(code))
                }
            } header: {
                Text("Til")
            } footer: {
                Text("Bitta til eng tez işlaydi. Bir neçtasi tanlansa, har bir yozuv hammasida tekşiriladi va eng işonçlisi olinadi: tanlangan tillar soniga köra sekinroq.")
            }

            Section {
                Toggle("Beam search", isOn: $settings.beamSearch)
            } footer: {
                Text("Yakuniy matn uçun bir neçta variant soliştiriladi: aniqroq, lekin biroz sekinroq. Öçirilsa eng tez (greedy) usul işlatiladi.")
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var modelActions: some View {
        switch models.status {
        case .downloading(let fraction):
            HStack {
                ProgressView(value: fraction)
                Text(verbatim: "\(Int(fraction * 100))%")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Button("Bekor qiliş") { models.cancelDownload() }
            }
        case .unpacking, .loading:
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, alignment: .trailing)
        case .missing, .ready, .failed:
            HStack {
                if let model = models.selectedDescriptor, !models.isDownloaded(model) {
                    Button {
                        models.download(model)
                    } label: {
                        Label("Yuklab oliş (\(Self.megabytes(model.downloadSize)))", systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(.borderedProminent)
                } else if case .failed = models.status, let model = models.selectedDescriptor {
                    Button("Qayta yuklab oliş") { models.download(model) }
                }
                Spacer()
                Button("Fayl tanlaş…") { models.chooseLocalFile() }
                Button("Finder’da körsatiş") { models.revealInFinder() }
            }
        }
    }

    private func languageBinding(_ code: String) -> Binding<Bool> {
        Binding {
            models.activeLanguages.contains(code)
        } set: { enabled in
            models.setLanguage(code, enabled: enabled)
        }
    }

    static func megabytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

private struct ModelStatusLabel: View {
    let status: ModelManager.Status

    var body: some View {
        Group {
            switch status {
            case .ready:
                Label("Işga tayyor", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case .missing:
                Label("Yuklab olinmagan", systemImage: "arrow.down.circle")
                    .foregroundStyle(.orange)
            case .downloading:
                Label("Yuklab olinmoqda…", systemImage: "arrow.down.circle")
                    .foregroundStyle(.secondary)
            case .unpacking:
                Label("Oçilmoqda…", systemImage: "shippingbox")
                    .foregroundStyle(.secondary)
            case .loading:
                Label("Yuklanmoqda…", systemImage: "hourglass")
                    .foregroundStyle(.secondary)
            case .failed(let reason):
                Label(reason, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .lineLimit(3)
                    .multilineTextAlignment(.trailing)
            }
        }
        .font(.callout)
        .labelStyle(.titleAndIcon)
    }
}

// MARK: - Text

private struct TextSettingsTab: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Picker("Apostrof (tutuq belgisi)", selection: $settings.apostropheStyle) {
                    ForEach(ApostropheStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .pickerStyle(.radioGroup)
            } footer: {
                Text("Faqat özbekça matnga taʼsir qiladi: “maʼno”, “sanʼat” kabi sözlardagi belgi. Model ö, ğ, ş, ç harflari bilan yozadi va ular özgarişsiz qoladi.")
            }

            Section {
                Toggle("Tugallanmagan gap oxiridagi “...” ni olib taşlaş", isOn: $settings.stripTrailingEllipsis)
            } footer: {
                Text("Gap örtasida tugmani qöyib yuborsangiz, model oxiriga “...” qöyadi. Matnni bölib-bölib aytganda bu xalaqit beradi.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Permissions

private struct PermissionsSettingsTab: View {
    @Environment(PermissionsManager.self) private var permissions
    @Environment(DictationController.self) private var dictation

    var body: some View {
        Form {
            Section {
                PermissionRow(kind: .microphone, status: permissions.microphone, isRequired: true)
                PermissionRow(kind: .accessibility, status: permissions.accessibility, isRequired: true)
                PermissionRow(
                    kind: .inputMonitoring,
                    status: dictation.isHotkeyActive ? .granted : permissions.inputMonitoring,
                    isRequired: !dictation.isHotkeyActive && permissions.accessibility == .granted
                )
            } footer: {
                Text("Ruxsat berilişi bilan Gapir uni darhol payqaydi, qayta işga tuşiriş şart emas. Input Monitoring odatda kerak bölmaydi: Accessibility yetarli.")
            }

            Section {
                LabeledContent("Tezkor tugma") {
                    if dictation.isHotkeyActive {
                        Label("Işlayapti", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Label("Ruxsat kutilmoqda", systemImage: "clock")
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { permissions.beginWatching() }
        .onDisappear { permissions.endWatching() }
    }
}

/// One permission: what it is for, whether it is granted, and a button to grant it.
struct PermissionRow: View {
    let kind: PermissionKind
    let status: PermissionStatus
    var isRequired = true

    @Environment(PermissionsManager.self) private var permissions

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: kind.symbol)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title)
                    .fontWeight(.medium)
                Text(kind.explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if status == .granted {
                Label("Berilgan", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .labelStyle(.titleAndIcon)
                    .transition(.scale.combined(with: .opacity))
            } else if isRequired {
                Button("Ruxsat beriş") { permissions.request(kind) }
                    .transition(.opacity)
            } else {
                Text("Şart emas")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: status)
    }
}
