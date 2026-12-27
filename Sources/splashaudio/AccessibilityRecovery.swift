import Foundation

struct AccessibilityRecovery {
    private var settingsOpenedAt: Date?
    private var returnedFromSettings = false

    mutating func openedSettings(at now: Date = .now) {
        if settingsOpenedAt == nil { settingsOpenedAt = now }
    }

    mutating func returnedToTalkbot() {
        if settingsOpenedAt != nil { returnedFromSettings = true }
    }

    mutating func clear() {
        self = Self()
    }

    func canReset(at now: Date = .now) -> Bool {
        guard let settingsOpenedAt else { return false }
        return returnedFromSettings || now.timeIntervalSince(settingsOpenedAt) >= 10
    }
}
