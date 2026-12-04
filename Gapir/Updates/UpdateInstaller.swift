// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Observation

/// Gets a newer version ready in the background and, when the user says so, installs it and
/// starts it.
///
/// Only a release build that sits where it may replace itself does this. Any other copy (built
/// from source, run from the disk image, in a folder it cannot write to) stays with being told
/// about the new version and opening its page.
@MainActor
@Observable
final class UpdateInstaller {
    enum Phase: Equatable {
        case idle
        /// Downloading and checking.
        case preparing(ReleaseVersion)
        /// Downloaded, checked, waiting for the user.
        case ready(ReleaseVersion)
        case installing(ReleaseVersion)
        /// Could not be downloaded, checked or installed. The installed app is as it was.
        case failed(ReleaseVersion)
        /// This copy cannot replace itself.
        case unsupported
    }

    private(set) var phase: Phase = .idle

    /// The version that is downloaded and waiting, or being installed.
    var readyVersion: ReleaseVersion? {
        switch phase {
        case .ready(let version), .installing(let version): version
        case .idle, .preparing, .failed, .unsupported: nil
        }
    }

    /// Called when a version is ready and the user should be asked about it.
    @ObservationIgnored var onReady: (() -> Void)?

    /// What this copy needs in order to replace itself.
    private struct Target: Sendable {
        let bundle: URL
        let requirement: String
    }

    @ObservationIgnored private var target: Target?
    @ObservationIgnored private var targetResolved = false
    @ObservationIgnored private var staged: URL?
    @ObservationIgnored private var announces = false

    private static var directory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "uz.gapir.Gapir", isDirectory: true)
            .appendingPathComponent("Updates", isDirectory: true)
    }

    /// Downloads and checks `version` unless that is done already. With `announce`, `onReady`
    /// is called once it is ready, also when it already was.
    func prepare(_ version: ReleaseVersion, announce: Bool) {
        switch phase {
        case .ready(let ready) where ready == version:
            if announce { onReady?() }
            return
        case .preparing:
            announces = announces || announce
            return
        case .installing, .unsupported:
            return
        case .idle, .ready, .failed:
            break
        }
        phase = .preparing(version)
        announces = announce
        Task {
            guard let target = await resolvedTarget(), let source = Self.source(of: version) else {
                phase = .unsupported
                return
            }
            let request = UpdatePackage.Request(
                version: version, source: source, requirement: target.requirement, directory: Self.directory
            )
            do {
                staged = try await UpdatePackage.prepare(request)
                Self.note("version \(version) is ready to install")
                phase = .ready(version)
                if announces { onReady?() }
            } catch {
                Self.note("version \(version) was not prepared: \(error)", failure: true)
                phase = .failed(version)
            }
        }
    }

    /// Replaces the installed app with the version that is ready, then starts it and quits.
    func install() {
        guard case .ready(let version) = phase, let staged, let target else { return }
        phase = .installing(version)
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try UpdatePackage.install(staged, over: target.bundle, version: version, requirement: target.requirement)
                }.value
                Self.note("version \(version) installed; starting it")
                AppRelaunch.relaunch()
            } catch {
                Self.note("version \(version) was not installed: \(error)", failure: true)
                self.staged = nil
                phase = .failed(version)
            }
        }
    }

    /// Forgets downloads that are no longer needed (after an update, for instance).
    func removeLeftovers(keeping version: ReleaseVersion?) {
        let directory = Self.directory
        Task.detached(priority: .utility) {
            await UpdatePackage.removeLeftovers(in: directory, keeping: version)
        }
    }

    /// Says what happened in the log, and on the console while trying the updater out.
    private static func note(_ message: String, failure: Bool = false) {
        if failure {
            Log.updates.error("\(message, privacy: .public)")
        } else {
            Log.updates.info("\(message, privacy: .public)")
        }
        #if DEBUG
        if DebugOptions.selfUpdate {
            print("[Gapir update] \(message)")
            fflush(stdout)
        }
        #endif
    }

    // MARK: What can be updated, and from where

    private func resolvedTarget() async -> Target? {
        if !targetResolved {
            var acceptsDevelopmentBuilds = false
            #if DEBUG
            acceptsDevelopmentBuilds = DebugOptions.selfUpdate
            #endif
            let bundle = Bundle.main.bundleURL
            let identifier = Bundle.main.bundleIdentifier
            target = await Task.detached { [acceptsDevelopmentBuilds] in
                Self.target(bundle: bundle, identifier: identifier, acceptingDevelopmentBuilds: acceptsDevelopmentBuilds)
            }.value
            targetResolved = true
            if target == nil { Self.note("this copy does not update itself") }
        }
        return target
    }

    private nonisolated static func target(
        bundle: URL, identifier: String?, acceptingDevelopmentBuilds: Bool
    ) -> Target? {
        let files = FileManager.default
        guard let identifier, bundle.pathExtension == "app" else { return nil }
        // Started from a download or a disk image, macOS runs the app from a read-only copy
        // somewhere else: there is nothing to replace then.
        guard !bundle.path.contains("/AppTranslocation/") else { return nil }
        guard files.isWritableFile(atPath: bundle.deletingLastPathComponent().path),
              files.isDeletableFile(atPath: bundle.path) else { return nil }
        guard let team = CodeSignature.teamOfRunningApp(requiringDeveloperID: !acceptingDevelopmentBuilds),
              let requirement = CodeSignature.requirement(team: team, identifier: identifier) else { return nil }
        return Target(bundle: bundle, requirement: requirement)
    }

    private static func source(of version: ReleaseVersion) -> URL? {
        #if DEBUG
        if let path = DebugOptions.updateSource { return URL(fileURLWithPath: path) }
        #endif
        guard let repository = UpdateChecker.repository else { return nil }
        return ReleaseLocation(repository: repository, version: version)?.diskImage
    }
}

/// Starts a fresh copy of the app and quits this one.
enum AppRelaunch {
    @MainActor
    static func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }
}
