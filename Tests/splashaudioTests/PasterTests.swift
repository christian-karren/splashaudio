import AppKit
import XCTest
@testable import splashaudio

final class PasterTests: XCTestCase {
    @MainActor
    func testRestoresClipboardAfterDispatchingPaste() async {
        let clipboard = NSPasteboard.withUniqueName()
        XCTAssertTrue(clipboard.setString("original", forType: .string))
        let paster = Paster(pasteboard: clipboard, canPaste: { $0 == 42 }) { _ in
            XCTAssertEqual(clipboard.string(forType: .string), "dictated")
            return true
        }

        let pasted = await paster.paste("dictated", to: 42)
        XCTAssertTrue(pasted)
        XCTAssertEqual(clipboard.string(forType: .string), "original")
    }

    @MainActor
    func testDoesNotOverwriteNewerClipboardContents() async {
        let clipboard = NSPasteboard.withUniqueName()
        XCTAssertTrue(clipboard.setString("original", forType: .string))
        let paster = Paster(pasteboard: clipboard, canPaste: { $0 == 42 }) { _ in
            clipboard.clearContents()
            return clipboard.setString("new copy", forType: .string)
        }

        let pasted = await paster.paste("dictated", to: 42)
        XCTAssertTrue(pasted)
        XCTAssertEqual(clipboard.string(forType: .string), "new copy")
    }

    @MainActor
    func testRestoresClipboardWhenDispatchFails() async {
        let clipboard = NSPasteboard.withUniqueName()
        XCTAssertTrue(clipboard.setString("original", forType: .string))
        let paster = Paster(pasteboard: clipboard, canPaste: { $0 == 42 }) { _ in false }

        let pasted = await paster.paste("dictated", to: 42)
        XCTAssertFalse(pasted)
        XCTAssertEqual(clipboard.string(forType: .string), "original")
    }

    @MainActor
    func testDoesNotDispatchWhenPermissionOrTargetChangesBeforePaste() async {
        let clipboard = NSPasteboard.withUniqueName()
        XCTAssertTrue(clipboard.setString("original", forType: .string))
        var checks: [pid_t] = []
        let paster = Paster(pasteboard: clipboard, canPaste: { target in
            checks.append(target)
            return checks.count == 1
        }, sendPaste: { _ in
            XCTFail("Paste must not dispatch after the final authorization check fails")
            return false
        })

        let pasted = await paster.paste("dictated", to: 42)
        XCTAssertFalse(pasted)
        XCTAssertEqual(checks, [42, 42])
        XCTAssertEqual(clipboard.string(forType: .string), "original")
    }
}
