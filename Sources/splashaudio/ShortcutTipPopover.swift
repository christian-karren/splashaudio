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
    private let instructionLabel = NSTextField(labelWithString: "")

    init(shortcut: Shortcut) {
        super.init(nibName: nil, bundle: nil)
        let icon = NSImageView(image: NSApp.applicationIconImage)
        let titleLabel = NSTextField(labelWithString: "Talkbot is ready")
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        instructionLabel.font = .systemFont(ofSize: 14)
        update(shortcut: shortcut)

        let stack = NSStackView(views: [icon, titleLabel, instructionLabel])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.setCustomSpacing(4, after: titleLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let size = NSSize(width: 216, height: 124)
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
        instructionLabel.stringValue = "Tap \(shortcut.label) to dictate"
    }
}
