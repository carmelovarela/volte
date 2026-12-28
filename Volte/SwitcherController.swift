import AppKit
import SwiftUI
import os
import ScreenCaptureKit

let log = Logger(subsystem: "com.carmelovarela.volte", category: "switcher")

/// Holds the switcher's state and shows or hides its panel.
@MainActor
final class SwitcherController: ObservableObject {
    @Published private(set) var windows: [SwitcherWindow] = []
    @Published private(set) var previews: [CGWindowID: NSImage] = [:]
    @Published private(set) var selected = 0

    private(set) var isOpen = false
    /// True when opened by holding Cmd: releasing it switches. False when opened from the menu.
    private(set) var heldTrigger = false
    private(set) var columns = 4
    private var loaded = false
    private var pendingSteps = 0
    private var pendingCommit = false
    private var session = 0
    private var panel: SwitcherPanel?
    private var clickMonitor: Any?
    private var watchdog: Timer?
    private var openedAt = Date()
    private var mouseAtOpen = NSPoint.zero
    /// Recent previews by window, so a quick second Cmd+Tab shows pictures at once while fresh ones load.
    private var previewCache: [CGWindowID: NSImage] = [:]
    private var previewTask: Task<Void, Never>?
    /// Cmd+Tab presses that came while a quick switch was still being made. Replayed once it's done.
    private var queuedSteps = 0
    private var switching = false
    /// The window Volte switched to last, and when. The window server can take a moment to put it in
    /// front, so for a short while it counts as the front window whatever the list says.
    private var lastSwitch: (id: CGWindowID, at: Date)?

    /// The panel is on screen (the window list has loaded).
    var isShown: Bool { isOpen && panel?.isVisible == true }

    // MARK: Tile and grid sizes, shared with the view
    // Everything scales with the Size slider in the menu.
    static var scale: CGFloat { CGFloat(Settings.tileSize) }
    static var tileWidth: CGFloat { (236 * scale).rounded() }
    static var tileHeight: CGFloat { (196 * scale).rounded() }
    static var spacing: CGFloat { (12 * scale).rounded() }
    static let padding: CGFloat = 20

    func open(backwards: Bool, heldTrigger: Bool = false) {
        guard !isOpen else { return }
        isOpen = true
        self.heldTrigger = heldTrigger
        openedAt = Date()
        mouseAtOpen = NSEvent.mouseLocation
        loaded = false
        pendingCommit = false
        pendingSteps = backwards ? -1 : 1
        session += 1
        let current = session
        startWatchdog()
        Task { @MainActor in
            // A switch still being made would leave the old window in front: wait for it, briefly.
            let waitStart = Date()
            while self.switching, Date().timeIntervalSince(waitStart) < 0.3 { try? await Task.sleep(for: .milliseconds(5)) }
            let t0 = Date()
            var found = await WindowSource.windows()
            if let last = self.lastSwitch, Date().timeIntervalSince(last.at) < 1.5,
               let index = found.firstIndex(where: { $0.id == last.id && $0.place == .here }), index > 0 {
                found.insert(found.remove(at: index), at: 0)
            }
            log.notice("listed \(found.count, privacy: .public) windows in \(Int(Date().timeIntervalSince(t0) * 1000), privacy: .public) ms, open \(self.isOpen, privacy: .public), pendingCommit \(self.pendingCommit, privacy: .public)")
            guard self.isOpen, self.session == current else { return }
            self.windows = found
            self.previews = self.previewCache.filter { id, _ in found.contains { $0.id == id } }
            self.loaded = true
            // Start on the window behind the front one, like Cmd+Tab.
            self.selected = found.isEmpty ? 0 : Self.wrap(self.pendingSteps, found.count)
            if self.pendingCommit { self.commit(); return }
            self.showPanel()
            self.loadPreviews(for: current)
        }
    }

    func step(_ delta: Int) {
        guard isOpen else { return }
        guard loaded else {
            // After an early Cmd release the switch is already decided; a new Cmd+Tab waits for it.
            if pendingCommit { queuedSteps += delta } else { pendingSteps += delta }
            return
        }
        guard !windows.isEmpty else { return }
        selected = Self.wrap(selected + delta, windows.count)
    }

    func select(_ index: Int) {
        guard windows.indices.contains(index) else { return }
        selected = index
    }

