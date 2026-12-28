import ApplicationServices

/// What the paste target has focused. Apps report this unevenly, so only known cases count as
/// unable to take text.
struct FocusedElement {
    var role: String
    var isInWebContent = false
    var hasEditableAncestor = false
    var isValueSettable = false

    func cannotTakeText(in bundleID: String?) -> Bool {
        if hasEditableAncestor { return false }
        if bundleID == "com.apple.finder" {
            return !["AXTextField", "AXTextArea", "AXComboBox"].contains(role)
        }
        switch role {
        case "AXButton", "AXCheckBox", "AXRadioButton", "AXLink", "AXImage": return true
        // A rich editor in design mode can be a web area or group with a settable value.
        case "AXWebArea": return !isValueSettable
        case "AXGroup": return isInWebContent && !isValueSettable
        default: return false
        }
    }

    /// Chrome reports focus inside a page only after a client has asked for the app's role, and a
    /// freshly launched Safari only after one has asked for its focus. Asked in the background
    /// because a busy app can take the whole messaging timeout to answer.
    static func prepare(
        _ pid: pid_t,
        ask: @escaping @Sendable (String, pid_t) -> Void = { _ = value($0, of: application($1)) }
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            ask("AXRole", pid)
            ask("AXFocusedUIElement", pid)
            // A just-woken Safari is slow once more, so spend that here rather than before ⌘V.
            Thread.sleep(forTimeInterval: 0.1)
            ask("AXFocusedUIElement", pid)
        }
    }

    static func current(in pid: pid_t) -> FocusedElement? {
        guard let focused = element("AXFocusedUIElement", of: application(pid)),
              let role = value("AXRole", of: focused) as? String else { return nil }

        var settable: DarwinBoolean = false
        let settableResult = AXUIElementIsAttributeSettable(focused, "AXValue" as CFString, &settable)

        // Only a group's answer depends on where it sits.
        var ancestor = role == "AXGroup" ? element("AXParent", of: focused) : nil
        var isInWebContent = false
        for _ in 0..<50 {
            guard let current = ancestor, !isInWebContent else { break }
            isInWebContent = value("AXRole", of: current) as? String == "AXWebArea"
            ancestor = element("AXParent", of: current)
        }

        return FocusedElement(
            role: role,
            isInWebContent: isInWebContent,
            hasEditableAncestor: element("AXEditableAncestor", of: focused) != nil,
            isValueSettable: settableResult == .success && settable.boolValue
        )
    }

    private static func application(_ pid: pid_t) -> AXUIElement {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.25)
        return application
    }

    private static func value(_ attribute: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    private static func element(_ attribute: String, of element: AXUIElement) -> AXUIElement? {
        guard let value = value(attribute, of: element), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let result = value as! AXUIElement
        AXUIElementSetMessagingTimeout(result, 0.25)
        return result
    }
}
