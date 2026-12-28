import AppKit
import ApplicationServices
import ScreenCaptureKit
import os

/// One window the switcher can show.
struct SwitcherWindow: Identifiable {
    let id: CGWindowID
    let pid: pid_t
    let title: String
    let appName: String
    let icon: NSImage?
    let frame: CGRect
    let place: Place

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
    static let glassDarknessKey = "glassDarkness"
    /// How much to darken the glass, 0 (none: it takes on the brightness of what's behind, like Control Centre)
    /// to 0.6. Set with the slider in the menu.
    /// The selected tile's colour: "accent" (the Mac's accent colour) or one of `highlightChoices`.
    static let highlightKey = "highlight"
    static let highlightChoices: [(id: String, name: String, color: NSColor)] = [
        ("accent", "Accent colour", .controlAccentColor), ("blue", "Blue", .systemBlue), ("purple", "Purple", .systemPurple),
        ("pink", "Pink", .systemPink), ("red", "Red", .systemRed), ("orange", "Orange", .systemOrange),
        ("yellow", "Yellow", .systemYellow), ("green", "Green", .systemGreen), ("graphite", "Graphite", .systemGray),
        ("white", "White", .white),
    ]
    static var highlight: String {
        get { UserDefaults.standard.string(forKey: highlightKey) ?? "accent" }
        set { UserDefaults.standard.set(newValue, forKey: highlightKey) }
    }
    static var highlightColor: NSColor { highlightChoices.first { $0.id == highlight }?.color ?? .controlAccentColor }

    static let glassFrostKey = "glassFrost"
    /// How frosted the glass is, 0 (clear: the desktop shows through, bent at the edges) to 1 (frosted like
    /// Control Centre). Set with the Frost slider in the menu.
    static var glassFrost: Double {
        get { min(1, max(0, UserDefaults.standard.double(forKey: glassFrostKey))) }
        set { UserDefaults.standard.set(min(1, max(0, newValue)), forKey: glassFrostKey) }
    }
    static var glassDarkness: Double {
        get { min(0.6, max(0, UserDefaults.standard.double(forKey: glassDarknessKey))) }
        set { UserDefaults.standard.set(min(0.6, max(0, newValue)), forKey: glassDarknessKey) }
    }

    static let tileSizeKey = "tileSize"
    static let tileSizeRange = 1.0...1.6
    /// How big the tiles are, 1 (the standard size) to 1.6. Set with the Size slider in the menu.
    static var tileSize: Double {
        get {
            let v = UserDefaults.standard.double(forKey: tileSizeKey)
            return v == 0 ? 1 : min(tileSizeRange.upperBound, max(tileSizeRange.lowerBound, v))
        }
        set { UserDefaults.standard.set(min(tileSizeRange.upperBound, max(tileSizeRange.lowerBound, newValue)), forKey: tileSizeKey) }
    }
}

/// Finds the switchable windows and captures their previews.
/// Order: the current Space front to back, then other Spaces, then (when switched on in the menu)
/// minimised windows and windows of hidden apps.
enum WindowSource {
    /// Whether each window seen so far is a real window (true) or a helper strip (false).
    private static let verdicts = OSAllocatedUnfairLock(initialState: [CGWindowID: Bool]())

    static func windows() async -> [SwitcherWindow] {
        let t0 = Date()
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let showMinimised = Settings.showMinimised, showHidden = Settings.showHidden
        let titlesVisible = Permissions.screenRecording

        var candidates: [SwitcherWindow] = []
        var here: [SwitcherWindow] = [], elsewhere: [SwitcherWindow] = [], minimised: [SwitcherWindow] = [], hidden: [SwitcherWindow] = []
        var axCache: [pid_t: [AXUIElement]] = [:]
        // Apps that didn't answer the accessibility API in time (busy or hung): never wait on them again this time.
        var unresponsive = Set<pid_t>()

        // Minimised windows: only the accessibility API knows which windows are minimised.
        // Each app answers on its own, so ask them all at once.
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != ownPID && !$0.isHidden }
        struct Answer { var elements: [AXUIElement]?; var minimised: [(id: CGWindowID, title: String, frame: CGRect)] = [] }
        var answers = [Answer](repeating: Answer(), count: apps.count)
        answers.withUnsafeMutableBufferPointer { buffer in
            let out = buffer
            DispatchQueue.concurrentPerform(iterations: apps.count) { i in
                let axApp = AXUIElementCreateApplication(apps[i].processIdentifier)
                AXUIElementSetMessagingTimeout(axApp, AX.timeout)
                var answer = Answer(elements: AX.windowsIfAnswered(of: axApp))
                for element in answer.elements ?? [] where AX.bool(element, kAXMinimizedAttribute) {
                    guard let id = AX.windowID(element) else { continue }
                    answer.minimised.append((id, showMinimised ? AX.string(element, kAXTitleAttribute) ?? "" : "", showMinimised ? AX.frame(element) : .zero))
                }
                out[i] = answer
            }
        }
        var minimisedIDs = Set<CGWindowID>()
        for (app, answer) in zip(apps, answers) {
            guard let elements = answer.elements else { unresponsive.insert(app.processIdentifier); continue }
            axCache[app.processIdentifier] = elements
            for m in answer.minimised {
                minimisedIDs.insert(m.id)
                if showMinimised { minimised.append(make(id: m.id, app: app, title: m.title, frame: m.frame, place: .minimised)) }
            }
        }
        let axDone = Date()

        // Front to back for the windows on screen: only the on-screen list is in that order.
        var depth: [CGWindowID: Int] = [:]
        let onScreen = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for (i, entry) in onScreen.enumerated() { if let id = entry[kCGWindowNumber as String] as? CGWindowID { depth[id] = i } }