    /// Hover selects only once the mouse has moved since opening, so a tile that appears under a
    /// still pointer can't steal the selection.
    func hoverSelect(_ index: Int) {
        let now = NSEvent.mouseLocation
        guard hypot(now.x - mouseAtOpen.x, now.y - mouseAtOpen.y) > 3 else { return }
        select(index)
    }

    /// Switches if Cmd is no longer held, in case its release was missed (tap disabled, secure input).
    func reconcileTrigger() {
        guard isOpen, heldTrigger, !CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand) else { return }
        commit()
    }

    func commit() {
        guard isOpen else { return }
        guard loaded else { pendingCommit = true; return }
        let target = windows.indices.contains(selected) ? windows[selected] : nil
        close()
        guard let target else { replayQueued(); return }
        // Accessibility calls can be slow when the target app is busy, so keep them off the main thread.
        // One switch at a time, in order, so a slow one can't land after a later one.
        switching = true
        lastSwitch = (target.id, Date())
        let generation = Self.switchGeneration.withLock { $0 += 1; return $0 }
        Self.activation.async {
            WindowActivator.activate(target)
            DispatchQueue.main.async { MainActor.assumeIsolated { self.switching = false; self.replayQueued() } }
        }
        // The check runs apart from switching, so quick taps never wait on it.
        DispatchQueue.global(qos: .userInitiated).async {
            Self.activation.sync {}
            WindowActivator.confirm(target) { Self.switchGeneration.withLock { $0 } == generation }
        }
    }

    private static let activation = DispatchQueue(label: "volte.activation", qos: .userInteractive)
    /// Goes up with every switch, so a check for an older switch knows to stand down.
    private static let switchGeneration = OSAllocatedUnfairLock(initialState: 0)

    /// Opens again for a Cmd+Tab that came in while the last switch was being made, so no press is lost.
    private func replayQueued() {
        guard queuedSteps != 0, !isOpen else { return }
        let steps = queuedSteps
        queuedSteps = 0
        open(backwards: steps < 0, heldTrigger: true)
        if abs(steps) > 1 { pendingSteps = steps }
        reconcileTrigger()
    }

    func pick(_ index: Int) {
        select(index)
        commit()
    }

    func cancel() { close() }

    private func close() {
        isOpen = false
        heldTrigger = false
        session += 1
        watchdog?.invalidate()
        watchdog = nil
        panel?.orderOut(nil)
        previewTask?.cancel()
        previewTask = nil
        windows = []
        previews = [:]
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }

    /// While open: catches a missed Cmd release, and gives up if the window list takes too long.
    private func startWatchdog() {
        watchdog?.invalidate()
        watchdog = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.reconcileTrigger()
                if self.isOpen, !self.loaded, Date().timeIntervalSince(self.openedAt) > 0.8 {
                    log.notice("window list timed out")
                    self.cancel()
                }
            }
        }
    }

    private func loadPreviews(for current: Int) {
        let shown = windows
        previewTask = Task { @MainActor in
            let content = shown.contains { $0.place == .here } ? await WindowSource.shareableContent() : nil
            await withTaskGroup(of: (CGWindowID, NSImage?).self) { group in
                for window in shown {
                    group.addTask { (window.id, await WindowSource.preview(of: window, content: content, maxWidth: 220 * Self.scale)) }
                }
                for await (id, image) in group {
                    guard let image, !Task.isCancelled else { continue }
                    self.previewCache[id] = image
                    if self.session == current { self.previews[id] = image }
                }
            }
            // Forget pictures of windows that have gone.
            let ids = Set(shown.map(\.id))
            self.previewCache = self.previewCache.filter { ids.contains($0.key) }
        }
    }

    private func showPanel() {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let screen else { return }
        let count = max(windows.count, 1)
        // Bigger tiles get fewer columns, so the grid always fits across the screen.
        let fit = Int((screen.visibleFrame.width * 0.92 - Self.padding * 2 + Self.spacing) / (Self.tileWidth + Self.spacing))
        columns = max(1, min(4, count, fit))
        let rows = Int(ceil(Double(count) / Double(columns)))
        let width = CGFloat(columns) * Self.tileWidth + CGFloat(columns - 1) * Self.spacing + Self.padding * 2
        let fullHeight = CGFloat(rows) * Self.tileHeight + CGFloat(rows - 1) * Self.spacing + Self.padding * 2
        let height = min(fullHeight, (screen.visibleFrame.height * 0.85).rounded(.down))

        let panel = self.panel ?? SwitcherPanel()
        self.panel = panel
        let host = NSHostingView(rootView: SwitcherView(controller: self, columns: columns, scrolls: fullHeight > height))
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        // No panel behind the tiles: each tile draws its own glass, as Control Centre does.
        panel.contentView = host
        let visible = screen.visibleFrame
        // Whole-pixel frame, so text stays sharp on non-Retina screens.
        let frame = screen.backingAlignedRect(NSRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height),
                                              options: .alignAllEdgesNearest)
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        #if DEBUG
        if ProcessInfo.processInfo.environment["VOLTE_BACKDROP"] == "1" { showTestBackdrop(behind: panel, on: screen) }
        #endif
        log.notice("shown \(self.windows.count, privacy: .public) windows, cols \(self.columns, privacy: .public), frame \(NSStringFromRect(panel.frame), privacy: .public), visible \(panel.isVisible, privacy: .public), onscreen \(panel.occlusionState.contains(.visible), privacy: .public), level \(panel.level.rawValue, privacy: .public)")

        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.cancel() }
        }
    }

    #if DEBUG
    private static var backdrop: NSWindow?
    /// Testing aid: a busy, colourful window just under the panel, to judge how see-through the glass is.
    private func showTestBackdrop(behind panel: NSPanel, on screen: NSScreen) {
        let frame = panel.frame.insetBy(dx: -80, dy: -80)
        let window = Self.backdrop ?? NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        Self.backdrop = window
        window.setFrame(frame, display: true)
        window.level = NSWindow.Level(rawValue: panel.level.rawValue - 1)
        let view = NSView(frame: NSRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.white.cgColor
        let colours: [NSColor] = [.systemRed, .systemOrange, .systemYellow, .systemGreen, .systemBlue, .systemPurple]
        for i in 0..<12 {
            let stripe = CALayer()
            stripe.backgroundColor = colours[i % colours.count].cgColor
            stripe.frame = CGRect(x: CGFloat(i) * frame.width / 12, y: 0, width: frame.width / 24, height: frame.height)
            view.layer?.addSublayer(stripe)
        }
        for row in 0..<14 {
            let text = NSTextField(labelWithString: String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 6))
            text.font = .systemFont(ofSize: 22, weight: .bold)
            text.textColor = .black
            text.frame = NSRect(x: 0, y: CGFloat(row) * 44, width: frame.width, height: 30)
            view.addSubview(text)
        }
        window.contentView = view
        window.orderFrontRegardless()
    }

    /// Testing aid: saves what the panel looks like on screen, with the desktop around it, glass included.
    func snapshotPanel(to url: URL) async {
        guard let panel, panel.isVisible, let screen = panel.screen ?? NSScreen.main else { log.notice("snapshot: no panel"); return }
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.displayID == (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) }) ?? content.displays.first
        else { log.notice("snapshot: no display"); return }
        // Display-space rect (top-left origin) around the panel, with a margin of desktop.
        let margin: CGFloat = 60
        let f = panel.frame.insetBy(dx: -margin, dy: -margin)
        let rect = CGRect(x: f.minX - screen.frame.minX, y: screen.frame.maxY - f.maxY, width: f.width, height: f.height)
        let config = SCStreamConfiguration()
        config.sourceRect = rect
        config.width = Int(rect.width * screen.backingScaleFactor)
        config.height = Int(rect.height * screen.backingScaleFactor)
        config.showsCursor = false
        let filter = SCContentFilter(display: display, excludingWindows: [])
        do {
            let cg = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            try NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: url)
            log.notice("snapshot: saved \(cg.width, privacy: .public)x\(cg.height, privacy: .public)")
        } catch {
            log.notice("snapshot: failed \(error.localizedDescription, privacy: .public)")
        }
    }

    #endif

    private static func wrap(_ value: Int, _ count: Int) -> Int {
        ((value % count) + count) % count
    }
}

/// A borderless, non-activating floating panel, so the frontmost app keeps focus until you switch.
final class SwitcherPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        appearance = NSAppearance(named: .darkAqua)
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
