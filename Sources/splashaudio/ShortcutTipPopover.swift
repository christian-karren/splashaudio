import AppKit

@MainActor
final class ShortcutTipPopover: NSObject, NSPopoverDelegate {
    private let popover = NSPopover()
    private var clickMonitors: [Any] = []

    func show(anchoredTo button: NSStatusBarButton, isModelReady: Bool) -> Bool {
        guard let window = button.window, window.isVisible else { return false }
        if popover.isShown {
            update(isModelReady: isModelReady)
            return true
        }
        popover.behavior = .transient
        popover.delegate = self
        let content = TipContentController(target: self, dismiss: #selector(dismiss))
        content.update(shortcut: .current, isModelReady: isModelReady)
        popover.contentViewController = content
        popover.contentSize = content.preferredContentSize
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if popover.isShown { monitorOutsideClicks() }
        return popover.isShown
    }

    func close() { popover.close() }

    func update(isModelReady: Bool) {
        guard popover.isShown, let content = popover.contentViewController as? TipContentController else { return }
        content.update(shortcut: .current, isModelReady: isModelReady)
        if popover.contentSize != content.preferredContentSize {
            popover.contentSize = content.preferredContentSize
        }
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

    @objc private func dismiss() { popover.performClose(nil) }
}

@MainActor
final class TipContentController: NSViewController {
    private static let width: CGFloat = 328
    private static let readyHeight: CGFloat = 220
    private static let preparingHeight: CGFloat = 258
    private let titleLabel = NSTextField(labelWithString: "")
    private let hold = NSStackView()
    private let tap = NSStackView()
    private let loadingNote = NSTextField(wrappingLabelWithString:
        "You can dictate now. Your words will appear once the speech model finishes loading.")
    private var displayedShortcut: Shortcut?
    private var heightConstraint: NSLayoutConstraint?

    init(target: AnyObject, dismiss: Selector) {
        super.init(nibName: nil, bundle: nil)
        let icon = NSImageView(image: NSApp.applicationIconImage)
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        loadingNote.alignment = .center
        loadingNote.textColor = .secondaryLabelColor
        let stop = NSTextField(labelWithString: "Tap again to stop.")
        stop.textColor = .secondaryLabelColor
        for row in [hold, tap] {
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 6
        }
        let done = NSButton(title: "Got it", target: target, action: dismiss)
        done.keyEquivalent = "\r"
        let stack = NSStackView(views: [icon, titleLabel, hold, tap, stop, loadingNote, done])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 7
        stack.setCustomSpacing(11, after: titleLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let view = NSView(frame: NSRect(x: 0, y: 0, width: Self.width, height: Self.readyHeight))
        self.view = view
        view.addSubview(stack)
        let height = view.heightAnchor.constraint(equalToConstant: Self.readyHeight)
        heightConstraint = height
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 19),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -19),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            view.widthAnchor.constraint(equalToConstant: Self.width),
            height,
            icon.widthAnchor.constraint(equalToConstant: 43),
            icon.heightAnchor.constraint(equalToConstant: 43),
            loadingNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func update(shortcut: Shortcut, isModelReady: Bool) {
        if displayedShortcut != shortcut {
            displayedShortcut = shortcut
            setRow(hold, verb: "Hold", shortcut: shortcut, instruction: "to dictate.")
            setRow(tap, verb: "Tap", shortcut: shortcut, instruction: "for hands-free.")
        }
        titleLabel.stringValue = isModelReady ? "Talkbot is ready" : "Preparing Talkbot…"
        loadingNote.isHidden = isModelReady
        let height = isModelReady ? Self.readyHeight : Self.preparingHeight
        heightConstraint?.constant = height
        preferredContentSize = NSSize(width: Self.width, height: height)
    }

    private func setRow(_ row: NSStackView, verb: String, shortcut: Shortcut, instruction: String) {
        row.views.forEach { row.removeView($0) }
        let keys = NSStackView(views: shortcut.keycapLabels.map(makeKeycap))
        keys.spacing = 3
        row.addArrangedSubview(NSTextField(labelWithString: verb))
        row.addArrangedSubview(keys)
        row.addArrangedSubview(NSTextField(labelWithString: instruction))
    }

    private func makeKeycap(_ key: String) -> NSView {
        let label = NSTextField(labelWithString: key)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        let cap = NSBox()
        cap.boxType = .custom
        cap.borderWidth = 1
        cap.borderColor = .separatorColor
        cap.fillColor = .quaternaryLabelColor.withAlphaComponent(0.08)
        cap.cornerRadius = 4
        cap.contentViewMargins = .zero
        cap.contentView?.addSubview(label)
        NSLayoutConstraint.activate([
            cap.heightAnchor.constraint(equalToConstant: 22),
            cap.widthAnchor.constraint(equalToConstant: max(23, ceil(label.intrinsicContentSize.width) + 10)),
            label.centerXAnchor.constraint(equalTo: cap.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: cap.centerYAnchor),
        ])
        return cap
    }
}
