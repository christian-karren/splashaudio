import XCTest
@testable import splashaudio

final class DictationHotkeyTests: XCTestCase {
    func testBusyPressDoesNotStartOrLatchWhenItsReleaseArrivesAfterReady() {
        var hotkey = DictationHotkey(holdToTalkEnabled: true)
        XCTAssertEqual(hotkey.press(at: 0, canStart: true), .start)
        XCTAssertEqual(hotkey.release(at: 0.5), .stop)
        XCTAssertEqual(hotkey.press(at: 0.6, canStart: false), .unavailable)
        hotkey.recordingEnded()
        XCTAssertNil(hotkey.release(at: 0.7))
        XCTAssertEqual(hotkey.press(at: 0.8, canStart: true), .start)
        XCTAssertEqual(hotkey.release(at: 1.2), .stop)
    }

    func testFalseKeyStateCannotEndAHoldBeforeItsRelease() {
        var hotkey = DictationHotkey(holdToTalkEnabled: true)
        XCTAssertEqual(hotkey.press(at: 0, canStart: true), .start)
        for tick in 1...5 {
            hotkey.recoverMissingRelease(at: Double(tick), shortcutIsDown: false)
        }
        XCTAssertEqual(hotkey.release(at: 6), .stop)
    }

    func testWatchdogDoesNotAlterHandsFreeState() {
        var hotkey = DictationHotkey()
        XCTAssertEqual(hotkey.press(at: 3, canStart: true), .start)
        XCTAssertNil(hotkey.release(at: 2.9))
        XCTAssertNil(hotkey.release(at: 3.1))
        hotkey.recoverMissingRelease(at: 4, shortcutIsDown: false)
        XCTAssertEqual(hotkey.press(at: 5, canStart: false), .stop)
    }

    func testWatchdogClearsMissingReleaseFromBusyPressWithoutStoppingAnything() {
        var hotkey = DictationHotkey(holdToTalkEnabled: true)
        XCTAssertEqual(hotkey.press(at: 0, canStart: false), .unavailable)
        hotkey.recoverMissingRelease(at: 0.2, shortcutIsDown: false)
        hotkey.recoverMissingRelease(at: 0.5, shortcutIsDown: true)
        XCTAssertNil(hotkey.press(at: 0.6, canStart: true))
        hotkey.recoverMissingRelease(at: 1, shortcutIsDown: false)
        XCTAssertEqual(hotkey.press(at: 1.1, canStart: true), .start)
        XCTAssertEqual(hotkey.release(at: 1.5), .stop)
    }

    func testHoldStartsOnPressAndStopsOnReleaseWithoutRepeating() {
        var hotkey = DictationHotkey(holdToTalkEnabled: true)
        XCTAssertEqual(hotkey.press(at: 0, canStart: true), .start)
        XCTAssertNil(hotkey.press(at: 0.2, canStart: false))
        XCTAssertEqual(hotkey.release(at: 0.3), .stop)
        XCTAssertNil(hotkey.release(at: 0.4))
    }

    func testQuickTapLatchesUntilNextPress() {
        var hotkey = DictationHotkey(holdToTalkEnabled: true)
        XCTAssertEqual(hotkey.press(at: 0, canStart: true), .start)
        XCTAssertNil(hotkey.release(at: 0.1))
        XCTAssertEqual(hotkey.press(at: 1, canStart: false), .stop)
        XCTAssertNil(hotkey.press(at: 1.1, canStart: false))
        XCTAssertNil(hotkey.release(at: 1.2))
        XCTAssertEqual(hotkey.press(at: 2, canStart: true), .start)
    }

    func testDefaultTogglesOnPressRegardlessOfHoldDuration() {
        var hotkey = DictationHotkey()
        XCTAssertNil(hotkey.release(at: 0))
        XCTAssertEqual(hotkey.press(at: 0, canStart: true), .start)
        XCTAssertNil(hotkey.press(at: 0.4, canStart: false))
        XCTAssertNil(hotkey.release(at: 0.8))
        XCTAssertEqual(hotkey.press(at: 1, canStart: false), .stop)
        XCTAssertNil(hotkey.press(at: 1.1, canStart: false))
        XCTAssertNil(hotkey.release(at: 1.2))
        XCTAssertEqual(hotkey.press(at: 2, canStart: true), .start)
    }

    func testWatchdogRecoversMissingReleaseWithoutStoppingDefaultRecording() {
        var hotkey = DictationHotkey()
        XCTAssertEqual(hotkey.press(at: 0, canStart: true), .start)
        hotkey.recoverMissingRelease(at: 0.5, shortcutIsDown: false)
        XCTAssertEqual(hotkey.press(at: 1, canStart: false), .stop)
    }

    func testUnavailableOrFailedStartDoesNotLatch() {
        var hotkey = DictationHotkey()
        XCTAssertEqual(hotkey.press(at: 0, canStart: false), .unavailable)
        XCTAssertNil(hotkey.release(at: 0.1))
        XCTAssertEqual(hotkey.press(at: 1, canStart: true), .start)
        hotkey.recordingEnded()
        XCTAssertNil(hotkey.release(at: 1.1))
        XCTAssertEqual(hotkey.press(at: 2, canStart: true), .start)
    }

    func testStoppingHandsFreeDoesNotCauseADuplicateRelease() {
        var hotkey = DictationHotkey()
        XCTAssertEqual(hotkey.press(at: 0, canStart: true), .start)
        XCTAssertNil(hotkey.release(at: 0.1))
        XCTAssertEqual(hotkey.press(at: 1, canStart: false), .stop)
        hotkey.recordingEnded()
        XCTAssertNil(hotkey.release(at: 1.4))
        XCTAssertEqual(hotkey.press(at: 2, canStart: true), .start)
        hotkey.recordingEnded()
        XCTAssertNil(hotkey.release(at: 2.4))
        XCTAssertEqual(hotkey.press(at: 3, canStart: true), .start)
    }
}
