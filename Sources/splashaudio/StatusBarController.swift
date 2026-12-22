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
        case .modelFailed: return "Model setup failed — see Error Details and retry"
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

    var menuBarAppearance: MenuBarAppearance {
        switch self {
        case .loading: return .loading
        case .modelFailed, .needsAccessibility, .needsMicrophone, .hotkeyUnavailable, .error: return .warning
        case .idle, .noSpeech: return .ready
        case .recording: return .recording
        case .transcribing: return .transcribing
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

enum MenuBarAppearance {
    case ready, warning, loading, recording, transcribing
}

final class StatusBarController {
    var onQuit: (() -> Void)?
    var onShowSetup: (() -> Void)?
    var onOpenAccessibilitySettings: (() -> Void)?
    var onOpenMicrophoneSettings: (() -> Void)?
    var onRetryModel: (() -> Void)?

    private let item: NSStatusItem
    private let menu = NSMenu()
    private let warningBadge = WarningBadge()
    private lazy var splashGlyph = Self.makeSplashGlyph()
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
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            warningBadge.isHidden = true
            warningBadge.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(warningBadge)
            NSLayoutConstraint.activate([
                warningBadge.centerXAnchor.constraint(equalTo: button.centerXAnchor, constant: 8),
                warningBadge.centerYAnchor.constraint(equalTo: button.centerYAnchor, constant: button.isFlipped ? -6 : 6),
                warningBadge.widthAnchor.constraint(equalToConstant: 7),
                warningBadge.heightAnchor.constraint(equalToConstant: 7),
            ])
        }
        configureMenu()
        setState(.loading("Starting…"))
    }

    func setState(_ state: AppState, showAccessibilitySettings: Bool = false, showMicrophoneSettings: Bool = false) {
        DispatchQueue.main.async { [self] in
            guard let button = item.button else { return }
            let appearance = state.menuBarAppearance
            button.contentTintColor = appearance == .recording ? .systemRed : nil
            warningBadge.isHidden = appearance != .warning
            item.menu = appearance == .warning ? nil : menu
            button.target = self
            button.action = appearance == .warning ? #selector(handleWarningClick) : nil
            button.sendAction(on: appearance == .warning ? [.leftMouseUp, .rightMouseUp] : [.leftMouseUp])
            button.setAccessibilityLabel("Splash Audio: \(state.title)")
            accessibilityMenuItem.isHidden = !showAccessibilitySettings
            microphoneMenuItem.isHidden = !showMicrophoneSettings
            retryModelMenuItem.isHidden = state.modelFailureDetail == nil
            statusMenuItem.title = state.title

            switch appearance {
            case .loading: button.image = symbol("hourglass")
            case .ready, .warning: button.image = splashGlyph
            case .recording:
                button.image = symbol("mic.fill")
            case .transcribing: button.image = symbol("waveform.badge.magnifyingglass")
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
        let quit = NSMenuItem(title: "Quit Splash Audio", action: #selector(handleQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        item.menu = menu
    }

    private func symbol(_ name: String) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        image?.isTemplate = true
        return image
    }

    private static func makeSplashGlyph() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            let mic = NSBezierPath(roundedRect: NSRect(x: 6.5, y: 7.75, width: 5, height: 8.5), xRadius: 2.5, yRadius: 2.5)
            mic.lineWidth = 1.4
            mic.stroke()

            let lines = NSBezierPath()
            lines.lineWidth = 1.4
            lines.lineCapStyle = .round
            lines.move(to: NSPoint(x: 4.25, y: 10))
            lines.line(to: NSPoint(x: 4.25, y: 9.5))
            lines.curve(to: NSPoint(x: 9, y: 5.25), controlPoint1: NSPoint(x: 4.25, y: 7), controlPoint2: NSPoint(x: 6.5, y: 5.25))
            lines.curve(to: NSPoint(x: 13.75, y: 9.5), controlPoint1: NSPoint(x: 11.5, y: 5.25), controlPoint2: NSPoint(x: 13.75, y: 7))
            lines.line(to: NSPoint(x: 13.75, y: 10))
            lines.move(to: NSPoint(x: 9, y: 5.25))
            lines.line(to: NSPoint(x: 9, y: 2))
            lines.move(to: NSPoint(x: 6, y: 2))
            lines.line(to: NSPoint(x: 12, y: 2))
            lines.move(to: NSPoint(x: 1.25, y: 4))
            lines.curve(to: NSPoint(x: 4.6, y: 5.7), controlPoint1: NSPoint(x: 2.3, y: 4), controlPoint2: NSPoint(x: 3.5, y: 5.7))
            lines.move(to: NSPoint(x: 13.4, y: 5.7))
            lines.curve(to: NSPoint(x: 16.75, y: 7.4), controlPoint1: NSPoint(x: 14.5, y: 5.7), controlPoint2: NSPoint(x: 15.7, y: 7.4))
            lines.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }

    @objc private func handleQuit() {
        onQuit?()
    }

    @objc private func handleShowSetup() {
        onShowSetup?()
    }

    @objc private func handleWarningClick() {
        if NSApp.currentEvent?.type == .rightMouseUp, let button = item.button {
            let y = button.isFlipped ? button.bounds.maxY : button.bounds.minY
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: y), in: button)
        } else {
            handleShowSetup()
        }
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

private final class WarningBadge: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        NSBezierPath(ovalIn: bounds).fill()
        NSColor.systemYellow.setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()
    }
}
