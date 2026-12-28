import AppKit

enum DictationStart: Equatable {
    case available(pid_t)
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
    case needsInputMonitoring
    case hotkeyUnavailable
    case idle
    case recording
    case transcribing
    case noSpeech
    case error(String)

    var title: String {
        switch self {
        case .loading(let label), .error(let label): return label
        case .modelFailed: return "Couldn’t load the speech model"
        case .needsAccessibility: return "Needs Accessibility permission"
        case .needsMicrophone: return "Needs Microphone permission"
        case .needsInputMonitoring: return "Needs Input Monitoring permission to detect Option"
        case .hotkeyUnavailable: return "\(Shortcut.current.label) is in use — change shortcuts or free it in the other app."
        case .idle: return "Ready — \(Shortcut.current.label) to dictate"
        case .recording: return "Recording — tap \(Shortcut.current.label) to stop, Esc to cancel"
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
        microphoneGranted: Bool, accessibilityGranted: Bool, externalTarget: pid_t?
    ) -> DictationStart {
        let shown = presented(whileModelIs: modelState)
        let busy = self == .recording || self == .transcribing
        guard !busy, shown.acceptsDictation else { return .blocked(busy ? title : shown.title) }
        guard microphoneGranted else {
            return .blocked("Allow Microphone access in Talkbot Permissions to record.")
        }
        guard accessibilityGranted else {
            return .blocked("Allow Accessibility in Talkbot Permissions to dictate into other apps.")
        }
        guard let externalTarget else {
            return .blocked("Focus a text field in another app to dictate there.")
        }
        return .available(externalTarget)
    }

    var menuBarAppearance: MenuBarAppearance {
        switch self {
        case .loading: return .loading
        case .modelFailed, .needsAccessibility, .needsMicrophone, .needsInputMonitoring, .hotkeyUnavailable, .error: return .warning
        case .idle, .noSpeech: return .ready
        case .recording: return .recording
        case .transcribing: return .transcribing
        }
    }

    func resolvingAvailability(
        accessibilityGranted: Bool, microphoneGranted: Bool, inputMonitoringGranted: Bool = true, hotkeyRegistered: Bool
    ) -> Self {
        guard canStartRecording else { return self }
        if !microphoneGranted { return .needsMicrophone }
        if !accessibilityGranted { return .needsAccessibility }
        if !inputMonitoringGranted { return .needsInputMonitoring }
        if !hotkeyRegistered { return .hotkeyUnavailable }
        return self
    }
}

enum MenuBarAppearance {
    case ready, warning, loading, recording, transcribing
}

final class StatusBarController: NSObject, NSMenuDelegate {
    var onQuit: (() -> Void)?
    var onShowPermissions: (() -> Void)?
    var onInstall: (() -> Void)?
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
    private lazy var idleGlyph = Self.makeMascotGlyph(withSoundWave: false)
    private lazy var recordingGlyph = Self.makeMascotGlyph(withSoundWave: true)
    private let statusMenuItem = NSMenuItem(title: "Starting…", action: nil, keyEquivalent: "")
    private let permissionsMenuItem = NSMenuItem(
        title: "Permissions…", action: #selector(handleShowPermissions), keyEquivalent: ""
    )
    private let installMenuItem = NSMenuItem(
        title: "Install in Applications…", action: #selector(handleInstall), keyEquivalent: ""
    )
    private let fixShortcutMenuItem = NSMenuItem(
        title: "Fix Shortcut…", action: #selector(handleChangeShortcut), keyEquivalent: ""
    )
    private let modelDetailsMenuItem = NSMenuItem(
        title: "Error Details…", action: #selector(handleModelDetails), keyEquivalent: ""
    )
    private var modelFailureDetail: String?
    private let retryModelMenuItem = NSMenuItem(
        title: "Retry Model Load",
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

    init(showInstallInApplications: Bool = false) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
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
        installMenuItem.isHidden = !showInstallInApplications
        configureMenu()
        setState(.loading("Starting…"))
    }

