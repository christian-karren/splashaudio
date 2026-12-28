import Carbon.HIToolbox
import CoreGraphics
import XCTest
@testable import splashaudio

final class OptionTapDetectorTests: XCTestCase {
    func testEitherOptionKeyTogglesOnlyOnRelease() {
        var detector = OptionTapDetector()

        XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_Option, flags: .maskAlternate, at: 1))
        XCTAssertTrue(detector.handle(.flagsChanged, code: kVK_Option, flags: [], at: 1.2))
        XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_RightOption, flags: .maskAlternate, at: 2))
        XCTAssertTrue(detector.handle(.flagsChanged, code: kVK_RightOption, flags: [], at: 2.2))
        XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_RightOption, flags: [], at: 2.3))
    }

    func testOptionWithTypingClickOrScrollIsNotATap() {
        for type: CGEventType in [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel] {
            var detector = OptionTapDetector()

            XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_Option, flags: .maskAlternate, at: 1))
            XCTAssertFalse(detector.handle(type, code: 0, flags: .maskAlternate, at: 1.1))
            XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_Option, flags: [], at: 1.2))
        }
    }

    func testOptionDoesNotCountIfAKeyOrMouseButtonWasAlreadyHeld() {
        for (down, up): (CGEventType, CGEventType) in [(.keyDown, .keyUp), (.leftMouseDown, .leftMouseUp)] {
            var detector = OptionTapDetector(isKeyDown: { $0 == kVK_ANSI_A })

            XCTAssertFalse(detector.handle(down, code: 0, flags: [], at: 1))
            XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_Option, flags: .maskAlternate, at: 1.1))
            XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_Option, flags: [], at: 1.2))
            XCTAssertFalse(detector.handle(up, code: 0, flags: [], at: 1.3))
            XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_Option, flags: .maskAlternate, at: 1.4))
            XCTAssertTrue(detector.handle(.flagsChanged, code: kVK_Option, flags: [], at: 1.5))
        }
    }

    func testOptionTapRecoversAfterMissingAKeyRelease() {
        var detector = OptionTapDetector(isKeyDown: { $0 == kVK_ANSI_B })

        XCTAssertFalse(detector.handle(.keyDown, code: kVK_ANSI_A, flags: [], at: 1))
        XCTAssertFalse(detector.handle(.keyDown, code: kVK_ANSI_B, flags: [], at: 1.1))
        XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_Option, flags: .maskAlternate, at: 2))
        XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_Option, flags: [], at: 2.1))
        XCTAssertFalse(detector.handle(.keyUp, code: kVK_ANSI_B, flags: [], at: 2.2))
        XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_Option, flags: .maskAlternate, at: 3))
        XCTAssertTrue(detector.handle(.flagsChanged, code: kVK_Option, flags: [], at: 3.1))
    }

    func testOtherModifiersDirtyTheTapBeforeOrAfterOptionGoesDown() {
        let modifiers: [(Int, CGEventFlags)] = [
            (kVK_Command, .maskCommand), (kVK_Shift, .maskShift),
            (kVK_Control, .maskControl), (kVK_Function, .maskSecondaryFn),
        ]
        for (key, flag) in modifiers {
            var detector = OptionTapDetector()
            let chord = flag.union(.maskAlternate)

            XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_Option, flags: chord, at: 1))
            XCTAssertFalse(detector.handle(.flagsChanged, code: key, flags: .maskAlternate, at: 1.1))
            XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_Option, flags: [], at: 1.2))

            XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_RightOption, flags: .maskAlternate, at: 2))
            XCTAssertFalse(detector.handle(.flagsChanged, code: key, flags: chord, at: 2.1))
            XCTAssertFalse(detector.handle(.flagsChanged, code: key, flags: .maskAlternate, at: 2.15))
            XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_RightOption, flags: [], at: 2.2))
        }
    }

    func testOverlappingOptionKeysNeverCountAsATap() {
        for releasedLast in [kVK_Option, kVK_RightOption] {
            var detector = OptionTapDetector()
            let releasedFirst = releasedLast == kVK_Option ? kVK_RightOption : kVK_Option
            XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_Option, flags: .maskAlternate, at: 1))
            XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_RightOption, flags: .maskAlternate, at: 1.05))
            XCTAssertFalse(detector.handle(.flagsChanged, code: releasedFirst, flags: .maskAlternate, at: 1.1))
            XCTAssertFalse(detector.handle(.flagsChanged, code: releasedLast, flags: [], at: 1.2))
            XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_Option, flags: .maskAlternate, at: 1.3))
            XCTAssertTrue(detector.handle(.flagsChanged, code: kVK_Option, flags: [], at: 1.4))
        }
    }

    func testOptionHoldMustBeShorterThanPointThreeFiveSeconds() {
        var detector = OptionTapDetector()

        XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_Option, flags: .maskAlternate, at: 1))
        XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_Option, flags: [], at: 1.35))
        XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_RightOption, flags: .maskAlternate, at: 2))
        XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_RightOption, flags: [], at: 2.5))
        XCTAssertFalse(detector.handle(.flagsChanged, code: kVK_RightOption, flags: .maskAlternate, at: 3))
        XCTAssertTrue(detector.handle(.flagsChanged, code: kVK_RightOption, flags: [], at: 3.349))
    }
}
