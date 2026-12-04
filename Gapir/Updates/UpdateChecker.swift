// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Observation

/// Asks GitHub, at most once a day, whether a newer release of Gapir exists, and remembers
/// the answer. It only tells the user: downloading and installing stay in their hands.
///
/// The request carries nothing about the user or the Mac beyond what any web request does
/// (the address it comes from), and it can be turned off in Settings.
@MainActor
@Observable
final class UpdateChecker {
    enum Status: Equatable {
        /// Not checked since launch.
        case unknown
        case checking
        case upToDate
        case available(ReleaseVersion)
        case failed
    }

    private(set) var status: Status = .unknown

    var availableVersion: ReleaseVersion? {
        if case .available(let version) = status { version } else { nil }
    }

    /// "owner/name" on GitHub. Set in project.yml (`GapirRepository`), so a fork checks its
    /// own releases by changing one line.
    static let repository = Bundle.main.object(forInfoDictionaryKey: "GapirRepository") as? String

    static var currentVersion: ReleaseVersion? {
        #if DEBUG
        if let pretended = DebugOptions.pretendedVersion { return ReleaseVersion(pretended) }
        #endif
        return (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            .flatMap(ReleaseVersion.init)
    }

    /// Where a new version is downloaded. Built here, never taken from the network.
    static var releasesPage: URL? {
        repository.flatMap { URL(string: "https://github.com/\($0)/releases/latest") }
    }

    private static let interval: TimeInterval = 24 * 60 * 60

    private enum Key {
        static let lastCheck = "lastUpdateCheck"
        static let knownVersion = "knownUpdateVersion"
    }

    private let settings: AppSettings
    private let defaults: UserDefaults
    private var schedule: Task<Void, Never>?

    init(settings: AppSettings, defaults: UserDefaults = .standard) {
        self.settings = settings
        self.defaults = defaults
        // An update found earlier is still there after a relaunch, without asking again.
        if let known = defaults.string(forKey: Key.knownVersion).flatMap(ReleaseVersion.init),
           let current = Self.currentVersion, known > current {
            status = .available(known)
        }
    }

    /// Starts the daily check, and follows the setting from then on.
    func start() {
        reschedule()
        watchSetting()
    }

    /// Checks right now, whatever the setting says.
    func checkNow() async {
        guard status != .checking, let repository = Self.repository, let current = Self.currentVersion else { return }
        let before = status
        status = .checking
        defaults.set(Date(), forKey: Key.lastCheck)
        do {
            if let version = try await Self.latestVersion(of: repository, current: current) {
                defaults.set(version.description, forKey: Key.knownVersion)
                status = .available(version)
            } else {
                defaults.removeObject(forKey: Key.knownVersion)
                status = .upToDate
            }
        } catch {
            // What was known stays known: a failed check does not hide an update.
            if case .available = before { status = before } else { status = .failed }
        }
    }

    func openReleasesPage() {
        guard let page = Self.releasesPage else { return }
        NSWorkspace.shared.open(page)
    }

    // MARK: Schedule

    private func reschedule() {
        schedule?.cancel()
        schedule = nil
        guard settings.checksForUpdates, Self.repository != nil else { return }
        schedule = Task { [weak self] in
            // Not in the first seconds: the model is loading then.
            try? await Task.sleep(for: .seconds(15))
            while !Task.isCancelled {
                guard let self else { return }
                let last = self.defaults.object(forKey: Key.lastCheck) as? Date ?? .distantPast
                let due = last.addingTimeInterval(Self.interval).timeIntervalSinceNow
                if due <= 0 {
                    await self.checkNow()
                    try? await Task.sleep(for: .seconds(Self.interval))
                } else {
                    try? await Task.sleep(for: .seconds(due))
                }
            }
        }
    }

    private func watchSetting() {
        withObservationTracking {
            _ = settings.checksForUpdates
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.reschedule()
                self?.watchSetting()
            }
        }
    }

    // MARK: Network

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    /// The newer version, or nil when the running one is the latest (or nothing was released yet).
    private nonisolated static func latestVersion(
        of repository: String, current: ReleaseVersion
    ) async throws -> ReleaseVersion? {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Gapir/\(current)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return try LatestRelease.decode(data).update(over: current)
        case 404: return nil  // no release published yet
        default: throw URLError(.badServerResponse)
        }
    }
}
