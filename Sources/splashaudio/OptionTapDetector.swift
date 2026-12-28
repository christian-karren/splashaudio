import AppKit
import Carbon.HIToolbox
import IOKit.hidsystem

struct OptionTapDetector {
    static let eventTypes: [CGEventType] = [
        .flagsChanged, .keyDown, .keyUp, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
        .otherMouseDown, .otherMouseUp, .scrollWheel,
    ]
    private static let otherModifiers: CGEventFlags = [.maskCommand, .maskShift, .maskControl, .maskSecondaryFn]
    private static let bothOptionSides = UInt64(NX_DEVICELALTKEYMASK | NX_DEVICERALTKEYMASK)

    private var optionIsDown = false
    private var candidate: (keyCode: Int, startedAt: Double)?
    private var keysDown: Set<Int> = []
    private var buttonsDown: Set<Int> = []
    private let isKeyDown: (UInt16) -> Bool

    init(isKeyDown: @escaping (UInt16) -> Bool = { CGEventSource.keyState(.combinedSessionState, key: $0) }) {
        self.isKeyDown = isKeyDown
    }

    mutating func handle(_ event: CGEvent, type: CGEventType) -> Bool {
        let codeField = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp]
            .contains(type) ? CGEventField.mouseEventButtonNumber : .keyboardEventKeycode
        return handle(type, code: Int(event.getIntegerValueField(codeField)), flags: event.flags,
                      at: Double(event.timestamp) / 1_000_000_000)
    }

    mutating func handle(_ type: CGEventType, code: Int, flags: CGEventFlags, at time: Double) -> Bool {
        switch type {
        case .keyDown: keysDown.insert(code)
        case .keyUp: keysDown.remove(code)
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: buttonsDown.insert(code)
        case .leftMouseUp, .rightMouseUp, .otherMouseUp: buttonsDown.remove(code)
        case .scrollWheel: break
        case .flagsChanged:
            if code == kVK_Option || code == kVK_RightOption {
                return optionChanged(code: code, flags: flags, at: time)
            }
        default: return false
        }
        candidate = nil
        return false
    }

    private mutating func optionChanged(code: Int, flags: CGEventFlags, at time: Double) -> Bool {
        let hasOtherModifiers = !flags.intersection(Self.otherModifiers).isEmpty
        if flags.contains(.maskAlternate) {
            defer { optionIsDown = true }
            if !optionIsDown {
                keysDown = keysDown.filter { UInt16(exactly: $0).map(isKeyDown) ?? false }
            }
            if !optionIsDown, !hasOtherModifiers, keysDown.isEmpty, buttonsDown.isEmpty,
               flags.rawValue & Self.bothOptionSides != Self.bothOptionSides {
                candidate = (code, time)
            } else {
                candidate = nil
            }
            return false
        }

        defer {
            optionIsDown = false
            candidate = nil
        }
        guard let candidate, candidate.keyCode == code, !hasOtherModifiers else { return false }
        return time >= candidate.startedAt && time < candidate.startedAt + 0.35
    }
}
