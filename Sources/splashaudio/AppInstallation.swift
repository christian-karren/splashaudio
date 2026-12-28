import Foundation

struct AppInstallation {
    private static let bundleIdentifier = "com.christiankarren.splashaudio"

    let source: URL
    let applicationsDirectory: URL

    var destination: URL {
        applicationsDirectory.appendingPathComponent("Talkbot.app", isDirectory: true)
    }

    var canOfferInstall: Bool {
        source.pathExtension == "app"
            && source.deletingLastPathComponent().resolvingSymlinksInPath().path
                != applicationsDirectory.resolvingSymlinksInPath().path
    }

    var replacesExistingApp: Bool {
        existingApp != nil
    }

    private var existingApp: URL? {
        let legacy = applicationsDirectory.appendingPathComponent("splashaudio.app", isDirectory: true)
        return [destination, previousApp, legacy].first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private var previousApp: URL {
        applicationsDirectory.appendingPathComponent("Splash Audio.app", isDirectory: true)
    }

    private var ownsPreviousApp: Bool {
        guard let values = try? previousApp.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true, values.isSymbolicLink == false else { return false }
        return Bundle(url: previousApp)?.bundleIdentifier == Self.bundleIdentifier
    }

    @MainActor
    func trashPreviousAppOnLaunch(
        terminate: (URL, String) async -> Bool,
        trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) async throws {
        guard source.lastPathComponent == destination.lastPathComponent,
              source.deletingLastPathComponent().resolvingSymlinksInPath().path
                == applicationsDirectory.resolvingSymlinksInPath().path,
              ownsPreviousApp else { return }
        guard await terminate(previousApp, Self.bundleIdentifier) else { throw InstallError.previousAppStillRunning }
        guard ownsPreviousApp else { return }
        try trash(previousApp)
    }

    func install() throws {
        let fileManager = FileManager.default
        let existing = existingApp
        if let existing {
            guard let incoming = Bundle(url: source), let installed = Bundle(url: existing),
                  let identifier = incoming.bundleIdentifier, identifier == installed.bundleIdentifier else {
                throw InstallError.nameInUse
            }
            let incomingBuild = incoming.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
            let installedBuild = installed.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
            guard installedBuild.compare(incomingBuild, options: .numeric) == .orderedAscending else {
                throw InstallError.notAnUpgrade
            }
        }

        let staging = try fileManager.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: applicationsDirectory, create: true
        )
        var keepStaging = false
        defer { if !keepStaging { try? fileManager.removeItem(at: staging) } }
        let candidate = staging.appendingPathComponent(destination.lastPathComponent, isDirectory: true)
        try fileManager.copyItem(at: source, to: candidate)
        if let existing, existing == destination {
            _ = try fileManager.replaceItemAt(existing, withItemAt: candidate, options: .usingNewMetadataOnly)
        } else if let existing {
            let backup = staging.appendingPathComponent(existing.lastPathComponent)
            try fileManager.moveItem(at: existing, to: backup)
            do {
                try fileManager.moveItem(at: candidate, to: destination)
            } catch {
                do {
                    try fileManager.moveItem(at: backup, to: existing)
                } catch {
                    keepStaging = true
                    throw InstallError.backupRetained(backup)
                }
                throw error
            }
        } else {
            try fileManager.moveItem(at: candidate, to: destination)
        }
    }

    func reopenWhenCurrentAppExits() throws {
        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
        launcher.arguments = [
            "-c",
            "while kill -0 \"$1\" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open \"$2\"",
            "splashaudio", String(ProcessInfo.processInfo.processIdentifier), destination.path,
        ]
        try launcher.run()
    }

    private enum InstallError: LocalizedError {
        case nameInUse
        case notAnUpgrade
        case previousAppStillRunning
        case backupRetained(URL)

        var errorDescription: String? {
            switch self {
            case .nameInUse: return "An unrelated item with the same bundle name is already in Applications."
            case .notAnUpgrade: return "This build or a newer build is already in Applications. Open that copy instead."
            case .previousAppStillRunning: return "The previous version is still running."
            case .backupRetained(let url): return "Installation failed. Your previous copy is backed up at \(url.path)."
            }
        }
    }
}
