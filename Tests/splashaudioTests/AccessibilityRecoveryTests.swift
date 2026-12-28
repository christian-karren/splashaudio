import Foundation
import XCTest
@testable import splashaudio

final class AccessibilityRecoveryTests: XCTestCase {
    func testResetAppearsAfterWaitingWithoutAnyConfirmation() {
        var recovery = AccessibilityRecovery()
        let start = Date(timeIntervalSince1970: 100)
        XCTAssertFalse(recovery.canReset(at: start))
        recovery.openedSettings(at: start)
        recovery.openedSettings(at: start.addingTimeInterval(8))
        XCTAssertFalse(recovery.canReset(at: start.addingTimeInterval(9)))
        XCTAssertTrue(recovery.canReset(at: start.addingTimeInterval(10)))
        recovery.clear()
        XCTAssertFalse(recovery.canReset(at: start.addingTimeInterval(20)))
    }

    func testResetAppearsImmediatelyOnReturnFromSettings() {
        var recovery = AccessibilityRecovery()
        let start = Date(timeIntervalSince1970: 100)
        recovery.returnedToTalkbot()
        XCTAssertFalse(recovery.canReset(at: start))
        recovery.openedSettings(at: start)
        recovery.returnedToTalkbot()
        XCTAssertTrue(recovery.canReset(at: start.addingTimeInterval(1)))
    }
}
