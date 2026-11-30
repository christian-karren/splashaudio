import AppKit
import XCTest
@testable import splashaudio

final class PasterTests: XCTestCase {
    @MainActor
    func testRestoresClipboardAfterDispatchingPaste() async {
        let clipboard = NSPasteboard.withUniqueName()
        XCTAssertTrue(clipboard.setString("original", forType: .string))
        let paster = Paster(pasteboard: clipboard) {
            XCTAssertEqual(clipboard.string(forType: .string), "dictated")
            return true
        }

        let pasted = await paster.paste("dictated")
        XCTAssertTrue(pasted)
        XCTAssertEqual(clipboard.string(forType: .string), "original")
    }

    @MainActor
    func testDoesNotOverwriteNewerClipboardContents() async {
        let clipboard = NSPasteboard.withUniqueName()
        XCTAssertTrue(clipboard.setString("original", forType: .string))
        let paster = Paster(pasteboard: clipboard) {
            clipboard.clearContents()
            return clipboard.setString("new copy", forType: .string)
        }

        let pasted = await paster.paste("dictated")
        XCTAssertTrue(pasted)
        XCTAssertEqual(clipboard.string(forType: .string), "new copy")
    }

    @MainActor
    func testRestoresClipboardWhenDispatchFails() async {
        let clipboard = NSPasteboard.withUniqueName()
        XCTAssertTrue(clipboard.setString("original", forType: .string))
        let paster = Paster(pasteboard: clipboard) { false }

        let pasted = await paster.paste("dictated")
        XCTAssertFalse(pasted)
        XCTAssertEqual(clipboard.string(forType: .string), "original")
    }
}
