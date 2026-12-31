import AppKit

@MainActor
final class ShortcutTipPopover: NSObject, NSPopoverDelegate {
    var onPermissionClick: (() -> Void)?

    private let popover = NSPopover()
    private lazy var content = TipContentController(shortcut: .current)
    private var clickMonitors: [Any] = []
    private var readyHidesOnDeactivate: Bool?
    private(set) var step: OnboardingStep?
    var isShown: Bool { popover.isShown }

    func show(anchoredTo button: NSStatusBarButton, step: OnboardingStep) -> Bool {
        guard isShown || button.window?.isVisible == true else { return false }
        if popover.contentViewController == nil {
            popover.delegate = self
            popover.contentViewController = content
            popover.contentSize = content.preferredContentSize
            content.onPermissionClick = { [weak self] in self?.onPermissionClick?() }
        }
        update(step: step)
        if !popover.isShown {
            content.update(shortcut: .current)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            updateWindowBehavior()
        }
        return popover.isShown
    }

    func closeReady() {
        if step == .ready { popover.close() }
    }

    func closePermissions() {
        if step != .ready { popover.close() }
    }

    func update(step: OnboardingStep) {
        guard self.step != step else { return }
        self.step = step
        popover.behavior = step == .ready ? .transient : .applicationDefined
        content.update(step: step)
        updateWindowBehavior()
    }

    func updateShortcut() {
        guard popover.isShown else { return }
        content.update(shortcut: .current)
    }

    func popoverDidClose(_ notification: Notification) {
        content.stopShimmer()
        step = nil
        removeOutsideClickMonitors()
    }

    private func updateWindowBehavior() {
        guard popover.isShown else { return }
        if step == .ready {
            if let window = content.view.window {
                if let readyHidesOnDeactivate { window.hidesOnDeactivate = readyHidesOnDeactivate }
                if window.firstResponder === content.view { window.makeFirstResponder(nil) }
            }
            if clickMonitors.isEmpty { monitorOutsideClicks() }
        } else {
            if let window = content.view.window {
                if readyHidesOnDeactivate == nil { readyHidesOnDeactivate = window.hidesOnDeactivate }
                window.hidesOnDeactivate = false
                window.makeFirstResponder(content.view)
            }
            removeOutsideClickMonitors()
        }
    }

    private func removeOutsideClickMonitors() {
        clickMonitors.forEach { NSEvent.removeMonitor($0) }
        clickMonitors.removeAll()
    }

    private func monitorOutsideClicks() {
        let mouseDown: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let local = NSEvent.addLocalMonitorForEvents(matching: mouseDown) { [weak self] event in
            if let self, event.window !== self.content.view.window { self.closeReady() }
            return event
        }
        let global = NSEvent.addGlobalMonitorForEvents(matching: mouseDown) { [weak self] _ in self?.closeReady() }
        clickMonitors = [local, global].compactMap { $0 }
    }
}

@MainActor
final class TipContentController: NSViewController {
    var onPermissionClick: (() -> Void)?

    private let instruction = NSStackView()
    private let shortcutLabel = TipContentController.makeLabel("", size: 13.5, weight: .medium)
    private let titleLabel = TipContentController.makeLabel("", size: 18, weight: .semibold)
    private let firstLine = ShimmeringText()
    private let secondLine = TipContentController.makeLabel("", size: 13.5)
    private let surface = TipContentView()

    init(shortcut: Shortcut) {
        super.init(nibName: nil, bundle: nil)
        let icon = NSImageView(image: NSApp.applicationIconImage)
        firstLine.font = Self.roundedFont(size: 13.5)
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

        let stack = NSStackView(views: [icon, titleLabel, instruction, firstLine, secondLine])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.setCustomSpacing(4, after: titleLabel)
        stack.setCustomSpacing(4, after: instruction)
        stack.setCustomSpacing(4, after: firstLine)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let size = NSSize(width: 232, height: 146)
        surface.frame = NSRect(origin: .zero, size: size)
        self.view = surface
        preferredContentSize = size
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 43),
            icon.heightAnchor.constraint(equalToConstant: 43),
        ])
        update(step: .ready)
    }

    required init?(coder: NSCoder) { nil }

    func update(shortcut: Shortcut) {
        shortcutLabel.stringValue = shortcut.isSoloOption ? "⌥ \(shortcut.label)" : shortcut.label
        instruction.setAccessibilityValue("Tap \(shortcut.label) to dictate")
    }

    func update(step: OnboardingStep) {
        titleLabel.stringValue = step.title
        instruction.isHidden = step != .ready
        firstLine.isHidden = step.firstLine == nil
        firstLine.update(text: step.firstLine ?? "", shimmers: step.shimmers)
        secondLine.isHidden = step.secondLine == nil
        secondLine.stringValue = step.secondLine ?? ""
        surface.onClick = step == .ready ? nil : { [weak self] in self?.onPermissionClick?() }
        surface.permissionLabel = [step.title, step.firstLine, step.secondLine].compactMap { $0 }.joined(separator: ". ")
        surface.settingsLink = step.settingsURL != nil
    }

    func stopShimmer() { firstLine.stop() }

    private static func makeLabel(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = roundedFont(size: size, weight: weight)
        label.textColor = .labelColor
        return label
    }

    private static func roundedFont(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let system = NSFont.systemFont(ofSize: size, weight: weight)
        return system.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? system
    }
}

@MainActor
private final class TipContentView: NSView {
    var onClick: (() -> Void)?
    var permissionLabel = ""
    var settingsLink = false {
        didSet { window?.invalidateCursorRects(for: self) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return onClick == nil ? hit : self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { onClick != nil }

    override var acceptsFirstResponder: Bool { onClick != nil }

    override func isAccessibilityElement() -> Bool { onClick != nil }

    override func accessibilityRole() -> NSAccessibility.Role? {
        onClick == nil ? super.accessibilityRole() : .button
    }

    override func accessibilityLabel() -> String? {
        onClick == nil ? super.accessibilityLabel() : permissionLabel
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onClick else { return false }
        onClick()
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard onClick != nil else { super.keyDown(with: event); return }
        switch event.charactersIgnoringModifiers {
        case "\r", "\u{3}", " ":
            if !event.isARepeat { _ = accessibilityPerformPress() }
        default:
            super.keyDown(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        if onClick == nil { super.mouseDown(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        if let onClick, bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() }
        else { super.mouseUp(with: event) }
    }

    override func resetCursorRects() {
        if settingsLink { addCursorRect(bounds, cursor: .pointingHand) }
    }
}
