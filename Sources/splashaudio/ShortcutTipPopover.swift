import AppKit

@MainActor
final class ShortcutTipPopover: NSObject, NSPopoverDelegate {
    private let popover = NSPopover()
    private var clickMonitors: [Any] = []

    func show(anchoredTo button: NSStatusBarButton) -> Bool {
        guard let window = button.window, window.isVisible else { return false }
        if popover.isShown { return true }
        popover.behavior = .transient
        popover.delegate = self
        let content = TipContentController(shortcut: .current)
        popover.contentViewController = content
        popover.contentSize = content.preferredContentSize
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if popover.isShown { monitorOutsideClicks() }
        return popover.isShown
    }

    func close() { popover.close() }

    func updateShortcut() {
        guard popover.isShown, let content = popover.contentViewController as? TipContentController else { return }
        content.update(shortcut: .current)
    }

    func popoverDidClose(_ notification: Notification) {
        clickMonitors.forEach { NSEvent.removeMonitor($0) }
        clickMonitors.removeAll()
    }

    private func monitorOutsideClicks() {
        let mouseDown: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let local = NSEvent.addLocalMonitorForEvents(matching: mouseDown) { [weak self] event in
            if let self, event.window !== self.popover.contentViewController?.view.window { self.close() }
            return event
        }
        let global = NSEvent.addGlobalMonitorForEvents(matching: mouseDown) { [weak self] _ in self?.close() }
        clickMonitors = [local, global].compactMap { $0 }
    }
}

@MainActor
final class TipContentController: NSViewController {
    private let instruction = NSStackView()
    private let shortcutLabel = TipContentController.makeLabel("", size: 13.5, weight: .medium)

    init(shortcut: Shortcut) {
        super.init(nibName: nil, bundle: nil)
        let icon = NSImageView(image: NSApp.applicationIconImage)
        let titleLabel = Self.makeLabel("Talkbot is ready", size: 18, weight: .semibold)
        let stopLabel = Self.makeLabel("Tap again when you're done", size: 13.5)
        let tapLabel = Self.makeLabel("Tap", size: 13.5)
        let suffixLabel = Self.makeLabel("to dictate", size: 13.5)
        for label in [tapLabel, shortcutLabel, suffixLabel] {
            instruction.addArrangedSubview(label)
            label.setAccessibilityElement(false)
        }
        instruction.orientation = .horizontal
        instruction.alignment = .firstBaseline
        instruction.spacing = 3.5
        instruction.setAccessibilityElement(true)
        instruction.setAccessibilityRole(.staticText)
        update(shortcut: shortcut)

        let stack = NSStackView(views: [icon, titleLabel, instruction, stopLabel])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.setCustomSpacing(4, after: titleLabel)
        stack.setCustomSpacing(4, after: instruction)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let size = NSSize(width: 232, height: 146)
        let view = NSView(frame: NSRect(origin: .zero, size: size))
        self.view = view
        preferredContentSize = size
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 43),
            icon.heightAnchor.constraint(equalToConstant: 43),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func update(shortcut: Shortcut) {
        shortcutLabel.stringValue = shortcut.isSoloOption ? "⌥ \(shortcut.label)" : shortcut.label
        instruction.setAccessibilityValue("Tap \(shortcut.label) to dictate")
    }

    private static func makeLabel(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        let system = NSFont.systemFont(ofSize: size, weight: weight)
        label.font = system.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? system
        label.textColor = .labelColor
        return label
    }
}
