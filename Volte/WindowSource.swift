import AppKit
import ApplicationServices
import ScreenCaptureKit

/// One window the switcher can show.
struct SwitcherWindow: Identifiable {
    let id: CGWindowID
    let pid: pid_t
    let title: String
    let appName: String
    let icon: NSImage?
    let frame: CGRect
    let isMinimized: Bool
    let scWindow: SCWindow?
}

/// Finds the switchable windows and captures their previews.
/// v1 scope: the current Space across all screens, front to back, then minimised windows.
enum WindowSource {
    static func windows() async -> [SwitcherWindow] {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        // ScreenCaptureKit only helps with Screen Recording; without it, skip the call entirely.
        let content = Permissions.screenRecording ? try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) : nil
        var scByID: [CGWindowID: SCWindow] = [:]
        for w in content?.windows ?? [] { scByID[w.windowID] = w }

        var result: [SwitcherWindow] = []
        var seen = Set<CGWindowID>()
        var axCache: [pid_t: [AXUIElement]] = [:]

        // On-screen windows: CGWindowList gives the true front-to-back order.
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for entry in info {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0,
                  let id = entry[kCGWindowNumber as String] as? CGWindowID,
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width >= 80, bounds.height >= 60,
                  (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular
            else { continue }
            let sc = scByID[id]
            var title = sc?.title ?? (entry[kCGWindowName as String] as? String) ?? ""
            // Without Screen Recording the window server hides titles; the accessibility API still has them.
            if title.isEmpty { title = axTitle(of: id, pid: pid, cache: &axCache) ?? "" }
            result.append(make(id: id, app: app, title: title, frame: bounds, minimized: false, sc: sc))
            seen.insert(id)
        }

        // Minimised windows: only the accessibility API lists them.
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.processIdentifier != ownPID {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(axApp, 0.15)
            for element in AX.windows(of: axApp) where AX.bool(element, kAXMinimizedAttribute) {
                guard let id = AX.windowID(element), !seen.contains(id) else { continue }
                let sc = scByID[id]
                let title = AX.string(element, kAXTitleAttribute) ?? sc?.title ?? ""
                result.append(make(id: id, app: app, title: title, frame: sc?.frame ?? .zero, minimized: true, sc: sc))
                seen.insert(id)
            }
        }
        return result
    }

    private static func axTitle(of id: CGWindowID, pid: pid_t, cache: inout [pid_t: [AXUIElement]]) -> String? {
        if cache[pid] == nil {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.15)
            cache[pid] = AX.windows(of: app)
        }
        return cache[pid]?.first { AX.windowID($0) == id }.flatMap { AX.string($0, kAXTitleAttribute) }
    }

    private static func make(id: CGWindowID, app: NSRunningApplication, title: String, frame: CGRect, minimized: Bool, sc: SCWindow?) -> SwitcherWindow {
        let appName = app.localizedName ?? "App"
        return SwitcherWindow(id: id, pid: app.processIdentifier, title: title.isEmpty ? appName : title,
                              appName: appName, icon: app.icon, frame: frame, isMinimized: minimized, scWindow: sc)
    }

    /// A small preview of one window, or nil without Screen Recording (or for minimised windows).
    static func preview(of window: SwitcherWindow, maxWidth: CGFloat = 220) async -> NSImage? {
        guard !window.isMinimized, let sc = window.scWindow, window.frame.width > 0 else { return nil }
        let scale = min(1, maxWidth / window.frame.width) * 2
        let config = SCStreamConfiguration()
        config.width = max(1, Int(window.frame.width * scale))
        config.height = max(1, Int(window.frame.height * scale))
        config.showsCursor = false
        let filter = SCContentFilter(desktopIndependentWindow: sc)
        guard let cg = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}
