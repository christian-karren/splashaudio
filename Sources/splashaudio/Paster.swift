import AppKit
import Carbon.HIToolbox

@MainActor
final class Paster {
    private let pasteboard: NSPasteboard
    private let sendPaste: @MainActor () -> Bool

    convenience init() {
        self.init(pasteboard: .general, sendPaste: Self.sendCommandV)
    }

    init(pasteboard: NSPasteboard, sendPaste: @escaping @MainActor () -> Bool) {
        self.pasteboard = pasteboard
        self.sendPaste = sendPaste
    }

    static var hasExternalPasteTarget: Bool {
        guard let active = NSWorkspace.shared.frontmostApplication else { return false }
        return active.processIdentifier != ProcessInfo.processInfo.processIdentifier
    }

    func paste(_ text: String) async -> Bool {
        let savedItems = snapshotPasteboard()

        let clearedCount = pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else {
            if pasteboard.changeCount == clearedCount {
                restorePasteboard(savedItems)
            }
            return false
        }

        let pasteCount = pasteboard.changeCount
        defer {
            if pasteboard.changeCount == pasteCount { restorePasteboard(savedItems) }
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        guard !Task.isCancelled, pasteboard.changeCount == pasteCount, sendPaste() else {
            return false
        }
        try? await Task.sleep(nanoseconds: 400_000_000)
        return true
    }

    private static func sendCommandV() -> Bool {
        guard hasExternalPasteTarget else { return false }
        let source = CGEventSource(stateID: .combinedSessionState)
        let keyCode = CGKeyCode(kVK_ANSI_V)

        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return false
        }
        down.flags = .maskCommand
        up.flags = .maskCommand

        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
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
