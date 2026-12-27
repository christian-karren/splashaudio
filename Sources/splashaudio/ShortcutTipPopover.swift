import AppKit

@MainActor
final class ShortcutTipPopover: NSObject, NSPopoverDelegate {
    private let popover = NSPopover()
    private let size = NSSize(width: 292, height: 177)
    private var clickMonitors: [Any] = []

    func show(anchoredTo button: NSStatusBarButton) -> Bool {
        guard let window = button.window, window.isVisible else { return false }
        if popover.isShown { return true }
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = makeContent()
        popover.contentSize = size
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if popover.isShown { monitorOutsideClicks() }
        return popover.isShown
    }

    func close() { popover.close() }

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

    private func makeContent() -> NSViewController {
        let icon = NSImageView(image: NSApp.applicationIconImage)
        let title = NSTextField(labelWithString: "Talkbot is ready")
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        let shortcut = Shortcut.current.label
        let tip = NSTextField(wrappingLabelWithString: "Hold \(shortcut) to dictate, or tap \(shortcut) for hands-free.")
        tip.alignment = .center
        tip.textColor = .secondaryLabelColor
        let done = NSButton(title: "Got it", target: self, action: #selector(dismiss))
        done.keyEquivalent = "\r"
        let stack = NSStackView(views: [icon, title, tip, done])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 7
        stack.setCustomSpacing(12, after: tip)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let controller = NSViewController()
        let view = NSView(frame: NSRect(origin: .zero, size: size))
        controller.view = view
        controller.preferredContentSize = size
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 19),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -19),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            view.widthAnchor.constraint(equalToConstant: size.width),
            view.heightAnchor.constraint(equalToConstant: size.height),
            icon.widthAnchor.constraint(equalToConstant: 43),
            icon.heightAnchor.constraint(equalToConstant: 43),
            tip.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        return controller
    }

    @objc private func dismiss() { popover.performClose(nil) }
}
