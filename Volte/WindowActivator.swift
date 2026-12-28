import AppKit
import ApplicationServices

// Maps an accessibility window element to its window number. Private, but long stable
// and widely used by window switchers; fine for a personal tool.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

// Makes an accessibility element from a raw token. Private; used to reach windows on other Spaces,
// which an app's window list leaves out.
@_silgen_name("_AXUIElementCreateWithRemoteToken")
private func _AXUIElementCreateWithRemoteToken(_ token: CFData) -> Unmanaged<AXUIElement>?

/// Small helpers over the accessibility API.
enum AX {
    /// Finds a window's accessibility element even when it's on another Space, by trying the
    /// app's element IDs in turn. Slower than the window list, so only used when that misses.
    static func windowAnywhere(pid: pid_t, id: CGWindowID) -> AXUIElement? {
        scan(pid: pid, for: [id])[id]
    }

    /// Looks up several windows of one app at once, the same way. Stops once all are found.
    static func scan(pid: pid_t, for ids: Set<CGWindowID>, limit: UInt64 = 1500) -> [CGWindowID: AXUIElement] {
        var found: [CGWindowID: AXUIElement] = [:]
        var token = Data(count: 20)
        token.withUnsafeMutableBytes { raw in
            raw.storeBytes(of: pid, toByteOffset: 0, as: Int32.self)
            raw.storeBytes(of: Int32(0), toByteOffset: 4, as: Int32.self)
            raw.storeBytes(of: Int32(0x636f_636f), toByteOffset: 8, as: Int32.self)
        }
        for elementID: UInt64 in 0..<limit where found.count < ids.count {
            token.withUnsafeMutableBytes { $0.storeBytes(of: elementID, toByteOffset: 12, as: UInt64.self) }
            guard let element = _AXUIElementCreateWithRemoteToken(token as CFData)?.takeRetainedValue(),
                  string(element, kAXRoleAttribute) == kAXWindowRole,
                  let id = windowID(element), ids.contains(id), found[id] == nil else { continue }
            found[id] = element
        }
        return found
    }

    /// A real window a person would switch to, not a toolbar strip, tooltip or other helper.
    static func isSwitchable(_ element: AXUIElement) -> Bool {
        let subrole = string(element, kAXSubroleAttribute)
        return subrole == kAXStandardWindowSubrole || subrole == kAXDialogSubrole
    }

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
        // An app's window list only has windows on the current Space; reach the others directly.
        let elements = AX.windows(of: app)
        let element = elements.first { AX.windowID($0) == window.id }
            ?? AX.windowAnywhere(pid: window.pid, id: window.id)
            ?? elements.first { AX.string($0, kAXTitleAttribute) == window.title }
        if let element, window.isMinimized || AX.bool(element, kAXMinimizedAttribute) {
            AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        // Raising the window, then activating its app, takes the screen to the window's Space.
        if let element {
            AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        }
        // Makes this exact window key, for apps with several windows.
        Spaces.focus(window: window.id, pid: window.pid)
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        running?.activate()
    }
}
