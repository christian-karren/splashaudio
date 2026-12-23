import AppKit
import Carbon.HIToolbox

struct HotkeyRegistration {
    private(set) var isRegistered = false

    mutating func attempt(_ register: () -> Bool) -> Bool {
        guard !isRegistered, register() else { return false }
        isRegistered = true
        return true
    }
}

final class HotkeyManager {
    var onPress: (@MainActor (Double) -> Void)?
    var onRelease: (@MainActor (Double) -> Void)?

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    func checkForMissingRelease(_ check: (Double, Bool) -> Void) {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let isDown = flags.contains([.maskCommand, .maskShift])
            && CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_ANSI_Semicolon))
        check(GetCurrentEventTime(), isDown)
    }

    func register(reportFailure: Bool) -> Bool {
        let keyID = EventHotKeyID(signature: fourCharCode("SPLA"), id: 1)
        // Cmd+Shift+; — Cmd+Option+Space is reserved by Spotlight on macOS and
        // gets intercepted by the OS before reaching our handler.
        let modifiers: UInt32 = UInt32(cmdKey | shiftKey)
        let keyCode: UInt32 = UInt32(kVK_ANSI_Semicolon)

        let registerStatus = RegisterEventHotKey(
            keyCode,
            modifiers,
            keyID,
            GetApplicationEventTarget(),
            UInt32(kEventHotKeyExclusive),
            &hotKeyRef
        )
        guard registerStatus == noErr else {
            if reportFailure { NSLog("splashaudio: failed to register hotkey (status \(registerStatus))") }
            return false
        }
        let eventSpecs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: OSType(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: OSType(kEventHotKeyReleased)),
        ]

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var eventID = EventHotKeyID()
                guard GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &eventID
                ) == noErr, eventID.signature == fourCharCode("SPLA"), eventID.id == 1 else {
                    return OSStatus(eventNotHandledErr)
                }
                let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                let time = GetEventTime(event)
                let kind = GetEventKind(event)
                guard kind == OSType(kEventHotKeyPressed) || kind == OSType(kEventHotKeyReleased) else {
                    return OSStatus(eventNotHandledErr)
                }
                DispatchQueue.main.async {
                    if kind == OSType(kEventHotKeyPressed) {
                        manager.onPress?(time)
                    } else {
                        manager.onRelease?(time)
                    }
                }
                return noErr
            },
            eventSpecs.count,
            eventSpecs,
            selfPtr,
            &handlerRef
        )
        guard handlerStatus == noErr else {
            if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
            hotKeyRef = nil
            if reportFailure { NSLog("splashaudio: failed to install hotkey handler (status \(handlerStatus))") }
            return false
        }
        NSLog("splashaudio: hotkey ⌘⇧; registered")
        return true
    }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}

private func fourCharCode(_ string: String) -> FourCharCode {
    var code: FourCharCode = 0
    for byte in string.utf8.prefix(4) {
        code = (code << 8) | FourCharCode(byte)
    }
    return code
}
