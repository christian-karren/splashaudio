import AppKit
import AVFoundation

struct OnboardingProgress {
    enum ModelStep: Equatable {
        case loading(String)
        case failed(String)
        case complete

        init(state: AppState) {
            switch state {
            case .loading(let label): self = .loading(label)
            case .modelFailed(let detail): self = .failed(detail)
            default: self = .complete
            }
        }
    }

    let state: AppState
    var modelState: AppState?
    let microphoneStatus: AVAuthorizationStatus
    let accessibilityGranted: Bool
    let hotkeyRegistered: Bool
    let hasTriedDictation: Bool

    var microphoneGranted: Bool { microphoneStatus == .authorized }
    var model: ModelStep { ModelStep(state: modelState ?? state) }
    var canTryDictation: Bool {
        let busy = state == .recording || state == .transcribing
        return microphoneGranted && !busy && state.presented(whileModelIs: modelState).acceptsDictation
    }

    var trialComplete: Bool { hasTriedDictation }

    var trialDetail: String {
        guard hotkeyRegistered else {
            return AppState.hotkeyUnavailable.title + " You can still practice with Start Recording."
        }
        if !microphoneGranted {
            return "Grant Microphone access to try dictation here."
        }
        if case .loading = model {
            return "You can record now. Your words appear once the speech model is ready."
        }
        if model != .complete {
            return "Set up the speech model to try dictation here."
        }
        if hasTriedDictation {
            return "You’ve tried dictation. You can practice here again anytime."
        }
        return "Hold \(Shortcut.current.label) and speak, or click Start Recording. Your words appear here, not in another app."
    }
}

@MainActor
final class SetupWindowController: NSWindowController, NSWindowDelegate {
    var onOpenMicrophoneSettings: (() -> Void)?
    var onOpenAccessibilitySettings: (() -> Void)?
    var onResetAccessibility: (() -> Void)?
    var onRetryModel: (() -> Void)?
    var onRetryHotkey: (() -> Void)?
    var onTogglePractice: (() -> Void)?
    var onInstall: (() -> Void)?
    var onClose: (() -> Void)?