        // Every other window, including those on other Spaces.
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
            let isOnScreen = entry[kCGWindowIsOnscreen as String] as? Bool ?? false
            var title = (entry[kCGWindowName as String] as? String) ?? ""

            let place: SwitcherWindow.Place
            if app.isHidden {
                guard showHidden else { continue }
                place = .hidden
            } else if isOnScreen {
                place = .here
            } else {
                // Off screen and not minimised: keep it only if it sits on a Space that isn't showing.
                let spaces = Spaces.spaces(of: id)
                guard !spaces.isEmpty, spaces.isDisjoint(with: currentSpaces) else { continue }
                place = .otherSpace
            }
            // Without Screen Recording the window server hides titles; the accessibility API still has them
            // for windows on this Space.
            if title.isEmpty, place == .here, !unresponsive.contains(pid) { title = axTitle(of: id, pid: pid, cache: &axCache) ?? "" }
            // Apps keep untitled helper windows off screen; with titles available, skip those.
            if place != .here, title.isEmpty, titlesVisible { continue }
            candidates.append(make(id: id, app: app, title: title, frame: bounds, place: place))
        }
        let cgDone = Date()

        // Keep only real windows. The window server also lists things like the button strip at the top
        // of a full-screen app; the accessibility API tells them apart. Windows the app's own list
        // already has are fine; the rest are looked up one app at a time, skipping apps that didn't answer.
        // A window's kind never changes, so earlier answers are remembered.
        var known = verdicts.withLock { $0 }
        for elements in axCache.values { for e in elements { if let id = AX.windowID(e), known[id] == nil { known[id] = AX.isSwitchable(e) } } }
        var unlisted: [pid_t: Set<CGWindowID>] = [:]
        for w in candidates where known[w.id] == nil && !unresponsive.contains(w.pid) { unlisted[w.pid, default: []].insert(w.id) }
        for (pid, ids) in unlisted {
            let (found, answered) = AX.scan(pid: pid, for: ids)
            // If the app doesn't answer at all, keep its windows rather than lose them (and ask again next time).
            // If it answers but has no such window, it's a helper, like the title bar strip a full-screen app
            // slides down when the pointer touches the top of the screen.
            guard answered else { continue }
            for id in ids { known[id] = found[id].map(AX.isSwitchable) ?? false }
        }
        let rejected = Set(candidates.filter { known[$0.id] == false }.map(\.id))
        // Remember only windows that still exist.
        let live = Set(info.compactMap { $0[kCGWindowNumber as String] as? CGWindowID })
        let keep = known.filter { live.contains($0.key) }
        verdicts.withLock { $0 = keep }
        for window in candidates where !rejected.contains(window.id) {
            switch window.place {
            case .here: here.append(window)
            case .otherSpace: elsewhere.append(window)
            case .hidden: hidden.append(window)
            case .minimised: break
            }
        }
        here.sort { (depth[$0.id] ?? .max) < (depth[$1.id] ?? .max) }
        let ms = { (a: Date, b: Date) in Int(b.timeIntervalSince(a) * 1000) }
        log.notice("listing took \(ms(t0, Date()), privacy: .public) ms: accessibility \(ms(t0, axDone), privacy: .public), window server \(ms(axDone, cgDone), privacy: .public), check of \(unlisted.count, privacy: .public) apps \(ms(cgDone, Date()), privacy: .public); \(unresponsive.count, privacy: .public) apps didn't answer")
        return here + elsewhere + minimised + hidden
    }

    private static func axTitle(of id: CGWindowID, pid: pid_t, cache: inout [pid_t: [AXUIElement]]) -> String? {
        if cache[pid] == nil {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, AX.timeout)
            cache[pid] = AX.windowsIfAnswered(of: app) ?? []
        }
        return cache[pid]?.first { AX.windowID($0) == id }.flatMap { AX.string($0, kAXTitleAttribute) }
    }

    private static func make(id: CGWindowID, app: NSRunningApplication, title: String, frame: CGRect, place: SwitcherWindow.Place) -> SwitcherWindow {
        let appName = app.localizedName ?? "App"
        return SwitcherWindow(id: id, pid: app.processIdentifier, title: title.isEmpty ? appName : title,
                              appName: appName, icon: app.icon, frame: frame, place: place)
    }

    /// What ScreenCaptureKit can capture, fetched once per open and only for previews, after the panel is up.
    static func shareableContent() async -> SCShareableContent? {
        guard Permissions.screenRecording else { return nil }
        return try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
    }

    /// A small preview of one window, or nil without Screen Recording (or for minimised windows).
    /// ScreenCaptureKit can't see windows on other Spaces, so those come from the window server.
    static func preview(of window: SwitcherWindow, content: SCShareableContent?, maxWidth: CGFloat = 220) async -> NSImage? {
        guard window.place == .here || window.place == .otherSpace, window.frame.width > 0 else { return nil }
        let scale = min(1, maxWidth / window.frame.width) * 2
        let width = max(1, Int(window.frame.width * scale)), height = max(1, Int(window.frame.height * scale))
        if window.place == .here, let sc = content?.windows.first(where: { $0.windowID == window.id }) {
            let config = SCStreamConfiguration()
            config.width = width
            config.height = height
            config.showsCursor = false
            let filter = SCContentFilter(desktopIndependentWindow: sc)
            if let cg = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }
        }
        guard !Task.isCancelled, let full = Spaces.capture(window: window.id) else { return nil }
        // The window server gives the window at full size; shrink it here, off the main thread.
        let cg = downscaled(full, width: width, height: height) ?? full
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    private static func downscaled(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard image.width > width, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
