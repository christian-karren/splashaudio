import XCTest
@testable import splashaudio

final class AppInstallationTests: XCTestCase {
    func testCopiesToCanonicalNameAndKeepsTheSource() throws {
        let installation = try makeInstallation()
        XCTAssertTrue(installation.canOfferInstall)
        try installation.install()
        XCTAssertEqual(installation.destination.lastPathComponent, "Talkbot.app")
        XCTAssertTrue(FileManager.default.fileExists(atPath: installation.source.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: installation.destination.path))
        XCTAssertFalse(AppInstallation(source: installation.destination, applicationsDirectory: installation.applicationsDirectory).canOfferInstall)
    }

    func testReplacesAnOlderCopy() throws {
        let installation = try makeInstallation()
        try writeBundle(at: installation.destination, build: "2")
        try installation.install()
        XCTAssertEqual(try readBuild(at: installation.destination), "3")
    }

    func testMigratesTheLegacyBundleName() throws {
        let installation = try makeInstallation()
        let legacy = installation.applicationsDirectory.appendingPathComponent("splashaudio.app")
        try writeBundle(at: legacy, build: "1")
        XCTAssertTrue(installation.replacesExistingApp)
        try installation.install()
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        XCTAssertEqual(try readBuild(at: installation.destination), "3")
    }

    func testMigratesThePreviousBundleName() throws {
        let installation = try makeInstallation()
        let previous = installation.applicationsDirectory.appendingPathComponent("Splash Audio.app")
        try writeBundle(at: previous, build: "2")
        XCTAssertTrue(installation.replacesExistingApp)
        try installation.install()
        XCTAssertFalse(FileManager.default.fileExists(atPath: previous.path))
        XCTAssertEqual(try readBuild(at: installation.destination), "3")
    }

    func testDoesNotReplaceAnUnrelatedAppWithThePreviousBundleName() throws {
        let installation = try makeInstallation()
        let previous = installation.applicationsDirectory.appendingPathComponent("Splash Audio.app")
        try writeBundle(at: previous, build: "2", identifier: "test.unrelated")
        XCTAssertThrowsError(try installation.install())
        XCTAssertEqual(try readBuild(at: previous), "2")
        XCTAssertFalse(FileManager.default.fileExists(atPath: installation.destination.path))
    }

    func testDoesNotReplaceNewerOrUnrelatedApps() throws {
        let newer = try makeInstallation()
        try writeBundle(at: newer.destination, build: "10")
        XCTAssertThrowsError(try newer.install())
        XCTAssertEqual(try readBuild(at: newer.destination), "10")

        let unrelated = try makeInstallation()
        try writeBundle(at: unrelated.destination, build: "1", identifier: "test.unrelated")
        XCTAssertThrowsError(try unrelated.install())
        XCTAssertEqual(try readBuild(at: unrelated.destination), "1")
    }

    @MainActor
    func testInstalledTalkbotStopsThenTrashesPreviousAppOnLaunch() async throws {
        let (installed, previous) = try makeLaunchInstallation()
        try writeBundle(at: previous, build: "17", identifier: "com.christiankarren.splashaudio")
        let trashed = installed.applicationsDirectory.deletingLastPathComponent().appendingPathComponent("Trashed.app")
        var stopped = false
        try await installed.trashPreviousAppOnLaunch(terminate: { url, identifier in
            XCTAssertEqual(url, previous)
            XCTAssertEqual(identifier, "com.christiankarren.splashaudio")
            stopped = true
            return true
        }, trash: { url in
            XCTAssertTrue(stopped)
            try FileManager.default.moveItem(at: url, to: trashed)
        })
        XCTAssertFalse(FileManager.default.fileExists(atPath: previous.path))
        XCTAssertEqual(try readBuild(at: trashed), "17")
        XCTAssertEqual(try readBuild(at: installed.source), "19")
    }

    @MainActor
    func testLaunchCleanupIgnoresMissingAndUnrelatedPreviousApps() async throws {
        let (installed, previous) = try makeLaunchInstallation()
        try await assertNoLaunchCleanup(installed)
        try writeBundle(at: previous, build: "17", identifier: "test.unrelated")
        try await assertNoLaunchCleanup(installed)
        XCTAssertEqual(try readBuild(at: previous), "17")
    }

    @MainActor
    func testLaunchCleanupIgnoresTalkbotOutsideApplications() async throws {
        let (installed, previous) = try makeLaunchInstallation()
        try writeBundle(at: previous, build: "17", identifier: "com.christiankarren.splashaudio")
        let outside = installed.applicationsDirectory.deletingLastPathComponent()
            .appendingPathComponent("Talkbot.app", isDirectory: true)
        try writeBundle(at: outside, build: "19", identifier: "com.christiankarren.splashaudio")
        try await assertNoLaunchCleanup(AppInstallation(source: outside, applicationsDirectory: installed.applicationsDirectory))
        XCTAssertEqual(try readBuild(at: previous), "17")
    }

    @MainActor
    func testLaunchCleanupLeavesPreviousAppIfItDoesNotStop() async throws {
        let (installed, previous) = try makeLaunchInstallation()
        try writeBundle(at: previous, build: "17", identifier: "com.christiankarren.splashaudio")
        do {
            try await installed.trashPreviousAppOnLaunch(terminate: { _, _ in false }, trash: { _ in
                XCTFail("The previous app is still running")
            })
            XCTFail("Expected shutdown failure")
        } catch {
            XCTAssertEqual(error.localizedDescription, "The previous version is still running.")
        }
        XCTAssertEqual(try readBuild(at: previous), "17")
    }

    @MainActor
    private func assertNoLaunchCleanup(_ installation: AppInstallation) async throws {
        try await installation.trashPreviousAppOnLaunch(terminate: { _, _ in
            XCTFail("Should not terminate anything")
            return true
        }, trash: { _ in
            XCTFail("Should not trash anything")
        })
    }

    private func makeLaunchInstallation() throws -> (AppInstallation, URL) {
        let setup = try makeInstallation()
        try writeBundle(at: setup.destination, build: "19", identifier: "com.christiankarren.splashaudio")
        let installed = AppInstallation(source: setup.destination, applicationsDirectory: setup.applicationsDirectory)
        return (installed, installed.applicationsDirectory.appendingPathComponent("Splash Audio.app", isDirectory: true))
    }

    private func makeInstallation() throws -> AppInstallation {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        let applications = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: applications, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("splashaudio copy.app", isDirectory: true)
        try writeBundle(at: source, build: "3")
        return AppInstallation(source: source, applicationsDirectory: applications)
    }

    private func writeBundle(at url: URL, build: String, identifier: String = "test.splashaudio") throws {
        let info = url.appendingPathComponent("Contents/Info.plist")
        try FileManager.default.createDirectory(at: info.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": identifier, "CFBundleVersion": build, "CFBundlePackageType": "APPL"],
            format: .xml,
            options: 0
        )
        try data.write(to: info)
    }

    private func readBuild(at url: URL) throws -> String? {
        let data = try Data(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]
        return plist?["CFBundleVersion"]
    }
}
