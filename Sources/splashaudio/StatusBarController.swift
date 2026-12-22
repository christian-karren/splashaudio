import AppKit

enum AppState: Equatable {
    case loading(String)
    case modelFailed(String)
    case needsAccessibility
    case needsMicrophone
    case hotkeyUnavailable
    case idle
    case recording
    case transcribing
    case noSpeech
    case error(String)

    var title: String {
        switch self {
        case .loading(let label), .error(let label): return label
        case .modelFailed: return "Model setup failed — check your connection and retry"
        case .needsAccessibility: return "Needs Accessibility permission"
        case .needsMicrophone: return "Needs Microphone permission"
        case .hotkeyUnavailable: return "⌘⇧; is in use — change the other app’s shortcut, then reopen Splash Audio"
        case .idle: return "Ready — ⌘⇧; to dictate"
        case .recording: return "Recording — release or tap ⌘⇧; to stop"
        case .transcribing: return "Transcribing…"
        case .noSpeech: return "No speech detected — ⌘⇧; to try again"
        }
    }

    var modelFailureDetail: String? {
        guard case .modelFailed(let detail) = self else { return nil }
        return detail
    }

    var canStartRecording: Bool {
        switch self {
        case .idle, .noSpeech, .error: return true
        default: return false
        }
    }

    func resolvingSetup(accessibilityGranted: Bool, microphoneGranted: Bool, hotkeyRegistered: Bool) -> Self {
        guard canStartRecording else { return self }
        if !microphoneGranted { return .needsMicrophone }
        if !accessibilityGranted { return .needsAccessibility }
        if !hotkeyRegistered { return .hotkeyUnavailable }
        return self
    }
}

final class StatusBarController {
    var onQuit: (() -> Void)?
    var onShowSetup: (() -> Void)?
    var onOpenAccessibilitySettings: (() -> Void)?
    var onOpenMicrophoneSettings: (() -> Void)?
    var onRetryModel: (() -> Void)?

    private let item: NSStatusItem
    private let menu = NSMenu()
    private let statusMenuItem = NSMenuItem(title: "Starting…", action: nil, keyEquivalent: "")
    private let accessibilityMenuItem = NSMenuItem(
        title: "Open Accessibility Settings…",
        action: #selector(handleOpenAccessibility),
        keyEquivalent: ""
    )
    private let microphoneMenuItem = NSMenuItem(
        title: "Open Microphone Settings…",
        action: #selector(handleOpenMicrophone),
        keyEquivalent: ""
    )
    private let retryModelMenuItem = NSMenuItem(
        title: "Retry Model Setup",
        action: #selector(handleRetryModel),
        keyEquivalent: ""
    )

    init() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        configureMenu()
        setState(.loading("Starting…"))
    }

    func setState(_ state: AppState, showAccessibilitySettings: Bool = false, showMicrophoneSettings: Bool = false) {
        DispatchQueue.main.async { [self] in
            guard let button = item.button else { return }
            button.contentTintColor = nil
            accessibilityMenuItem.isHidden = !showAccessibilitySettings
            microphoneMenuItem.isHidden = !showMicrophoneSettings
            retryModelMenuItem.isHidden = state.modelFailureDetail == nil
            statusMenuItem.title = state.title

            switch state {
            case .loading:
                button.image = symbol("hourglass")
                button.image?.isTemplate = true
            case .modelFailed, .needsAccessibility, .needsMicrophone, .hotkeyUnavailable, .error:
                button.image = symbol("exclamationmark.triangle.fill")
                button.image?.isTemplate = false
                button.contentTintColor = .systemYellow
            case .idle, .noSpeech:
                button.image = symbol("waveform")
                button.image?.isTemplate = true
            case .recording:
                button.image = symbol("mic.fill")
                button.image?.isTemplate = false
                button.contentTintColor = .systemRed
            case .transcribing:
                button.image = symbol("waveform.badge.magnifyingglass")
                button.image?.isTemplate = true
            }
        }
    }

    private func configureMenu() {
        menu.addItem(statusMenuItem)
        menu.addItem(.separator())

        for actionItem in [microphoneMenuItem, accessibilityMenuItem, retryModelMenuItem] {
            actionItem.target = self
            actionItem.isHidden = true
            menu.addItem(actionItem)
        }

        let hotkeyHint = NSMenuItem(title: "Hotkey: ⌘⇧;", action: nil, keyEquivalent: "")
        hotkeyHint.isEnabled = false
        menu.addItem(hotkeyHint)

        menu.addItem(.separator())

        let setup = NSMenuItem(title: "Show Setup…", action: #selector(handleShowSetup), keyEquivalent: "")
        setup.target = self
        menu.addItem(setup)
        let quit = NSMenuItem(title: "Quit splashaudio", action: #selector(handleQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        item.menu = menu
    }

    private func symbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: name)
    }

    @objc private func handleQuit() {
        onQuit?()
    }

    @objc private func handleShowSetup() {
        onShowSetup?()
    }

    @objc private func handleOpenAccessibility() {
        onOpenAccessibilitySettings?()
    }

    @objc private func handleOpenMicrophone() {
        onOpenMicrophoneSettings?()
    }

    @objc private func handleRetryModel() {
        onRetryModel?()
    }
}
