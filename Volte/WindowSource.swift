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
    let place: Place
    let scWindow: SCWindow?

    /// Where the window is: on screen now, on another Space, minimised, or in a hidden app.
    enum Place { case here, otherSpace, minimised, hidden }
    var isMinimized: Bool { place == .minimised }
}

/// The switches in Volte's menu.
enum Settings {
    static let showMinimisedKey = "showMinimised"
    static let showHiddenKey = "showHidden"
    static var showMinimised: Bool { UserDefaults.standard.bool(forKey: showMinimisedKey) }
    static var showHidden: Bool { UserDefaults.standard.bool(forKey: showHiddenKey) }
    static let showAppNamesKey = "showAppNames"
    /// On by default: the app's name under each window title.
    static var showAppNames: Bool { UserDefaults.standard.object(forKey: showAppNamesKey) as? Bool ?? true }
}

/// Finds the switchable windows and captures their previews.
/// Order: the current Space front to back, then other Spaces, then (when switched on in the menu)
/// minimised windows and windows of hidden apps.
enum WindowSource {
    static func windows() async -> [SwitcherWindow] {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let showMinimised = Settings.showMinimised, showHidden = Settings.showHidden
        // ScreenCaptureKit only helps with Screen Recording; without it, skip the call entirely.
        let content = Permissions.screenRecording ? try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) : nil
        var scByID: [CGWindowID: SCWindow] = [:]
        for w in content?.windows ?? [] { scByID[w.windowID] = w }

        var candidates: [SwitcherWindow] = []
        var here: [SwitcherWindow] = [], elsewhere: [SwitcherWindow] = [], minimised: [SwitcherWindow] = [], hidden: [SwitcherWindow] = []
        var axCache: [pid_t: [AXUIElement]] = [:]

        // Minimised windows: only the accessibility API knows which windows are minimised.
        var minimisedIDs = Set<CGWindowID>()
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.processIdentifier != ownPID && !app.isHidden {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(axApp, 0.15)
            let elements = AX.windows(of: axApp)
            axCache[app.processIdentifier] = elements
            for element in elements where AX.bool(element, kAXMinimizedAttribute) {
                guard let id = AX.windowID(element) else { continue }
                minimisedIDs.insert(id)
                if showMinimised {
                    let sc = scByID[id]
                    let title = AX.string(element, kAXTitleAttribute) ?? sc?.title ?? ""
                    minimised.append(make(id: id, app: app, title: title, frame: sc?.frame ?? .zero, place: .minimised, sc: sc))
                }
            }
        }

        // Every other window, front to back: CGWindowList gives the true order.
        let currentSpaces = Spaces.currentSpaceIDs()
        let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for entry in info {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0,
                  let id = entry[kCGWindowNumber as String] as? CGWindowID, !minimisedIDs.contains(id),
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width >= 80, bounds.height >= 60,
                  (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular
            else { continue }
            let onScreen = entry[kCGWindowIsOnscreen as String] as? Bool ?? false
            let sc = scByID[id]
            var title = sc?.title ?? (entry[kCGWindowName as String] as? String) ?? ""

            let place: SwitcherWindow.Place
            if app.isHidden {
                guard showHidden else { continue }
                place = .hidden
            } else if onScreen {
                place = .here
            } else {
                // Off screen and not minimised: keep it only if it sits on a Space that isn't showing.
                let spaces = Spaces.spaces(of: id)
                guard !spaces.isEmpty, spaces.isDisjoint(with: currentSpaces) else { continue }
                place = .otherSpace
            }
            // Without Screen Recording the window server hides titles; the accessibility API still has them
            // for windows on this Space.
            if title.isEmpty, place == .here { title = axTitle(of: id, pid: pid, cache: &axCache) ?? "" }
            // Apps keep untitled helper windows off screen; with titles available, skip those.
            if place != .here, title.isEmpty, Permissions.screenRecording { continue }
            candidates.append(make(id: id, app: app, title: title, frame: bounds, place: place, sc: sc))
        }

        // Keep only real windows. The window server also lists things like the button strip at the top
        // of a full-screen app; the accessibility API tells them apart. Windows the app's own list
        // already has are fine; the rest are looked up one app at a time.
        var listed = Set<CGWindowID>()
        for elements in axCache.values { for e in elements where AX.isSwitchable(e) { if let id = AX.windowID(e) { listed.insert(id) } } }
        var unlisted: [pid_t: Set<CGWindowID>] = [:]
        for w in candidates where !listed.contains(w.id) { unlisted[w.pid, default: []].insert(w.id) }
        var rejected = Set<CGWindowID>()
        let scanStart = Date()
        for (pid, ids) in unlisted {
            let found = AX.scan(pid: pid, for: ids)
            // If the app doesn't answer at all, keep its windows rather than lose them.
            guard !found.isEmpty else { continue }
            for id in ids where !(found[id].map(AX.isSwitchable) ?? false) { rejected.insert(id) }
        }
        log.notice("checked \(unlisted.count, privacy: .public) apps' unlisted windows in \(Int(Date().timeIntervalSince(scanStart) * 1000), privacy: .public) ms")
        for window in candidates where !rejected.contains(window.id) {
            switch window.place {
            case .here: here.append(window)
            case .otherSpace: elsewhere.append(window)
            case .hidden: hidden.append(window)
            case .minimised: break
            }
        }
        return here + elsewhere + minimised + hidden
    }

    private static func axTitle(of id: CGWindowID, pid: pid_t, cache: inout [pid_t: [AXUIElement]]) -> String? {
        if cache[pid] == nil {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.15)
            cache[pid] = AX.windows(of: app)
        }
        return cache[pid]?.first { AX.windowID($0) == id }.flatMap { AX.string($0, kAXTitleAttribute) }
    }

    private static func make(id: CGWindowID, app: NSRunningApplication, title: String, frame: CGRect, place: SwitcherWindow.Place, sc: SCWindow?) -> SwitcherWindow {
        let appName = app.localizedName ?? "App"
        return SwitcherWindow(id: id, pid: app.processIdentifier, title: title.isEmpty ? appName : title,
                              appName: appName, icon: app.icon, frame: frame, place: place, scWindow: sc)
    }

    /// A small preview of one window, or nil without Screen Recording (or for minimised windows).
    /// ScreenCaptureKit can't see windows on other Spaces, so those come from the window server.
    static func preview(of window: SwitcherWindow, maxWidth: CGFloat = 220) async -> NSImage? {
        guard window.place == .here || window.place == .otherSpace, window.frame.width > 0, Permissions.screenRecording else { return nil }
        if window.place == .here, let sc = window.scWindow {
            let scale = min(1, maxWidth / window.frame.width) * 2
            let config = SCStreamConfiguration()
            config.width = max(1, Int(window.frame.width * scale))
            config.height = max(1, Int(window.frame.height * scale))
            config.showsCursor = false
            let filter = SCContentFilter(desktopIndependentWindow: sc)
            if let cg = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }
        }
        guard let cg = Spaces.capture(window: window.id) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

}
