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
    var onCancel: (@MainActor () -> Void)?
    var shortcut = Shortcut.current

    private var hotKeyRef: EventHotKeyRef?
    private var cancelKeyRefs: [EventHotKeyRef] = []
    private var handlerRef: EventHandlerRef?

    func checkForMissingRelease(_ check: (Double, Bool) -> Void) {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let isDown = flags.contains(shortcut.flags)
            && CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(shortcut.keyCode))
        check(GetCurrentEventTime(), isDown)
    }

    func register(reportFailure: Bool) -> Bool {
        guard installHandler(reportFailure: reportFailure) else { return false }
        let keyID = EventHotKeyID(signature: fourCharCode("SPLA"), id: 1)
        // The default is Cmd+Shift+; — Cmd+Option+Space is reserved by Spotlight on macOS and
        // gets intercepted by the OS before reaching our handler.
        let registerStatus = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            keyID,
            GetApplicationEventTarget(),
            UInt32(kEventHotKeyExclusive),
            &hotKeyRef
        )
        guard registerStatus == noErr else {
            if reportFailure { NSLog("splashaudio: failed to register hotkey (status \(registerStatus))") }
            return false
        }
        NSLog("splashaudio: hotkey \(shortcut.label) registered")
        return true
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
    }

    /// Esc is only taken from other apps while recording. The shortcut's modifiers may still be held.
    func setCancelKeyEnabled(_ enabled: Bool) {
        cancelKeyRefs.forEach { UnregisterEventHotKey($0) }
        cancelKeyRefs = []
        guard enabled else { return }
        for modifiers in Set([0, shortcut.modifiers]) {
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                UInt32(kVK_Escape), modifiers, EventHotKeyID(signature: fourCharCode("SPLA"), id: 2),
                GetApplicationEventTarget(), 0, &ref
            )
            if status == noErr, let ref {
                cancelKeyRefs.append(ref)
            } else {
                NSLog("splashaudio: couldn't register Esc (status \(status))")
            }
        }
    }

    private func installHandler(reportFailure: Bool) -> Bool {
        guard handlerRef == nil else { return true }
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
                ) == noErr, eventID.signature == fourCharCode("SPLA"), eventID.id == 1 || eventID.id == 2 else {
                    return OSStatus(eventNotHandledErr)
                }
                let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                let time = GetEventTime(event)
                let kind = GetEventKind(event)
                guard kind == OSType(kEventHotKeyPressed) || kind == OSType(kEventHotKeyReleased) else {
                    return OSStatus(eventNotHandledErr)
                }
                let isCancel = eventID.id == 2
                DispatchQueue.main.async {
                    if isCancel {
                        if kind == OSType(kEventHotKeyPressed) { manager.onCancel?() }
                    } else if kind == OSType(kEventHotKeyPressed) {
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
            if reportFailure { NSLog("splashaudio: failed to install hotkey handler (status \(handlerStatus))") }
            return false
        }
        return true
    }

    deinit {
        unregister()
        setCancelKeyEnabled(false)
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