    func setState(_ state: AppState, needsPermissions: Bool = false) {
        DispatchQueue.main.async { [self] in
            guard let button = item.button else { return }
            let appearance = state.menuBarAppearance
            hotkeyMenuItem.title = "Hotkey: \(Shortcut.current.label)"
            warningBadge.isHidden = appearance != .warning
            permissionsMenuItem.isHidden = !needsPermissions
            fixShortcutMenuItem.isHidden = state != .hotkeyUnavailable
            changeShortcutMenuItem.isHidden = state == .hotkeyUnavailable
            button.setAccessibilityLabel("Talkbot: \(state.title)")
            modelFailureDetail = state.modelFailureDetail
            modelDetailsMenuItem.isHidden = modelFailureDetail == nil
            retryModelMenuItem.isHidden = modelFailureDetail == nil
            statusMenuItem.title = state.title

            switch appearance {
            case .loading, .ready, .warning: button.image = idleGlyph
            case .recording, .transcribing: button.image = recordingGlyph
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
        for actionItem in [permissionsMenuItem, fixShortcutMenuItem] {
            actionItem.target = self
            actionItem.isHidden = true
            menu.addItem(actionItem)
        }
        menu.addItem(statusMenuItem)
        menu.addItem(.separator())

        for actionItem in [modelDetailsMenuItem, retryModelMenuItem] {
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
        installMenuItem.target = self
        menu.addItem(installMenuItem)
        menu.delegate = self

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit Talkbot", action: #selector(handleQuit), keyEquivalent: "q")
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

    private static func makeMascotGlyph(withSoundWave: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: withSoundWave ? 25 : 18, height: 18), flipped: true) { _ in
            NSColor.black.setFill()
            let side = NSBezierPath()
            side.move(to: NSPoint(x: 1, y: 2))
            side.line(to: NSPoint(x: 2.6, y: 1.3))
            side.line(to: NSPoint(x: 2.6, y: 2.5))
            side.line(to: NSPoint(x: 5.9, y: 1))
            side.line(to: NSPoint(x: 5.9, y: 17))
            side.line(to: NSPoint(x: 1, y: 15.1))
            side.close()
            side.fill()

            let face = NSBezierPath()
            face.windingRule = .evenOdd
            face.move(to: NSPoint(x: 6.85, y: 1))
            face.line(to: NSPoint(x: 15.9, y: 2.1))
            face.curve(to: NSPoint(x: 17, y: 3.2), controlPoint1: NSPoint(x: 16.6, y: 2.2),
                       controlPoint2: NSPoint(x: 17, y: 2.6))
            face.line(to: NSPoint(x: 17, y: 13.8))
            face.curve(to: NSPoint(x: 16.1, y: 14.8), controlPoint1: NSPoint(x: 17, y: 14.4),
                       controlPoint2: NSPoint(x: 16.6, y: 14.7))
            face.line(to: NSPoint(x: 6.85, y: 17))
            face.close()
            for x in [8.35, 12.9] {
                face.appendOval(in: NSRect(x: x, y: 4.5, width: 2.9, height: 3.65))
                face.move(to: NSPoint(x: x + 1.45, y: 4.95))
                face.curve(to: NSPoint(x: x + 1.45, y: 7.7),
                           controlPoint1: NSPoint(x: x + 0.07, y: 5.08),
                           controlPoint2: NSPoint(x: x + 0.07, y: 7.57))
                face.curve(to: NSPoint(x: x + 1.45, y: 4.95),
                           controlPoint1: NSPoint(x: x + 0.99, y: 7.04),
                           controlPoint2: NSPoint(x: x + 0.99, y: 5.61))
                face.close()
            }

            let mouth = NSBezierPath(roundedRect: NSRect(x: 8, y: 9.7, width: 7.9, height: 4.45),
                                     xRadius: 1.9, yRadius: 1.9)
            for x in [9.05, 11.2, 13.35] {
                mouth.appendOval(in: NSRect(x: x, y: 9.9, width: 1.4, height: 1.05))
                mouth.appendOval(in: NSRect(x: x + 0.35, y: 12.85, width: 1.4, height: 1.05))
            }
            mouth.transform(using: AffineTransform(m11: 1, m12: -0.15, m21: 0, m22: 1, tX: 0, tY: 1.8))
            face.append(mouth)
            face.fill()

            if withSoundWave {
                for (index, height) in [2.4, 4.4, 7.3, 3.3].enumerated() {
                    let bar = NSRect(x: 18.1 + Double(index) * 1.85, y: 9.1 - height / 2,
                                     width: 1.1, height: height)
                    NSBezierPath(roundedRect: bar, xRadius: 0.55, yRadius: 0.55).fill()
                }
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    @objc private func handleQuit() {
        onQuit?()
    }

    @objc private func handleShowPermissions() {
        onShowPermissions?()
    }

    @objc private func handleInstall() {
        onInstall?()
    }

    @objc private func handleModelDetails() {
        guard let modelFailureDetail else { return }
        let alert = NSAlert()
        alert.messageText = "Couldn’t load the speech model"
        alert.informativeText = modelFailureDetail
        NSApp.activate()
        alert.runModal()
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
