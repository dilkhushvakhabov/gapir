// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Security

/// Asks the system who signed an app.
///
/// This is what makes installing a downloaded update safe. A new version is accepted only if
/// Apple's signature chain says it is this app, built with a Developer ID by the same team as
/// the copy that is running, and that nothing in it was changed afterwards. Where the file
/// came from does not matter then.
enum CodeSignature {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    /// What every app signed with a Developer ID satisfies, whoever the developer is.
    static let developerID = "anchor apple generic"
        + " and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
        + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"

    /// The requirement "the app `identifier`, signed with a Developer ID by `team`".
    ///
    /// Nil when either value could not be a real one, so that nothing unexpected ever becomes
    /// part of the requirement's text.
    static func requirement(team: String, identifier: String) -> String? {
        let teamLooksRight = team.count == 10
            && team.allSatisfy { $0.isASCII && ($0.isNumber || $0.isUppercase) }
        let identifierLooksRight = !identifier.isEmpty
            && identifier.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }
        guard teamLooksRight, identifierLooksRight else { return nil }
        return "identifier \"\(identifier)\" and \(developerID) and certificate leaf[subject.OU] = \"\(team)\""
    }

    /// The team that signed the running app, if it is running with a valid signature.
    ///
    /// With `requiringDeveloperID` (the default) the answer is nil for anything but a release
    /// build: a copy built from source must not try to replace itself with the official one.
    static func teamOfRunningApp(requiringDeveloperID: Bool = true) -> String? {
        var running: SecCode?
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running else { return nil }

        var requirement: SecRequirement?
        if requiringDeveloperID {
            guard SecRequirementCreateWithString(developerID as CFString, [], &requirement) == errSecSuccess,
                  requirement != nil else { return nil }
        }
        guard SecCodeCheckValidity(running, [], requirement) == errSecSuccess else { return nil }

        var onDisk: SecStaticCode?
        guard SecCodeCopyStaticCode(running, [], &onDisk) == errSecSuccess, let onDisk else { return nil }
        var information: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(onDisk, flags, &information) == errSecSuccess,
              let values = information as? [String: Any] else { return nil }
        return values[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// Throws unless the app at `url` is intact, every part of it, and satisfies `requirement`.
    static func check(_ url: URL, satisfies requirement: String) throws {
        var code: SecStaticCode?
        var status = SecStaticCodeCreateWithPath(url as CFURL, [], &code)
        guard status == errSecSuccess, let code else { throw failure("not readable as code", status) }

        var parsed: SecRequirement?
        status = SecRequirementCreateWithString(requirement as CFString, [], &parsed)
        guard status == errSecSuccess, let parsed else { throw failure("the requirement does not parse", status) }

        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        var error: Unmanaged<CFError>?
        status = SecStaticCodeCheckValidityWithErrors(code, flags, parsed, &error)
        let reason = error?.takeRetainedValue()
        guard status == errSecSuccess else {
            let detail = reason.map { CFErrorCopyDescription($0) as String } ?? "the signature is not acceptable"
            throw failure(detail, status)
        }
    }

    private static func failure(_ what: String, _ status: OSStatus) -> Failure {
        let message = SecCopyErrorMessageString(status, nil) as String?
        return Failure(description: "\(what) (\(status)\(message.map { ": \($0)" } ?? ""))")
    }
}
