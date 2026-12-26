import AppKit
import ApplicationServices
import Carbon.HIToolbox

@MainActor
final class Paster {
    private let pasteboard: NSPasteboard
    private let canPaste: @MainActor (pid_t) -> Bool
    private let sendPaste: @MainActor (pid_t) -> Bool
    private let lacksTextField: @MainActor (pid_t) -> Bool
    private var pendingPaste: Task<Bool, Never>?
    private var pendingRestore: (items: [[NSPasteboard.PasteboardType: Data]], changeCount: Int)?
    private var isQuitting = false

    convenience init() {
        self.init(pasteboard: .general, canPaste: {
            AXIsProcessTrusted() && Self.externalPasteTarget == $0
        }, lacksTextField: { target in
            let bundleID = NSRunningApplication(processIdentifier: target)?.bundleIdentifier
            return FocusedElement.current(in: target)?.cannotTakeText(in: bundleID) == true
        }, sendPaste: Self.sendCommandV)
    }

    init(
        pasteboard: NSPasteboard,
        canPaste: @escaping @MainActor (pid_t) -> Bool,
        lacksTextField: @escaping @MainActor (pid_t) -> Bool = { _ in false },
        sendPaste: @escaping @MainActor (pid_t) -> Bool
    ) {
        self.pasteboard = pasteboard
        self.canPaste = canPaste
        self.sendPaste = sendPaste
        self.lacksTextField = lacksTextField
    }

    static var externalPasteTarget: pid_t? {
        guard let active = NSWorkspace.shared.frontmostApplication,
              active.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        return active.processIdentifier
    }

    func paste(_ text: String, to target: pid_t, didDispatch: @escaping @MainActor () -> Void = {}) async -> Bool {
        let previous = pendingPaste
        let operation = Task {
            _ = await previous?.value
            return await self.dispatchPaste(text, to: target, didDispatch: didDispatch)
        }
        pendingPaste = operation
        return await withTaskCancellationHandler {
            await operation.value
        } onCancel: {
            operation.cancel()
        }
    }

    private func dispatchPaste(_ text: String, to target: pid_t, didDispatch: @MainActor () -> Void) async -> Bool {
        guard !isQuitting, !Task.isCancelled, canPaste(target) else { return false }
        let savedItems = snapshotPasteboard()

        let clearedCount = pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else {
            if pasteboard.changeCount == clearedCount {
                restorePasteboard(savedItems)
            }
            return false
        }

        let pasteCount = pasteboard.changeCount
        pendingRestore = (savedItems, pasteCount)
        defer { restorePendingClipboard() }
        try? await Task.sleep(nanoseconds: 50_000_000)
        guard !isQuitting, !Task.isCancelled, pasteboard.changeCount == pasteCount,
              canPaste(target) else {
            return false
        }
        // ⌘V is sent either way, so a wrong guess about focus only keeps the text on the clipboard.
        let missed = lacksTextField(target)
        guard sendPaste(target) else { return false }
        if missed {
            pendingRestore = nil
            try? await Task.sleep(nanoseconds: 400_000_000)
            return false
        }
        didDispatch()
        try? await Task.sleep(nanoseconds: 400_000_000)
        return true
    }

    /// Pastes a dictation, or leaves it on the clipboard when it can't be pasted.
    func deliver(_ text: String, to target: pid_t, didDispatch: @escaping @MainActor () -> Void = {}) async -> Bool {
        let dispatched = await paste(Self.separated(text), to: target, didDispatch: didDispatch)
        if !dispatched, !isQuitting, !Task.isCancelled { copy(text) }
        return dispatched
    }

    /// The trailing space keeps the next dictation from running into this one. Browser text fields
    /// don't add it themselves, and often can't say what's before the cursor.
    static func separated(_ text: String) -> String {
        text.last?.isWhitespace == false ? text + " " : text
    }

    func copy(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    func prepareToQuit() {
        isQuitting = true
        pendingPaste?.cancel()
        restorePendingClipboard()
    }

    private func restorePendingClipboard() {
        guard let pendingRestore else { return }
        self.pendingRestore = nil
        if pasteboard.changeCount == pendingRestore.changeCount {
            restorePasteboard(pendingRestore.items)
        }
    }

    private static func sendCommandV(to target: pid_t) -> Bool {
        let source = CGEventSource(stateID: .combinedSessionState)
        let keyCode = CGKeyCode(kVK_ANSI_V)

        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return false
        }
        down.flags = .maskCommand
        up.flags = .maskCommand

        down.postToPid(target)
        up.postToPid(target)
        return true
    }

    private func snapshotPasteboard() -> [[NSPasteboard.PasteboardType: Data]] {
        guard let items = pasteboard.pasteboardItems else { return [] }
        return items.map { item in
            var dict: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    dict[type] = data
                }
            }
            return dict
        }
    }

    private func restorePasteboard(_ snapshot: [[NSPasteboard.PasteboardType: Data]]) {
        pasteboard.clearContents()
        guard !snapshot.isEmpty else { return }
        let items: [NSPasteboardItem] = snapshot.map { dict in
            let item = NSPasteboardItem()
            for (type, data) in dict {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(items)
    }
}
