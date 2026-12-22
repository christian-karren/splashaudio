import AppKit

@MainActor
final class SetupWindowController: NSWindowController, NSWindowDelegate {
    var onOpenMicrophoneSettings: (() -> Void)?
    var onOpenAccessibilitySettings: (() -> Void)?
    var onRetryModel: (() -> Void)?
    var onInstall: (() -> Void)?
    var onClose: (() -> Void)?

    private let status = NSTextField(wrappingLabelWithString: "Starting…")
    private let permissions = NSTextField(labelWithString: "")
    private let shortcut = NSTextField(wrappingLabelWithString: "")
    private lazy var retryButton = NSButton(title: "Retry Model Setup", target: self, action: #selector(retryModel))
    private lazy var detailsButton = NSButton(title: "Error Details…", target: self, action: #selector(showError))
    private var errorDetail: String?

    init(offersInstall: Bool) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: offersInstall ? 286 : 250),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)
        window.title = "Splash Audio Setup"
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.center()

        let title = NSTextField(labelWithString: "Welcome to Splash Audio")
        title.font = .systemFont(ofSize: 20, weight: .semibold)
        let description = NSTextField(wrappingLabelWithString:
            "Splash Audio lives in the menu bar. You can close this window and reopen the app to see setup again."
        )
        status.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)

        let microphone = NSButton(title: "Open Microphone Settings…", target: self, action: #selector(openMicrophoneSettings))
        let accessibility = NSButton(title: "Open Accessibility Settings…", target: self, action: #selector(openAccessibilitySettings))
        let settings = NSStackView(views: [microphone, accessibility])
        settings.spacing = 8

        let installButton = NSButton(title: "Install in Applications…", target: self, action: #selector(install))
        let actions = NSStackView(views: offersInstall ? [installButton, retryButton, detailsButton] : [retryButton, detailsButton])
        actions.spacing = 8
        let stack = NSStackView(views: [title, description, status, permissions, settings, shortcut, actions])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        retryButton.isHidden = true
        detailsButton.isHidden = true

        guard let content = window.contentView else { return }
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -20),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func windowWillClose(_ notification: Notification) { onClose?() }

    func setState(_ state: AppState, accessibilityGranted: Bool, microphoneGranted: Bool, hotkeyRegistered: Bool) {
        status.stringValue = state.title
        permissions.stringValue = "Microphone: \(microphoneGranted ? "Allowed" : "Needed")    Accessibility: \(accessibilityGranted ? "Allowed" : "Needed")"
        shortcut.stringValue = hotkeyRegistered
            ? "In another app’s text field, hold ⌘⇧; to dictate or tap it for hands-free recording."
            : "Shortcut ⌘⇧; is unavailable. Change the other app’s shortcut, then reopen Splash Audio."
        errorDetail = state.modelFailureDetail
        retryButton.isHidden = errorDetail == nil
        detailsButton.isHidden = errorDetail == nil
    }

    @objc private func openMicrophoneSettings() { onOpenMicrophoneSettings?() }
    @objc private func openAccessibilitySettings() { onOpenAccessibilitySettings?() }
    @objc private func retryModel() { onRetryModel?() }
    @objc private func install() { onInstall?() }

    @objc private func showError() {
        guard let window, let errorDetail else { return }
        let alert = NSAlert()
        alert.messageText = "Model setup failed"
        alert.informativeText = errorDetail
        alert.beginSheetModal(for: window)
    }
}
