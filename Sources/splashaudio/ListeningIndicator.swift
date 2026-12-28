import AppKit

/// A floating "Listening" pill that never takes focus from the app being dictated into.
@MainActor
final class ListeningIndicator {
    private(set) var panel: NSPanel?

    var isVisible: Bool { panel?.isVisible == true }

    func setVisible(_ visible: Bool) {
        guard visible != isVisible else { return }
        guard visible else {
            panel?.orderOut(nil)
            panel = nil
            return
        }
        guard let screen = NSScreen.main else { return }
        let text = "Listening — press Esc to cancel"
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 16, weight: .semibold)
        icon.contentTintColor = .systemRed
        let label = NSTextField(labelWithString: text)
        label.textColor = .white
        label.font = .systemFont(ofSize: 14, weight: .medium)
        let stack = NSStackView(views: [icon, label])
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)
        let size = stack.fittingSize

        let frame = NSRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.minY + 40,
                           width: size.width, height: size.height)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        background.material = .hudWindow
        background.state = .active
        background.appearance = NSAppearance(named: .vibrantDark)
        background.wantsLayer = true
        background.layer?.cornerRadius = size.height / 2
        stack.frame = background.bounds
        background.addSubview(stack)
        panel.contentView = background
        self.panel = panel
        panel.orderFrontRegardless()
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
            .announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue
        ])
    }
}
