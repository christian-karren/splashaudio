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
    private var isDown = false

    mutating func press(at time: Double, canStart: Bool) -> Action? {
        guard !isDown else { return nil }
        isDown = true
        switch mode {
        case .idle:
            guard canStart else { return .unavailable }
            mode = .held(since: time)
            return .start
        case .latched:
            mode = .idle
            return .stop
        case .held:
            return nil
        }
    }

    mutating func release(at time: Double) -> Action? {
        guard isDown else { return nil }
        isDown = false
        guard case .held(let start) = mode else { return nil }
        if time - start < 0.3 {
            mode = .latched
            return nil
        }
        mode = .idle
        return .stop
    }

    mutating func startedWithButton() {
        mode = .latched
    }

    mutating func recordingEnded() {
        mode = .idle
    }
}
