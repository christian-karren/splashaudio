import AppKit
import XCTest
@testable import splashaudio

final class PasterTests: XCTestCase {
    @MainActor
    func testQuitRestoresClipboardSynchronouslyBeforePasteCleanupFinishes() async {
        let clipboard = NSPasteboard.withUniqueName()
        XCTAssertTrue(clipboard.setString("original", forType: .string))
        let paster = Paster(pasteboard: clipboard, canPaste: { _ in true }, sendPaste: { _ in true })
        let pasted = await paster.paste("dictated", to: 42) {
            XCTAssertEqual(clipboard.string(forType: .string), "dictated")
            paster.prepareToQuit()
            XCTAssertEqual(clipboard.string(forType: .string), "original")
            clipboard.clearContents()
            XCTAssertTrue(clipboard.setString("new copy", forType: .string))
        }
        XCTAssertTrue(pasted)
        XCTAssertEqual(clipboard.string(forType: .string), "new copy")
    }

    @MainActor
    func testDispatchLetsNextDictationStartWhileClipboardRestoresInOrder() async {
        let clipboard = NSPasteboard.withUniqueName()
        XCTAssertTrue(clipboard.setString("original", forType: .string))
        var sent: [String] = []
        let paster = Paster(pasteboard: clipboard, canPaste: { _ in true }) { _ in
            sent.append(clipboard.string(forType: .string) ?? "")
            return true
        }
        var next: Task<Bool, Never>?
        let first = await paster.paste("first", to: 42) {
            XCTAssertEqual(clipboard.string(forType: .string), "first")
            next = Task { await paster.paste("second", to: 42) }
        }
        let second = await next?.value
        XCTAssertTrue(first)
        XCTAssertEqual(second, true)
        XCTAssertEqual(sent, ["first", "second"])
        XCTAssertEqual(clipboard.string(forType: .string), "original")
    }

    @MainActor
    func testCopyLeavesTheDictationOnTheClipboard() async {
        let clipboard = NSPasteboard.withUniqueName()
        clipboard.setString("original", forType: .string)
        await Paster(pasteboard: clipboard, canPaste: { _ in false }, sendPaste: { _ in false }).copy("dictation")
        XCTAssertEqual(clipboard.string(forType: .string), "dictation")
    }

    @MainActor
    func testPasteWithNoTextFieldIsSentButKeepsTheDictationOnTheClipboard() async {
        let clipboard = NSPasteboard.withUniqueName()
        clipboard.setString("original", forType: .string)
        var sent: [String] = []
        var dispatchReported = false
        let paster = Paster(pasteboard: clipboard, canPaste: { _ in true }, lacksTextField: { _ in true }) { _ in
            sent.append(clipboard.string(forType: .string) ?? "")
            return true
        }

        let delivered = await paster.deliver("dictation", to: 42) { dispatchReported = true }

        XCTAssertFalse(delivered)
        XCTAssertFalse(dispatchReported)
        XCTAssertEqual(sent, ["dictation "])
        XCTAssertEqual(clipboard.string(forType: .string), "dictation")
    }

    @MainActor
    func testQuittingAfterAPasteWithNoTextFieldKeepsTheDictation() async {
        let clipboard = NSPasteboard.withUniqueName()
        clipboard.setString("original", forType: .string)
        var paster: Paster!
        paster = Paster(pasteboard: clipboard, canPaste: { _ in true }, lacksTextField: { _ in true }) { _ in
            Task { paster.prepareToQuit() }
            return true
        }

        _ = await paster.deliver("dictation", to: 42)

        XCTAssertEqual(clipboard.string(forType: .string), "dictation ")
    }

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

    @MainActor
    func testBackToBackDictationsAreSeparatedWhenTheFieldAddsNoSpace() async {
        let clipboard = NSPasteboard.withUniqueName()
        var field = ""
        let paster = Paster(pasteboard: clipboard, canPaste: { _ in true }) { _ in
            field += clipboard.string(forType: .string) ?? ""
            return true
        }

        _ = await paster.deliver("First dictation.", to: 42)
        _ = await paster.deliver("Second dictation.", to: 42)

        XCTAssertEqual(field, "First dictation. Second dictation. ")
    }

    @MainActor
    func testSeparatorIsNotAddedToEmptyOrAlreadySpacedText() {
        XCTAssertEqual(Paster.separated(""), "")
        XCTAssertEqual(Paster.separated("line\n"), "line\n")
        XCTAssertEqual(Paster.separated("word "), "word ")
    }

    @MainActor
    func testUndeliverableDictationStaysOnTheClipboard() async {
        for allowed in [false, true] {
            let clipboard = NSPasteboard.withUniqueName()
            clipboard.setString("original", forType: .string)
            let paster = Paster(pasteboard: clipboard, canPaste: { _ in allowed }, sendPaste: { _ in false })

            let delivered = await paster.deliver("dictation", to: 42)

            XCTAssertFalse(delivered)
            XCTAssertEqual(clipboard.string(forType: .string), "dictation")
        }
    }

    @MainActor
    func testQuittingDoesNotReplaceTheClipboardWithAnUndeliveredDictation() async {
        let clipboard = NSPasteboard.withUniqueName()
        clipboard.setString("original", forType: .string)
        let paster = Paster(pasteboard: clipboard, canPaste: { _ in true }, sendPaste: { _ in true })
        paster.prepareToQuit()

        let delivered = await paster.deliver("dictation", to: 42)

        XCTAssertFalse(delivered)
        XCTAssertEqual(clipboard.string(forType: .string), "original")
    }
}
