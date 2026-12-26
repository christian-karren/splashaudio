import XCTest
@testable import splashaudio

final class FocusedElementTests: XCTestCase {
    private let chrome = "com.google.Chrome"

    func testPageWithNoFieldFocusedCannotTakeText() {
        for role in ["AXWebArea", "AXButton", "AXLink", "AXCheckBox", "AXRadioButton", "AXImage"] {
            XCTAssertTrue(FocusedElement(role: role).cannotTakeText(in: chrome), role)
        }
        XCTAssertTrue(FocusedElement(role: "AXGroup", isInWebContent: true).cannotTakeText(in: chrome))
    }

    func testEditableAndUnrecognizedElementsAreAssumedToTakeText() {
        for role in ["AXTextField", "AXTextArea", "AXComboBox", "AXGroup", "AXWindow", "AXScrollArea",
                     "AXList", "AXTable", "AXCell", "AXSheet", "AXUnknown"] {
            XCTAssertFalse(FocusedElement(role: role).cannotTakeText(in: "com.example.editor"), role)
        }
        XCTAssertFalse(FocusedElement(role: "AXTextArea").cannotTakeText(in: nil))
    }

    func testPreparingAsksForRoleAndFocusWithoutHoldingUpTheCaller() {
        let release = DispatchSemaphore(value: 0)
        let role = expectation(description: "role")
        let focus = expectation(description: "focus")
        focus.expectedFulfillmentCount = 2
        FocusedElement.prepare(42) { attribute, pid in
            XCTAssertEqual(pid, 42)
            XCTAssertFalse(Thread.isMainThread)
            if attribute == "AXRole" {
                XCTAssertEqual(release.wait(timeout: .now() + 5), .success)
                role.fulfill()
            } else {
                XCTAssertEqual(attribute, "AXFocusedUIElement")
                focus.fulfill()
            }
        }
        release.signal()
        wait(for: [role, focus], timeout: 5, enforceOrder: true)
    }

    func testDesignModeEditorsTakeText() {
        XCTAssertFalse(FocusedElement(role: "AXWebArea", isValueSettable: true).cannotTakeText(in: chrome))
        XCTAssertFalse(FocusedElement(role: "AXGroup", isInWebContent: true, isValueSettable: true)
            .cannotTakeText(in: chrome))
        XCTAssertFalse(FocusedElement(role: "AXGroup", isInWebContent: true, hasEditableAncestor: true)
            .cannotTakeText(in: chrome))
    }

    func testFinderTakesTextOnlyInItsFields() {
        let finder = "com.apple.finder"
        XCTAssertTrue(FocusedElement(role: "AXList").cannotTakeText(in: finder))
        XCTAssertTrue(FocusedElement(role: "AXOutline").cannotTakeText(in: finder))
        XCTAssertFalse(FocusedElement(role: "AXTextField").cannotTakeText(in: finder))
    }
}