    private let microphone = OnboardingRow(number: 1, title: "Microphone")
    private let accessibility = OnboardingRow(number: 2, title: "Accessibility")
    private let model = OnboardingRow(number: 3, title: "Speech model")
    private let trial = OnboardingRow(number: 4, title: "Try dictation")
    private lazy var microphoneButton = NSButton(title: "Grant Microphone Access…", target: self, action: #selector(openMicrophoneSettings))
    private lazy var accessibilityButton = NSButton(title: "Open Accessibility Settings…", target: self, action: #selector(openAccessibilitySettings))
    private lazy var resetAccessibilityButton = NSButton(title: "Reset & Re-grant", target: self, action: #selector(resetAccessibility))
    private lazy var retryButton = NSButton(title: "Retry Model Setup", target: self, action: #selector(retryModel))
    private lazy var detailsButton = NSButton(title: "Error Details…", target: self, action: #selector(showError))
    private lazy var retryHotkeyButton = NSButton(title: "Try Again", target: self, action: #selector(retryHotkey))
    private lazy var practiceButton = NSButton(title: "Start Recording", target: self, action: #selector(togglePractice))
    private let transcriptArea = NSTextView.scrollableTextView()
    private var errorDetail: String?

    init(offersInstall: Bool) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 530, height: offersInstall ? 560 : 525),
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
        let description = NSTextField(wrappingLabelWithString: "Get ready to dictate from your Mac’s menu bar.")
        description.textColor = .secondaryLabelColor

        microphone.addButton(microphoneButton)
        accessibility.addButton(accessibilityButton)
        accessibility.addButton(resetAccessibilityButton)
        model.addButton(retryButton)
        model.addButton(detailsButton)
        trial.addButton(practiceButton)
        trial.addButton(retryHotkeyButton)
        transcriptArea.borderType = .bezelBorder
        transcriptArea.setAccessibilityLabel("Practice transcript")
        if let textView = transcriptArea.documentView as? NSTextView {
            textView.isEditable = false
            textView.font = .systemFont(ofSize: NSFont.systemFontSize)
            textView.setAccessibilityLabel("Practice transcript")
        }
        trial.addTranscriptArea(transcriptArea)
        retryButton.isHidden = true
        detailsButton.isHidden = true
        retryHotkeyButton.isHidden = true

        let installButton = NSButton(title: "Install in Applications…", target: self, action: #selector(install))
        let rows = [microphone, accessibility, model, trial]
        let stack = NSStackView(views: [title, description] + rows + (offersInstall ? [installButton] : []))
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        guard let content = window.contentView else { return }
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -20),
        ] + rows.map { $0.widthAnchor.constraint(equalTo: stack.widthAnchor) })
    }

    required init?(coder: NSCoder) { nil }

    func windowWillClose(_ notification: Notification) { onClose?() }

    func setProgress(
        _ progress: OnboardingProgress, practiceRecording: Bool,
        practiceTranscript: String?, practiceDetail: String?
    ) {
        microphone.update(complete: progress.microphoneGranted, detail: progress.microphoneGranted
            ? "Microphone access granted."
            : "Allow Splash Audio to listen when you dictate.")
        microphoneButton.title = progress.microphoneStatus == .notDetermined
            ? "Grant Microphone Access…" : "Open Microphone Settings…"
        microphoneButton.isHidden = progress.microphoneGranted

        accessibility.update(complete: progress.accessibilityGranted, detail: progress.accessibilityGranted
            ? "Accessibility access granted."
            : "Allow Splash Audio to insert your words into other apps. Turn it on in Settings, or use + to add it.")
        accessibilityButton.isHidden = progress.accessibilityGranted

        switch progress.model {
        case .loading(let label):
            model.update(complete: false, detail: label)
            errorDetail = nil
        case .failed(let detail):
            model.update(complete: false, detail: "Model setup failed. Open Error Details or retry.")
            errorDetail = detail
        case .complete:
            model.update(complete: true, detail: "The local speech model is ready.")
            errorDetail = nil
        }
        retryButton.isHidden = errorDetail == nil
        detailsButton.isHidden = errorDetail == nil

        trial.update(complete: progress.trialComplete, detail: practiceRecording
            ? "Recording — click Stop Recording, or release the shortcut if you’re holding it."
            : practiceDetail ?? progress.trialDetail)
        practiceButton.title = practiceRecording ? "Stop Recording" : "Start Recording"
        practiceButton.isEnabled = practiceRecording || progress.canTryDictation
        if let textView = transcriptArea.documentView as? NSTextView, textView.string != (practiceTranscript ?? "") {
            textView.string = practiceTranscript ?? ""
            textView.scrollToBeginningOfDocument(nil)
        }
        retryHotkeyButton.isHidden = progress.hotkeyRegistered
    }

    @objc private func openMicrophoneSettings() { onOpenMicrophoneSettings?() }
    @objc private func openAccessibilitySettings() { onOpenAccessibilitySettings?() }
    @objc private func resetAccessibility() { onResetAccessibility?() }
    @objc private func retryModel() { onRetryModel?() }
    @objc private func retryHotkey() { onRetryHotkey?() }
    @objc private func togglePractice() { onTogglePractice?() }
    @objc private func install() { onInstall?() }

    func setAccessibilityRecovery(canReset: Bool, isResetting: Bool) {
        resetAccessibilityButton.isHidden = !canReset
        resetAccessibilityButton.isEnabled = !isResetting
        if canReset {
            accessibility.update(complete: false,
                detail: "If Splash Audio is already on, macOS may be holding an old permission. Reset it, then turn Splash Audio on again.")
        }
    }

    @objc private func showError() {
        guard let window, let errorDetail else { return }
        let alert = NSAlert()
        alert.messageText = "Model setup failed"
        alert.informativeText = errorDetail
        alert.beginSheetModal(for: window)
    }
}

@MainActor
private final class OnboardingRow: NSStackView {
    private let number: Int
    private let marker = NSImageView()
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let buttons = NSStackView()
    private let content = NSStackView()

    init(number: Int, title: String) {
        self.number = number
        super.init(frame: .zero)
        orientation = .horizontal
        alignment = .top
        spacing = 10
        marker.symbolConfiguration = .init(pointSize: 16, weight: .medium)
        marker.widthAnchor.constraint(equalToConstant: 21).isActive = true
        marker.heightAnchor.constraint(equalToConstant: 20).isActive = true
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        detail.textColor = .secondaryLabelColor
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        buttons.spacing = 8

        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 4
        let views: [NSView] = [heading, detail, buttons]
        for view in views { content.addArrangedSubview(view) }
        addArrangedSubview(marker)
        addArrangedSubview(content)
        detail.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        update(complete: false, detail: "")
    }

    required init?(coder: NSCoder) { nil }

    func addButton(_ button: NSButton) {
        buttons.addArrangedSubview(button)
    }

    func addTranscriptArea(_ area: NSScrollView) {
        content.addArrangedSubview(area)
        NSLayoutConstraint.activate([
            area.widthAnchor.constraint(equalTo: content.widthAnchor),
            area.heightAnchor.constraint(equalToConstant: 65),
        ])
    }

    func update(complete: Bool, detail text: String) {
        marker.image = NSImage(
            systemSymbolName: complete ? "checkmark.circle.fill" : "\(number).circle",
            accessibilityDescription: complete ? "Complete" : "Step \(number)"
        )
        marker.contentTintColor = complete ? .systemGreen : .secondaryLabelColor
        detail.stringValue = text
    }
}
