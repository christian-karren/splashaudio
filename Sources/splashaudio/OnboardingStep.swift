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

enum OnboardingStep: Equatable {
    case microphone
    case microphoneOff(settingsOpened: Bool)
    case accessibility(settingsOpened: Bool)
    case ready

    init(microphone: AVAuthorizationStatus, accessibilityGranted: Bool, previous: Self? = nil) {
        switch microphone {
        case .notDetermined: self = .microphone
        case .authorized:
            self = accessibilityGranted ? .ready : .accessibility(settingsOpened: previous == .accessibility(settingsOpened: true))
        default:
            self = .microphoneOff(settingsOpened: previous == .microphoneOff(settingsOpened: true))
        }
    }

    var title: String {
        switch self {
        case .microphone: return "Allow Microphone"
        case .microphoneOff: return "Microphone is off"
        case .accessibility: return "Allow Accessibility"
        case .ready: return "Talkbot is ready"
        }
    }

    var firstLine: String? {
        switch self {
        case .microphone: return "So Talkbot can hear you"
        case .microphoneOff(let opened), .accessibility(let opened):
            return opened ? "Turn on Talkbot" : "Click here to open Settings"
        case .ready: return nil
        }
    }

    var secondLine: String? {
        switch self {
        case .microphone: return "Click Allow on the macOS prompt"
        case .microphoneOff, .accessibility: return nil
        case .ready: return "Tap again when you're done"
        }
    }

    var shimmers: Bool {
        self == .microphoneOff(settingsOpened: false) || self == .accessibility(settingsOpened: false)
    }

    var settingsURL: URL? {
        let pane: String
        switch self {
        case .microphoneOff: pane = "Privacy_Microphone"
        case .accessibility: pane = "Privacy_Accessibility"
        case .microphone, .ready: return nil
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")
    }

    func openingSettings(succeeded: Bool) -> Self {
        guard succeeded else { return self }
        switch self {
        case .microphoneOff: return .microphoneOff(settingsOpened: true)
        case .accessibility: return .accessibility(settingsOpened: true)
        case .microphone, .ready: return self
        }
    }
}
