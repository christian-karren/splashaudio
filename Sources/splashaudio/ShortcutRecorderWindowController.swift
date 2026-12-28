import AppKit
import Carbon.HIToolbox

@MainActor
final class ShortcutRecorderWindowController: NSWindowController, NSWindowDelegate {
    private let onClose: (Shortcut?) -> Void
    private var recorded: Shortcut?

    init(current: Shortcut, onClose: @escaping (Shortcut?) -> Void) {
        self.onClose = onClose
        let window = ShortcutCaptureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 130),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        super.init(window: window)
        window.title = "Change Shortcut"
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.center()

        let view = ShortcutCaptureView(current: current)
        view.onRecord = { [weak self] shortcut in
            self?.recorded = shortcut
            self?.close()
        }
        view.onCancel = { [weak self] in self?.close() }
        window.onOptionTap = { [weak self] in
            self?.recorded = .standard
            self?.close()
        }
        window.contentView = view
        window.initialFirstResponder = view
    }

    required init?(coder: NSCoder) { nil }

    func windowWillClose(_ notification: Notification) { onClose(recorded) }
}

private final class ShortcutCaptureWindow: NSWindow {
    var onOptionTap: (() -> Void)?
    private var optionDetector = OptionTapDetector()

    override func sendEvent(_ event: NSEvent) {
        if let cgEvent = event.cgEvent, optionDetector.handle(cgEvent, type: cgEvent.type) {
            onOptionTap?()
        } else {
            super.sendEvent(event)
        }
    }

    override func resignKey() {
        optionDetector = OptionTapDetector()
        super.resignKey()
    }
}

final class ShortcutCaptureView: NSView {
    var onRecord: ((Shortcut) -> Void)?
    var onCancel: (() -> Void)?
    private let message = NSTextField(wrappingLabelWithString: "")

    init(current: Shortcut) {
        super.init(frame: .zero)
        message.stringValue = "Press the new shortcut or tap either Option key. The current one is \(current.label).\nPress Esc to keep it."
        message.alignment = .center
        message.translatesAutoresizingMaskIntoConstraints = false
        addSubview(message)
        NSLayoutConstraint.activate([
            message.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            message.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            message.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        keyDown(with: event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        if Int(event.keyCode) == kVK_Escape {
            onCancel?()
        } else if let shortcut = Shortcut(
            keyCode: event.keyCode, flags: event.modifierFlags, characters: event.charactersIgnoringModifiers
        ) {
            onRecord?(shortcut)
        } else {
            message.stringValue = "Tap Option, or use ⌃ or ⌥ with a key, ⌘⇧ with a key, or a function key.\nPress Esc to cancel."
        }
    }
}
