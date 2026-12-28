import AppKit
import Carbon.HIToolbox

struct Shortcut: Equatable {
    let keyCode: UInt32
    /// Carbon modifier flags.
    let modifiers: UInt32
    let key: String

    static let standard = Shortcut(keyCode: UInt32(kVK_Option), modifiers: 0, key: "Option")
    private static let build20Default = Shortcut(
        keyCode: UInt32(kVK_ANSI_Semicolon), modifiers: UInt32(cmdKey | shiftKey), key: ";"
    )
    static var current: Shortcut { load(from: .standard) }

    var isSoloOption: Bool { self == .standard }

    var keycapLabels: [String] {
        let symbols = [(controlKey, "⌃"), (optionKey, "⌥"), (cmdKey, "⌘"), (shiftKey, "⇧")]
        return symbols.filter { modifiers & UInt32($0.0) != 0 }.map(\.1) + [key]
    }

    var label: String { keycapLabels.joined() }

    var flags: CGEventFlags {
        var flags = CGEventFlags()
        if modifiers & UInt32(cmdKey) != 0 { flags.insert(.maskCommand) }
        if modifiers & UInt32(shiftKey) != 0 { flags.insert(.maskShift) }
        if modifiers & UInt32(optionKey) != 0 { flags.insert(.maskAlternate) }
        if modifiers & UInt32(controlKey) != 0 { flags.insert(.maskControl) }
        return flags
    }

    init(keyCode: UInt32, modifiers: UInt32, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }

    /// Nil for keys that would swallow ordinary typing or app commands, including the ⌘V used to paste.
    init?(keyCode: UInt16, flags: NSEvent.ModifierFlags, characters: String?) {
        let functionKeys = [
            kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19,
        ]
        let names = [kVK_Space: "Space", kVK_Return: "Return", kVK_Tab: "Tab"]
        let code = Int(keyCode)
        let functionNumber = functionKeys.firstIndex(of: code).map { $0 + 1 }

        var modifiers = 0
        if flags.contains(.command) { modifiers |= cmdKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.control) { modifiers |= controlKey }

        let hasControlOrOption = modifiers & (controlKey | optionKey) != 0
        let hasCommandAndShift = modifiers & cmdKey != 0 && modifiers & shiftKey != 0
        guard code != kVK_Escape, functionNumber != nil || hasControlOrOption || hasCommandAndShift else { return nil }

        let key: String
        if let functionNumber {
            key = "F\(functionNumber)"
        } else if let name = names[code] {
            key = name
        } else if let characters, characters.count == 1, let scalar = characters.unicodeScalars.first,
                  scalar.value > 32, !(0xF700...0xF8FF).contains(scalar.value) {
            key = characters.uppercased()
        } else {
            return nil
        }
        self.init(keyCode: UInt32(keyCode), modifiers: UInt32(modifiers), key: key)
    }

    static func load(from defaults: UserDefaults) -> Shortcut {
        guard let key = defaults.string(forKey: "ShortcutKey"),
              let keyCode = defaults.object(forKey: "ShortcutKeyCode") as? Int,
              let modifiers = defaults.object(forKey: "ShortcutModifiers") as? Int,
              let keyCode = UInt32(exactly: keyCode),
              let modifiers = UInt32(exactly: modifiers) else { return standard }
        return Shortcut(keyCode: keyCode, modifiers: modifiers, key: key)
    }

    static func migrateBuild20Default(in defaults: UserDefaults = .standard) {
        guard defaults.integer(forKey: "ShortcutMigrationVersion") < 21 else { return }
        if load(from: defaults) == build20Default { standard.save(to: defaults) }
        defaults.set(21, forKey: "ShortcutMigrationVersion")
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(key, forKey: "ShortcutKey")
        defaults.set(Int(keyCode), forKey: "ShortcutKeyCode")
        defaults.set(Int(modifiers), forKey: "ShortcutModifiers")
    }
}
