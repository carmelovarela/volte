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
    /// How long to wait for an app to answer before giving up on it. Busy apps must never hold up the switcher.
    static let timeout: Float = 0.15

    /// Finds a window's accessibility element even when it's on another Space, by trying the
    /// app's element IDs in turn. Slower than the window list, so only used when that misses.
    static func windowAnywhere(pid: pid_t, id: CGWindowID) -> AXUIElement? {
        scan(pid: pid, for: [id]).found[id]
    }

    /// Looks up several windows of one app at once, the same way. Stops once all are found.
    /// `answered` is false when the app never replied, so missing windows can't be judged.
    static func scan(pid: pid_t, for ids: Set<CGWindowID>, limit: UInt64 = 1500) -> (found: [CGWindowID: AXUIElement], answered: Bool) {
        var found: [CGWindowID: AXUIElement] = [:]
        var answered = false
        var token = Data(count: 20)
        token.withUnsafeMutableBytes { raw in
            raw.storeBytes(of: pid, toByteOffset: 0, as: Int32.self)
            raw.storeBytes(of: Int32(0), toByteOffset: 4, as: Int32.self)
            raw.storeBytes(of: Int32(0x636f_636f), toByteOffset: 8, as: Int32.self)
        }
        for elementID: UInt64 in 0..<limit where found.count < ids.count {
            token.withUnsafeMutableBytes { $0.storeBytes(of: elementID, toByteOffset: 12, as: UInt64.self) }
            guard let element = _AXUIElementCreateWithRemoteToken(token as CFData)?.takeRetainedValue() else { continue }
            AXUIElementSetMessagingTimeout(element, timeout)
            var role: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
            // The app stopped answering: give up rather than wait on every remaining ID.
            if result == .cannotComplete { break }
            if result == .success { answered = true }
            guard result == .success, role as? String == kAXWindowRole,
                  let id = windowID(element), ids.contains(id), found[id] == nil else { continue }
            found[id] = element
        }
        return (found, answered)
    }

    /// A real window a person would switch to, not a toolbar strip, tooltip or other helper.
    static func isSwitchable(_ element: AXUIElement) -> Bool {
        let subrole = string(element, kAXSubroleAttribute)
        return subrole == kAXStandardWindowSubrole || subrole == kAXDialogSubrole
    }

    static func windows(of app: AXUIElement) -> [AXUIElement] { windowsIfAnswered(of: app) ?? [] }

    /// The app's windows, or nil if it didn't answer in time.
    static func windowsIfAnswered(of app: AXUIElement) -> [AXUIElement]? {
        var value: CFTypeRef?
        switch AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) {
        case .success: return value as? [AXUIElement] ?? []
        case .cannotComplete: return nil
        default: return []
        }
    }

    static func frame(_ element: AXUIElement) -> CGRect {
        var position = CGPoint.zero, size = CGSize.zero
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &value) == .success, let value { AXValueGetValue(value as! AXValue, .cgPoint, &position) }
        if AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &value) == .success, let value { AXValueGetValue(value as! AXValue, .cgSize, &size) }
        return CGRect(origin: position, size: size)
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
        let t0 = Date()
        var marks: [String] = []
        func mark(_ name: String) { marks.append("\(name) \(Int(Date().timeIntervalSince(t0) * 1000))") }
        let running = NSRunningApplication(processIdentifier: window.pid)
        if window.place == .hidden || running?.isHidden == true { running?.unhide() }

        let app = AXUIElementCreateApplication(window.pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        // An app's window list only has windows on the current Space; reach the others directly.
        let elements = AX.windows(of: app)
        mark("list")
        let element = elements.first { AX.windowID($0) == window.id }
            ?? AX.windowAnywhere(pid: window.pid, id: window.id)
            ?? elements.first { AX.string($0, kAXTitleAttribute) == window.title }
        mark(element == nil ? "no element" : "element")
        if let element, window.isMinimized || AX.bool(element, kAXMinimizedAttribute) {
            AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        // Bring the app forward and make this exact window key first. Raising before this let Finder
        // accept the switch and then stay behind about one time in five.
        Spaces.focus(window: window.id, pid: window.pid)
        mark("focus")
        // Raising the window, then activating its app, takes the screen to the window's Space.
        if let element {
            AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        }
        mark("raise")
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        mark("frontmost")
        let activated = running?.activate() ?? false
        mark("activate")
        log.notice("switch to \(window.id, privacy: .public): \(marks.joined(separator: ", "), privacy: .public) ms, activate \(activated, privacy: .public)")

    }

    /// macOS sometimes accepts a switch and then leaves the old window in front (seen with Finder).
    /// Checks shortly after and switches again if the window didn't come forward, unless a newer
    /// switch has started since.
    static func confirm(_ window: SwitcherWindow, stillCurrent: () -> Bool) {
        for attempt in 1...2 {
            Thread.sleep(forTimeInterval: 0.12)
            guard stillCurrent() else { return }
            let front = frontWindowPID()
            if front == window.pid { return }
            log.notice("switch to \(window.id, privacy: .public) didn't stick (front is pid \(front ?? 0, privacy: .public)); trying again, \(attempt, privacy: .public)")
            let app = AXUIElementCreateApplication(window.pid)
            AXUIElementSetMessagingTimeout(app, AX.timeout)
            Spaces.focus(window: window.id, pid: window.pid)
            if let element = AX.windows(of: app).first(where: { AX.windowID($0) == window.id }) {
                AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
                AXUIElementPerformAction(element, kAXRaiseAction as CFString)
            }
            AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            _ = NSRunningApplication(processIdentifier: window.pid)?.activate()
        }
        if stillCurrent(), frontWindowPID() != window.pid { log.notice("switch to \(window.id, privacy: .public) still not in front after retries") }
    }

    /// The app that owns the frontmost normal window on screen.
    private static func frontWindowPID() -> pid_t? {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return info.first { ($0[kCGWindowLayer as String] as? Int) == 0 && ($0[kCGWindowOwnerPID as String] as? pid_t) != ownPID }
            .flatMap { $0[kCGWindowOwnerPID as String] as? pid_t }
    }
}
