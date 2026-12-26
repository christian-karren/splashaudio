import AppKit

enum DictationDestination: Equatable {
    case setup
    case external(pid_t)
}

enum DictationStart: Equatable {
    case available(DictationDestination)
    case blocked(String)

    var canStart: Bool {
        if case .available = self { return true }
        return false
    }
}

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
        case .hotkeyUnavailable: return "\(Shortcut.current.label) is in use — free it in the other app, then click Try Again in Setup."
        case .idle: return "Ready — \(Shortcut.current.label) to dictate"
        case .recording: return "Recording — release or tap \(Shortcut.current.label) to stop, Esc to cancel"
        case .transcribing: return "Transcribing…"
        case .noSpeech: return "No speech detected — \(Shortcut.current.label) to try again"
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

    /// Recording is allowed while the model loads; the audio waits for it.
    var acceptsDictation: Bool {
        if case .loading = self { return true }
        return canStartRecording
    }

    /// The state to show, given the dictation state and how far the model has got.
    func presented(whileModelIs modelState: AppState?) -> AppState {
        self == .recording ? self : modelState ?? self
    }

    func dictationStart(
        modelState: AppState? = nil,
        setupIsKey: Bool, microphoneGranted: Bool, accessibilityGranted: Bool, externalTarget: pid_t?
    ) -> DictationStart {
        let shown = presented(whileModelIs: modelState)
        let busy = self == .recording || self == .transcribing
        guard !busy, shown.acceptsDictation else { return .blocked(busy ? title : shown.title) }
        guard microphoneGranted else {
            return .blocked("Allow Microphone access in Splash Audio Setup to record.")
        }
        if setupIsKey { return .available(.setup) }
        guard accessibilityGranted else {
            return .blocked("Allow Accessibility in Splash Audio Setup to dictate into other apps.")
        }
        guard let externalTarget else {
            return .blocked("Open Splash Audio Setup to practice, or focus another app to dictate there.")
        }
        return .available(.external(externalTarget))
    }

    func discardsOnSetupClose(destination: DictationDestination?) -> Bool {
        destination == .setup && (self == .recording || self == .transcribing)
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

final class StatusBarController: NSObject, NSMenuDelegate {
    var onQuit: (() -> Void)?
    var onShowSetup: (() -> Void)?
    var onOpenAccessibilitySettings: (() -> Void)?
    var onOpenMicrophoneSettings: (() -> Void)?
    var onRetryModel: (() -> Void)?
    var onCopyLastDictation: ((String) -> Void)?
    var onChangeShortcut: (() -> Void)?
    var onToggleLaunchAtLogin: (() -> Void)?
    var lastDictation: String? {
        didSet { copyLastMenuItem.isHidden = lastDictation == nil }
    }

    let item: NSStatusItem
    private let menu = NSMenu()
    private let warningBadge = WarningBadge()
    private var dictationNotice: NSPanel?
    private var hideDictationNotice: DispatchWorkItem?
    private lazy var splashGlyph = Self.makeSplashGlyph()
    private let statusMenuItem = NSMenuItem(title: "Starting…", action: nil, keyEquivalent: "")
    private let finishSetupMenuItem = NSMenuItem(
        title: "Finish Setup…", action: #selector(handleShowSetup), keyEquivalent: ""
    )
    private let showSetupMenuItem = NSMenuItem(
        title: "Show Setup…", action: #selector(handleShowSetup), keyEquivalent: ""
    )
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

    private let copyLastMenuItem = NSMenuItem(
        title: "Copy Last Dictation", action: #selector(handleCopyLast), keyEquivalent: ""
    )
    private let hotkeyMenuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let changeShortcutMenuItem = NSMenuItem(
        title: "Change Shortcut…", action: #selector(handleChangeShortcut), keyEquivalent: ""
    )
    private let chooseMicrophoneMenuItem = NSMenuItem(title: "Microphone", action: nil, keyEquivalent: "")
    private let launchAtLoginMenuItem = NSMenuItem(
        title: "Launch at Login", action: #selector(handleLaunchAtLogin), keyEquivalent: ""
    )

    override init() {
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
        super.init()
        configureMenu()
        setState(.loading("Starting…"))
    }

    func setState(_ state: AppState, showAccessibilitySettings: Bool = false, showMicrophoneSettings: Bool = false) {
        DispatchQueue.main.async { [self] in
            guard let button = item.button else { return }
            let appearance = state.menuBarAppearance
            hotkeyMenuItem.title = "Hotkey: \(Shortcut.current.label)"
            button.contentTintColor = appearance == .recording ? .systemRed : nil
            warningBadge.isHidden = appearance != .warning
            finishSetupMenuItem.isHidden = appearance != .warning
            finishSetupMenuItem.title = state == .hotkeyUnavailable ? "Fix Shortcut…" : "Finish Setup…"
            showSetupMenuItem.isHidden = appearance == .warning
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

    func showDictationNotice(_ text: String) {
        guard let screen = item.button?.window?.screen ?? NSScreen.main else { return }
        hideDictationNotice?.cancel()
        dictationNotice?.orderOut(nil)

        let label = NSTextField(wrappingLabelWithString: text)
        label.alignment = .center
        label.textColor = .white
        let width: CGFloat = 350
        let inset: CGFloat = 14
        let labelSize = label.sizeThatFits(NSSize(width: width - 2 * inset, height: .greatestFiniteMagnitude))
        let height = labelSize.height + 2 * inset
        let frame = NSRect(x: screen.visibleFrame.midX - width / 2,
                           y: screen.visibleFrame.maxY - height - 8, width: width, height: height)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
        background.material = .hudWindow
        background.state = .active
        background.appearance = NSAppearance(named: .vibrantDark)
        background.wantsLayer = true
        background.layer?.cornerRadius = 10
        label.frame = background.bounds.insetBy(dx: inset, dy: inset)
        background.addSubview(label)
        panel.contentView = background
        dictationNotice = panel
        panel.orderFrontRegardless()
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
            .announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue
        ])
        let hide = DispatchWorkItem { [weak panel] in panel?.orderOut(nil) }
        hideDictationNotice = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: hide)
    }

    private func configureMenu() {
        finishSetupMenuItem.target = self
        finishSetupMenuItem.isHidden = true
        menu.addItem(finishSetupMenuItem)
        menu.addItem(statusMenuItem)
        menu.addItem(.separator())

        for actionItem in [microphoneMenuItem, accessibilityMenuItem, retryModelMenuItem] {
            actionItem.target = self
            actionItem.isHidden = true
            menu.addItem(actionItem)
        }

        copyLastMenuItem.target = self
        copyLastMenuItem.isHidden = true
        menu.addItem(copyLastMenuItem)

        hotkeyMenuItem.title = "Hotkey: \(Shortcut.current.label)"
        hotkeyMenuItem.isEnabled = false
        menu.addItem(hotkeyMenuItem)
        changeShortcutMenuItem.target = self
        menu.addItem(changeShortcutMenuItem)

        chooseMicrophoneMenuItem.submenu = NSMenu()
        menu.addItem(chooseMicrophoneMenuItem)
        launchAtLoginMenuItem.target = self
        menu.addItem(launchAtLoginMenuItem)
        menu.delegate = self

        menu.addItem(.separator())

        showSetupMenuItem.target = self
        menu.addItem(showSetupMenuItem)
        let quit = NSMenuItem(title: "Quit Splash Audio", action: #selector(handleQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        item.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        updateMicrophoneMenu(available: Microphones.available(), selected: Microphones.selected())
        let status = LoginItem.status
        launchAtLoginMenuItem.state = status == .enabled ? .on : status == .requiresApproval ? .mixed : .off
    }

    func updateMicrophoneMenu(available: [Microphone], selected: Microphone?) {
        guard let submenu = chooseMicrophoneMenuItem.submenu else { return }
        submenu.removeAllItems()
        var choices: [Microphone?] = [nil] + available
        if let selected, !available.contains(where: { $0.uid == selected.uid }) {
            choices.append(selected)
        }
        for choice in choices {
            var title = choice?.name ?? "System Default"
            if let choice, !available.contains(where: { $0.uid == choice.uid }) { title += " (not connected)" }
            let menuItem = NSMenuItem(title: title, action: #selector(handleChooseMicrophone), keyEquivalent: "")
            menuItem.target = self
            menuItem.representedObject = choice
            menuItem.state = choice?.uid == selected?.uid ? .on : .off
            submenu.addItem(menuItem)
        }
    }

    @objc private func handleChooseMicrophone(_ sender: NSMenuItem) {
        Microphones.select(sender.representedObject as? Microphone)
    }

    @objc private func handleCopyLast() {
        if let lastDictation { onCopyLastDictation?(lastDictation) }
    }

    @objc private func handleChangeShortcut() {
        onChangeShortcut?()
    }

    @objc private func handleLaunchAtLogin() {
        onToggleLaunchAtLogin?()
    }

    private func symbol(_ name: String) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        image?.isTemplate = true
        return image
    }

    private static func makeSplashGlyph() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setFill()
            NSColor.black.setStroke()
            let mic = NSBezierPath(roundedRect: NSRect(x: 6.25, y: 7.5, width: 5.5, height: 9.5), xRadius: 2.75, yRadius: 2.75)
            mic.windingRule = .evenOdd
            for y in [10.0, 11.7, 13.4] {
                mic.appendRoundedRect(NSRect(x: 7.2, y: y, width: 3.6, height: 0.8), xRadius: 0.4, yRadius: 0.4)
            }
            mic.fill()

            let lines = NSBezierPath()
            lines.lineWidth = 1.25
            lines.lineCapStyle = .round
            lines.move(to: NSPoint(x: 4.25, y: 11))
            lines.line(to: NSPoint(x: 4.25, y: 9.5))
            lines.curve(to: NSPoint(x: 9, y: 5.25), controlPoint1: NSPoint(x: 4.25, y: 7), controlPoint2: NSPoint(x: 6.5, y: 5.25))
            lines.curve(to: NSPoint(x: 13.75, y: 9.5), controlPoint1: NSPoint(x: 11.5, y: 5.25), controlPoint2: NSPoint(x: 13.75, y: 7))
            lines.line(to: NSPoint(x: 13.75, y: 11))
            lines.move(to: NSPoint(x: 9, y: 5.25))
            lines.line(to: NSPoint(x: 9, y: 3.55))
            for offset in [0.0, -2.25] {
                lines.move(to: NSPoint(x: 1, y: 4.6 + offset))
                lines.curve(to: NSPoint(x: 8, y: 3.5 + offset), controlPoint1: NSPoint(x: 3.5, y: 6.3 + offset), controlPoint2: NSPoint(x: 5.3, y: 3 + offset))
                lines.curve(to: NSPoint(x: 17, y: 6 + offset), controlPoint1: NSPoint(x: 11.5, y: 3.6 + offset), controlPoint2: NSPoint(x: 14.1, y: 8.1 + offset))
            }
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
