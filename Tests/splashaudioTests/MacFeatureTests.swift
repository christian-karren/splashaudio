import AppKit
import Carbon.HIToolbox
import XCTest
@testable import splashaudio

final class MacFeatureTests: XCTestCase {
    @MainActor
    func testListeningIndicatorShowsWithoutTakingFocusAndHides() throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.main == nil, "No screen")
        let indicator = ListeningIndicator()
        indicator.setVisible(true)
        let panel = try XCTUnwrap(indicator.panel)
        XCTAssertTrue(indicator.isVisible)
        XCTAssertFalse(panel.isKeyWindow)
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(panel.collectionBehavior.contains(.fullScreenAuxiliary))

        indicator.setVisible(false)

        XCTAssertFalse(indicator.isVisible)
        XCTAssertFalse(panel.isVisible)
    }

    func testChosenMicrophoneIsRememberedUntilSystemDefaultIsPicked() throws {
        let suite = "splashaudio-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let microphone = Microphone(uid: "usb-1", name: "USB Mic")
        XCTAssertNil(Microphones.selected(in: defaults))

        Microphones.select(microphone, in: defaults)
        XCTAssertEqual(Microphones.selected(in: defaults), microphone)

        Microphones.select(nil, in: defaults)
        XCTAssertNil(Microphones.selected(in: defaults))
    }

    func testUnpluggedMicrophoneHasNoDevice() {
        XCTAssertNil(Microphones.deviceID(forUID: "splashaudio-test-missing-device"))
    }

    @MainActor
    func testMicrophoneMenuKeepsADisconnectedChoiceVisible() throws {
        _ = NSApplication.shared
        let statusBar = StatusBarController()
        defer { NSStatusBar.system.removeStatusItem(statusBar.item) }
        let submenu = try XCTUnwrap(statusBar.item.menu?.item(withTitle: "Microphone")?.submenu)
        let builtIn = Microphone(uid: "built-in", name: "Built-in Microphone")

        statusBar.updateMicrophoneMenu(available: [builtIn], selected: nil)
        XCTAssertEqual(submenu.items.map(\.title), ["System Default", "Built-in Microphone"])
        XCTAssertEqual(submenu.items.map(\.state), [.on, .off])

        statusBar.updateMicrophoneMenu(available: [builtIn], selected: Microphone(uid: "usb-1", name: "USB Mic"))
        XCTAssertEqual(submenu.items.map(\.title), ["System Default", "Built-in Microphone", "USB Mic (not connected)"])
        XCTAssertEqual(submenu.items.map(\.state), [.off, .off, .on])
    }

    @MainActor
    func testLastDictationCanBeCopiedAgainOnceThereIsOne() throws {
        _ = NSApplication.shared
        let statusBar = StatusBarController()
        defer { NSStatusBar.system.removeStatusItem(statusBar.item) }
        let menu = try XCTUnwrap(statusBar.item.menu)
        let index = menu.indexOfItem(withTitle: "Copy Last Dictation")
        XCTAssertTrue(menu.items[index].isHidden)
        var copied: String?
        statusBar.onCopyLastDictation = { copied = $0 }

        statusBar.lastDictation = "kept words"
        XCTAssertFalse(menu.items[index].isHidden)
        menu.performActionForItem(at: index)

        XCTAssertEqual(copied, "kept words")
    }

    func testLaunchAtLoginToggleFollowsTheSystemStatus() {
        XCTAssertEqual(LoginItem.change(from: .notRegistered), .register)
        XCTAssertEqual(LoginItem.change(from: .notFound), .register)
        XCTAssertEqual(LoginItem.change(from: .enabled), .unregister)
        XCTAssertEqual(LoginItem.change(from: .requiresApproval), .openSettings)
    }

    func testOnlyALoginItemLaunchSkipsSetup() {
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenApplication),
            targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        XCTAssertFalse(LoginItem.launchedApp(with: event))
        XCTAssertFalse(LoginItem.launchedApp(with: nil))

        event.setParam(
            NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem)),
            forKeyword: AEKeyword(keyAEPropData)
        )

        XCTAssertTrue(LoginItem.launchedApp(with: event))
    }
}
