// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// The file work of an update: fetch the release's disk image, take the app out of it, check
/// it, and put it in place of the installed copy. Nothing here touches the interface.
enum UpdatePackage {
    struct Request: Sendable {
        let version: ReleaseVersion
        /// The release's disk image.
        let source: URL
        /// The code requirement the app in it must satisfy (see `CodeSignature`).
        let requirement: String
        /// Where the download and the checked app are kept.
        let directory: URL
    }

    enum Failure: Error, CustomStringConvertible {
        case download(Int)
        case unexpectedSize(Int)
        case tool(String, Int32)
        case noAppInDiskImage
        case wrongVersion(found: String?, expected: String)

        var description: String {
            switch self {
            case .download(let status): "the download answered \(status)"
            case .unexpectedSize(let bytes): "the download is \(bytes) bytes"
            case .tool(let tool, let status): "\(tool) exited with \(status)"
            case .noAppInDiskImage: "there is no app in the disk image"
            case .wrongVersion(let found, let expected): "the app is version \(found ?? "?"), not \(expected)"
            }
        }
    }

    /// Nothing Gapir ships comes near this; a larger download is not one of its releases.
    private static let largestDownload = 500 * 1024 * 1024

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 15 * 60
        return URLSession(configuration: configuration)
    }()

    // MARK: Preparing

    /// Downloads the release, takes the app out of the disk image and checks it.
    /// Returns where the checked app is; a copy checked earlier is used again.
    static func prepare(_ request: Request) async throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: request.directory, withIntermediateDirectories: true)
        let ready = request.directory.appendingPathComponent(request.version.description, isDirectory: true)

        if let app = app(in: ready), (try? verify(app, version: request.version, requirement: request.requirement)) != nil {
            await removeLeftovers(in: request.directory, keeping: request.version)
            return app
        }
        await removeLeftovers(in: request.directory, keeping: nil)

        let diskImage = request.directory.appendingPathComponent("\(request.version).dmg")
        try await download(request.source, to: diskImage)
        defer { try? files.removeItem(at: diskImage) }

        let mount = request.directory.appendingPathComponent("mount-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: mount, withIntermediateDirectories: true)
        do {
            try await run("/usr/bin/hdiutil", ["attach", diskImage.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path])
        } catch {
            try? files.removeItem(at: mount)
            throw error
        }

        let partial = request.directory.appendingPathComponent("\(request.version).partial", isDirectory: true)
        let copied: Result<URL, any Error>
        do {
            guard let original = app(in: mount) else { throw Failure.noAppInDiskImage }
            try files.createDirectory(at: partial, withIntermediateDirectories: true)
            let copy = partial.appendingPathComponent(original.lastPathComponent, isDirectory: true)
            try files.copyItem(at: original, to: copy)
            copied = .success(copy)
        } catch {
            copied = .failure(error)
        }
        try? await run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
        try? files.removeItem(at: mount)

        do {
            // The copy is what gets installed, so the copy is what gets checked.
            let copy = try copied.get()
            try verify(copy, version: request.version, requirement: request.requirement)
            try files.moveItem(at: partial, to: ready)
            return ready.appendingPathComponent(copy.lastPathComponent, isDirectory: true)
        } catch {
            try? files.removeItem(at: partial)
            throw error
        }
    }

    /// Throws unless `app` is intact, signed as `requirement` says, and is exactly `version`.
    static func verify(_ app: URL, version: ReleaseVersion, requirement: String) throws {
        try CodeSignature.check(app, satisfies: requirement)
        let information = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        let found = information?["CFBundleShortVersionString"] as? String
        guard let found, ReleaseVersion(found) == version else {
            throw Failure.wrongVersion(found: found, expected: version.description)
        }
    }

    /// Removes what earlier updates left behind: downloads, half-made copies, disk images that
    /// are still attached, and checked apps of any version but `version`.
    static func removeLeftovers(in directory: URL, keeping version: ReleaseVersion?) async {
        let files = FileManager.default
        let entries = (try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for entry in entries where entry.lastPathComponent != version?.description {
            if entry.lastPathComponent.hasPrefix("mount-") {
                try? await run("/usr/bin/hdiutil", ["detach", entry.path, "-force"])
            }
            try? files.removeItem(at: entry)
        }
    }

    // MARK: Installing

    /// Puts the checked app in place of the installed one.
    ///
    /// The installed copy is kept aside until the new one has been checked again where it now
    /// is, and is put back if anything fails: a failed update must leave a working app.
    static func install(_ staged: URL, over installed: URL, version: ReleaseVersion, requirement: String) throws {
        let files = FileManager.default
        try verify(staged, version: version, requirement: requirement)

        let name = installed.deletingPathExtension().lastPathComponent
        let aside = installed.deletingLastPathComponent()
            .appendingPathComponent(".\(name)-\(UUID().uuidString.prefix(8))-old", isDirectory: true)
        try files.moveItem(at: installed, to: aside)
        do {
            try files.moveItem(at: staged, to: installed)
            try verify(installed, version: version, requirement: requirement)
        } catch {
            try? files.removeItem(at: installed)
            try? files.moveItem(at: aside, to: installed)
            throw error
        }
        try? files.removeItem(at: aside)
    }

    // MARK: Pieces

    /// The app at the top of `directory`: a real folder, not a link to one.
    private static func app(in directory: URL) -> URL? {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        let entries = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        return entries
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .first { entry in
                guard entry.pathExtension == "app", let values = try? entry.resourceValues(forKeys: Set(keys)) else {
                    return false
                }
                return values.isDirectory == true && values.isSymbolicLink != true
            }
    }

    private static func download(_ source: URL, to destination: URL) async throws {
        let files = FileManager.default
        try? files.removeItem(at: destination)
        if source.isFileURL {
            try files.copyItem(at: source, to: destination)
        } else {
            let (temporary, response) = try await session.download(from: source)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                try? files.removeItem(at: temporary)
                throw Failure.download(status)
            }
            try files.moveItem(at: temporary, to: destination)
        }
        let size = (try? files.attributesOfItem(atPath: destination.path)[.size] as? Int) ?? 0
        guard size > 0, size <= largestDownload else {
            try? files.removeItem(at: destination)
            throw Failure.unexpectedSize(size)
        }
    }

    private static func run(_ tool: String, _ arguments: [String]) async throws {
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { finished in
                continuation.resume(returning: finished.terminationStatus)
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
        guard status == 0 else { throw Failure.tool(tool, status) }
    }
}
