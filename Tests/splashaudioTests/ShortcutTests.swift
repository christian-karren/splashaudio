import AppKit
import Carbon.HIToolbox
import XCTest
@testable import splashaudio

final class ShortcutTests: XCTestCase {
    private func shortcut(_ code: Int, _ flags: NSEvent.ModifierFlags, _ characters: String?) -> Shortcut? {
        Shortcut(keyCode: UInt16(code), flags: flags, characters: characters)
    }

    func testDefaultShortcutIsEitherOptionKey() {
        XCTAssertEqual(Shortcut.standard.label, "Option")
        XCTAssertEqual(Shortcut.standard.keycapLabels, ["Option"])
        XCTAssertTrue(Shortcut.standard.isSoloOption)
        XCTAssertEqual(shortcut(kVK_ANSI_Semicolon, [.command, .shift], ";")?.label, "⌘⇧;")
    }

    func testAcceptsCombinationsThatDoNotTypeText() {
        XCTAssertEqual(shortcut(kVK_ANSI_D, [.control, .option], "d")?.label, "⌃⌥D")
        XCTAssertEqual(shortcut(kVK_Space, [.option], " ")?.label, "⌥Space")
        XCTAssertEqual(shortcut(kVK_F5, [], "\u{F708}")?.label, "F5")
        XCTAssertEqual(shortcut(kVK_F5, [], "\u{F708}")?.keycapLabels, ["F5"])
    }

    func testRejectsKeysThatWouldSwallowTypingPastingOrCancel() {
        XCTAssertNil(shortcut(kVK_ANSI_D, [], "d"))
        XCTAssertNil(shortcut(kVK_ANSI_D, [.shift], "D"))
        XCTAssertNil(shortcut(kVK_ANSI_V, [.command], "v"))
        XCTAssertNil(shortcut(kVK_Escape, [.control], "\u{1B}"))
        XCTAssertNil(shortcut(kVK_LeftArrow, [.control], "\u{F702}"))
    }

    func testChosenShortcutSurvivesRelaunch() throws {
        let suite = "splashaudio-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(Shortcut.load(from: defaults), .standard)

        let chosen = try XCTUnwrap(shortcut(kVK_ANSI_D, [.control, .option], "d"))
        chosen.save(to: defaults)

        XCTAssertEqual(Shortcut.load(from: defaults), chosen)
        XCTAssertEqual(Shortcut.load(from: defaults).keycapLabels, ["⌃", "⌥", "D"])
    }

    func testBuild20DefaultMigratesOnce() throws {
        let suite = "splashaudio-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let build20 = try XCTUnwrap(shortcut(kVK_ANSI_Semicolon, [.command, .shift], ";"))
        build20.save(to: defaults)
        defaults.set(20, forKey: "ShortcutMigrationVersion")

        Shortcut.migrateBuild20Default(in: defaults)
        XCTAssertEqual(Shortcut.load(from: defaults), .standard)
        XCTAssertEqual(defaults.integer(forKey: "ShortcutMigrationVersion"), 21)

        build20.save(to: defaults)
        Shortcut.migrateBuild20Default(in: defaults)
        XCTAssertEqual(Shortcut.load(from: defaults), build20)
    }

    func testMigrationPreservesCustomShortcutAndUsesOptionWhenUnset() throws {
        let suite = "splashaudio-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        Shortcut.migrateBuild20Default(in: defaults)
        XCTAssertEqual(Shortcut.load(from: defaults), .standard)
        XCTAssertEqual(defaults.integer(forKey: "ShortcutMigrationVersion"), 21)

        defaults.removePersistentDomain(forName: suite)
        let custom = try XCTUnwrap(shortcut(kVK_F5, [], nil))
        custom.save(to: defaults)
        Shortcut.migrateBuild20Default(in: defaults)
        XCTAssertEqual(Shortcut.load(from: defaults), custom)
        XCTAssertEqual(defaults.integer(forKey: "ShortcutMigrationVersion"), 21)
    }

    @MainActor
    func testCaptureViewRecordsAShortcutAndEscCancels() throws {
        let view = ShortcutCaptureView(current: .standard)
        var recorded: [Shortcut] = []
        var cancelled = 0
        view.onRecord = { recorded.append($0) }
        view.onCancel = { cancelled += 1 }
        func press(_ code: Int, _ flags: NSEvent.ModifierFlags, _ characters: String) throws {
            view.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: UInt16(code)
            )))
        }

        try press(kVK_ANSI_D, [], "d")
        XCTAssertTrue(recorded.isEmpty)
        try press(kVK_ANSI_D, [.control, .option], "d")
        try press(kVK_Escape, [], "\u{1B}")

        XCTAssertEqual(recorded.map(\.label), ["⌃⌥D"])
        XCTAssertEqual(cancelled, 1)
    }
}
