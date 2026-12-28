import AppKit
import ApplicationServices

// Maps an accessibility window element to its window number. Private, but long stable
// and widely used by window switchers; fine for a personal tool.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

/// Small helpers over the accessibility API.
enum AX {
    static func windows(of app: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success else { return [] }
        return value as? [AXUIElement] ?? []
    }

    static func windowID(_ element: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        return _AXUIElementGetWindow(element, &id) == .success && id != 0 ? id : nil
    }

    static func bool(_ element: AXUIElement, _ attribute: String) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return false }
        return (value as? Bool) ?? false
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }
}

/// Brings one specific window to the front, jumping to its Space, un-minimising it or showing its
/// app if needed. Called off the main thread.
enum WindowActivator {
    static func activate(_ window: SwitcherWindow) {
        let running = NSRunningApplication(processIdentifier: window.pid)
        if window.place == .hidden || running?.isHidden == true { running?.unhide() }

        let app = AXUIElementCreateApplication(window.pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        // The accessibility API only sees windows on the current Space, so this finds nothing for
        // a window on another Space; Spaces.focus handles that one.
        let elements = AX.windows(of: app)
        let element = elements.first { AX.windowID($0) == window.id }
            ?? (window.place == .otherSpace ? nil : elements.first { AX.string($0, kAXTitleAttribute) == window.title })
        if let element, window.isMinimized || AX.bool(element, kAXMinimizedAttribute) {
            AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }

        let focused = Spaces.focus(window: window.id, pid: window.pid)
        if let element {
            AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        }
        if !focused {
            AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            running?.activate()
        }
    }
}
