import AppKit
import AVFoundation

enum OnboardingPresentation: Equatable {
    case permissions
    case shortcutTip
    case none

    init(permissionsGranted: Bool, hasSeenTip: Bool, reopened: Bool = false) {
        if !permissionsGranted { self = .permissions }
        else if reopened || !hasSeenTip { self = .shortcutTip }
        else { self = .none }
    }
}

@MainActor
final class PermissionsWindowController: NSWindowController, NSWindowDelegate {
    var onGrantMicrophone: (() -> Void)?
    var onOpenAccessibility: (() -> Void)?
    var onGrantInputMonitoring: (() -> Void)?
    var onResetAccessibility: (() -> Void)?
    var onInstall: (() -> Void)?
    var onClose: (() -> Void)?

    private let microphone = PermissionRow(
        title: "Microphone", detail: "Hear your voice", symbol: "mic.fill"
    )
    private let accessibility = PermissionRow(
        title: "Accessibility", detail: "Type in other apps", symbol: "accessibility"
    )
    private let inputMonitoring = PermissionRow(
        title: "Input Monitoring", detail: "Detect solo Option taps", symbol: "keyboard"
    )
    private let stack = NSStackView()
    private lazy var reset = NSButton(title: "Reset & Re-grant", target: self, action: #selector(resetAccessibility))

    init(offersInstall: Bool) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 376, height: 280),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "Talkbot"
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.tabbingMode = .disallowed

        let icon = NSImageView(image: NSApp.applicationIconImage)
        let title = NSTextField(labelWithString: "Allow Talkbot access")
        title.font = .systemFont(ofSize: 21, weight: .semibold)
        let subtitle = NSTextField(labelWithString: "Allow Talkbot to dictate at your cursor.")
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = .secondaryLabelColor
        let header = NSStackView(views: [icon, title, subtitle])
        header.orientation = .vertical
        header.alignment = .centerX
        header.spacing = 4
        header.setCustomSpacing(10, after: icon)

        microphone.button.target = self
        microphone.button.action = #selector(grantMicrophone)
        microphone.button.setAccessibilityLabel("Grant Microphone access")
        accessibility.button.target = self
        accessibility.button.action = #selector(openAccessibility)
        accessibility.button.setAccessibilityLabel("Open Accessibility settings")
        inputMonitoring.button.target = self
        inputMonitoring.button.action = #selector(grantInputMonitoring)
        inputMonitoring.button.setAccessibilityLabel("Grant Input Monitoring access")
        let divider = NSBox()
        divider.boxType = .separator

        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.spacing = 12
        for view in [header, microphone, divider, accessibility, reset, inputMonitoring] { stack.addArrangedSubview(view) }
        if offersInstall {
            let install = NSButton(title: "Install in Applications…", target: self, action: #selector(installApp))
            install.bezelStyle = .inline
            stack.setCustomSpacing(18, after: accessibility)
            stack.addArrangedSubview(install)
        }
        stack.setCustomSpacing(20, after: header)
        reset.isHidden = true

        guard let content = window.contentView else { return }
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -22),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            icon.widthAnchor.constraint(equalToConstant: 58),
            icon.heightAnchor.constraint(equalToConstant: 58),
        ] + [header, microphone, divider, accessibility, inputMonitoring].map {
            $0.widthAnchor.constraint(equalTo: stack.widthAnchor)
        })
        update(microphoneStatus: .notDetermined, accessibilityGranted: false, canReset: false, isResetting: false)
        window.center()
    }

    required init?(coder: NSCoder) { nil }

    func update(
        microphoneStatus: AVAuthorizationStatus, accessibilityGranted: Bool, inputMonitoringGranted: Bool? = nil,
        canReset: Bool, isResetting: Bool
    ) {
        microphone.update(granted: microphoneStatus == .authorized,
                          action: microphoneStatus == .notDetermined ? "Grant Access…" : "Open Settings…")
        accessibility.update(granted: accessibilityGranted, action: "Open Settings…")
        inputMonitoring.isHidden = inputMonitoringGranted == nil
        inputMonitoring.update(granted: inputMonitoringGranted == true, action: "Open Settings…")
        reset.isHidden = accessibilityGranted || !canReset
        reset.isEnabled = !isResetting
        accessibility.button.isEnabled = !isResetting
        if let window {
            let height = stack.fittingSize.height + 36
            var frame = window.frame
            let targetHeight = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 376, height: height)).height
            frame.origin.y += frame.height - targetHeight
            frame.size.height = targetHeight
            if frame != window.frame { window.setFrame(frame, display: true) }
        }
    }

    func windowWillClose(_ notification: Notification) { onClose?() }

    @objc private func grantMicrophone() { onGrantMicrophone?() }
    @objc private func openAccessibility() { onOpenAccessibility?() }
    @objc private func grantInputMonitoring() { onGrantInputMonitoring?() }
    @objc private func resetAccessibility() { onResetAccessibility?() }
    @objc private func installApp() { onInstall?() }
}

@MainActor
private final class PermissionRow: NSStackView {
    let button = NSButton(title: "Open Settings…", target: nil, action: nil)
    private let grantedLabel = NSTextField(labelWithString: "Allowed")

    init(title: String, detail: String, symbol: String) {
        super.init(frame: .zero)
        orientation = .horizontal
        alignment = .centerY
        spacing = 11

        let symbolView = NSImageView()
        symbolView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 16, weight: .medium))
        symbolView.contentTintColor = .secondaryLabelColor
        symbolView.widthAnchor.constraint(equalToConstant: 23).isActive = true
        addArrangedSubview(symbolView)

        let name = NSTextField(labelWithString: title)
        name.font = .systemFont(ofSize: 13, weight: .semibold)
        let subtitle = NSTextField(labelWithString: detail)
        subtitle.font = .systemFont(ofSize: 11)
        subtitle.textColor = .secondaryLabelColor
        let labels = NSStackView(views: [name, subtitle])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        addArrangedSubview(labels)
        addArrangedSubview(NSView())

        grantedLabel.textColor = .systemGreen
        addArrangedSubview(grantedLabel)
        addArrangedSubview(button)
    }

    required init?(coder: NSCoder) { nil }

    func update(granted: Bool, action: String) {
        grantedLabel.isHidden = !granted
        button.isHidden = granted
        button.title = action
    }
}
