import Cocoa
import ApplicationServices

/// Read / replace the currently-selected text in the focused UI element via AX.
/// Supports apps that implement standard text accessibility (most native +
/// many cross-platform editors). Electron / web inputs may silently fail.
enum SelectionService {

    enum Probe {
        case text(String)   // AX reports a non-empty selection
        case none           // AX works and reports no selection
        case secure         // a password field has focus
        case unknown        // AX can't tell (Electron, web views, terminals…)
    }

    static func probe() -> Probe {
        let system = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            system, kAXFocusedUIElementAttribute as CFString, &focusedRef
        ) == .success, let raw = focusedRef else { return .unknown }
        guard CFGetTypeID(raw) == AXUIElementGetTypeID() else { return .unknown }
        let element = raw as! AXUIElement

        var subroleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subroleRef) == .success,
           subroleRef as? String == kAXSecureTextFieldSubrole { return .secure }

        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element, kAXSelectedTextRangeAttribute as CFString, &rangeRef
        ) == .success, let rawRange = rangeRef,
            CFGetTypeID(rawRange) == AXValueGetTypeID() else { return .unknown }
        var range = CFRange(location: 0, length: 0)
        guard AXValueGetValue(rawRange as! AXValue, .cfRange, &range) else { return .unknown }
        if range.length == 0 { return .none }

        var textRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element, kAXSelectedTextAttribute as CFString, &textRef
        ) == .success, let text = textRef as? String, !text.isEmpty else { return .unknown }
        return .text(text)
    }

    static func currentSelection() -> String? {
        let system = AXUIElementCreateSystemWide()

        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            system, kAXFocusedUIElementAttribute as CFString, &focusedRef
        ) == .success, let raw = focusedRef else { return nil }
        guard CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let element = raw as! AXUIElement

        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element, kAXSelectedTextRangeAttribute as CFString, &rangeRef
        ) == .success, let rawRange = rangeRef,
            CFGetTypeID(rawRange) == AXValueGetTypeID() else { return nil }
        var range = CFRange(location: 0, length: 0)
        guard AXValueGetValue(rawRange as! AXValue, .cfRange, &range),
              range.length > 0 else { return nil }

        var textRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element, kAXSelectedTextAttribute as CFString, &textRef
        ) == .success, let text = textRef as? String, !text.isEmpty else { return nil }

        return text
    }

    /// Replace the current selection with `text`. Returns false if AX rejects.
    @discardableResult
    static func replaceSelection(with text: String) -> Bool {
        let system = AXUIElementCreateSystemWide()

        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            system, kAXFocusedUIElementAttribute as CFString, &focusedRef
        ) == .success, let raw = focusedRef else { return false }
        guard CFGetTypeID(raw) == AXUIElementGetTypeID() else { return false }
        let element = raw as! AXUIElement

        return AXUIElementSetAttributeValue(
            element, kAXSelectedTextAttribute as CFString, text as CFString
        ) == .success
    }
}
