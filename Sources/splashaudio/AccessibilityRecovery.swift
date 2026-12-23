import Foundation

struct AccessibilityRecovery {
    private var settingsOpenedAt: Date?
    private var didRecheck = false
    var hasOpenedSettings: Bool { settingsOpenedAt != nil }

    mutating func openedSettings(at now: Date = .now) {
        if settingsOpenedAt == nil { settingsOpenedAt = now }
    }

    mutating func rechecked() {
        didRecheck = true
    }

    mutating func clear() {
        self = Self()
    }

    func canReset(at now: Date = .now) -> Bool {
        guard let settingsOpenedAt else { return false }
        return didRecheck || now.timeIntervalSince(settingsOpenedAt) >= 10
    }
}
