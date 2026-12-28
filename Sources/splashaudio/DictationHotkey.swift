struct DictationHotkey {
    enum Action: Equatable {
        case start
        case stop
        case unavailable
    }

    private enum Mode {
        case idle
        case held(since: Double)
        case latched
    }

    private var mode = Mode.idle
    private var downSince: Double?
    var holdToTalkEnabled: Bool

    init(holdToTalkEnabled: Bool = false) {
        self.holdToTalkEnabled = holdToTalkEnabled
    }

    mutating func press(at time: Double, canStart: Bool) -> Action? {
        guard downSince == nil else { return nil }
        downSince = time
        switch mode {
        case .idle:
            guard canStart else { return .unavailable }
            mode = holdToTalkEnabled ? .held(since: time) : .latched
            return .start
        case .latched:
            mode = .idle
            return .stop
        case .held:
            return nil
        }
    }

    mutating func release(at time: Double) -> Action? {
        guard let downSince, time >= downSince else { return nil }
        self.downSince = nil
        guard case .held(let start) = mode else { return nil }
        if time - start < 0.3 {
            mode = .latched
            return nil
        }
        mode = .idle
        return .stop
    }

    mutating func recoverMissingRelease(at time: Double, shortcutIsDown: Bool) {
        if case .held = mode { return }
        guard let downSince, !shortcutIsDown, time - downSince >= 0.3 else { return }
        self.downSince = nil
    }

    mutating func recordingEnded() {
        mode = .idle
    }
}
