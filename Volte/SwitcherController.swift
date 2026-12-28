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
    private(set) var columns = 4
    private var loaded = false
    private var pendingSteps = 0
    private var pendingCommit = false
    private var session = 0
    private var panel: SwitcherPanel?
    private var clickMonitor: Any?

    // MARK: Tile and grid sizes, shared with the view
    static let tileWidth: CGFloat = 236
    static let tileHeight: CGFloat = 200
    static let spacing: CGFloat = 8
    static let padding: CGFloat = 20

    func open(backwards: Bool) {
        guard !isOpen else { return }
        isOpen = true
        loaded = false
        pendingCommit = false
        pendingSteps = backwards ? -1 : 1
        session += 1
        let current = session
        Task { @MainActor in
            let t0 = Date()
            let found = await WindowSource.windows()
            log.notice("listed \(found.count, privacy: .public) windows in \(Int(Date().timeIntervalSince(t0) * 1000), privacy: .public) ms, open \(self.isOpen, privacy: .public), pendingCommit \(self.pendingCommit, privacy: .public)")
            guard self.isOpen, self.session == current else { return }
            self.windows = found
            self.previews = [:]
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
        guard loaded else { pendingSteps += delta; return }
        guard !windows.isEmpty else { return }
        selected = Self.wrap(selected + delta, windows.count)
    }

    func select(_ index: Int) {
        guard windows.indices.contains(index) else { return }
        selected = index
    }

    func commit() {
        guard isOpen else { return }
        guard loaded else { pendingCommit = true; return }
        let target = windows.indices.contains(selected) ? windows[selected] : nil
        close()
        if let target { WindowActivator.activate(target) }
    }

    func pick(_ index: Int) {
        select(index)
        commit()
    }

    func cancel() { close() }

    private func close() {
        isOpen = false
        session += 1
        panel?.orderOut(nil)
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }

    private func loadPreviews(for current: Int) {
        for window in windows {
            Task { @MainActor in
                guard let image = await WindowSource.preview(of: window), self.session == current else { return }
                self.previews[window.id] = image
            }
        }
    }

    private func showPanel() {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let screen else { return }
        let count = max(windows.count, 1)
        columns = min(4, count)
        let rows = Int(ceil(Double(count) / Double(columns)))
        let width = CGFloat(columns) * Self.tileWidth + CGFloat(columns - 1) * Self.spacing + Self.padding * 2
        let fullHeight = CGFloat(rows) * Self.tileHeight + CGFloat(rows - 1) * Self.spacing + Self.padding * 2
        let height = min(fullHeight, screen.visibleFrame.height * 0.85)

        let panel = self.panel ?? SwitcherPanel()
        self.panel = panel
        let host = NSHostingView(rootView: SwitcherView(controller: self, columns: columns))
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        panel.contentView = host
        let visible = screen.visibleFrame
        panel.setFrame(NSRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height), display: true)
        panel.orderFrontRegardless()
        log.notice("shown \(self.windows.count, privacy: .public) windows, cols \(self.columns, privacy: .public), frame \(NSStringFromRect(panel.frame), privacy: .public), visible \(panel.isVisible, privacy: .public), onscreen \(panel.occlusionState.contains(.visible), privacy: .public), level \(panel.level.rawValue, privacy: .public)")

        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.cancel() }
        }
    }

    /// Testing aid: saves what the panel looks like on screen, glass included.
    func snapshotPanel(to url: URL) async {
        guard let panel, panel.isVisible else { log.notice("snapshot: no panel"); return }
        log.notice("snapshot: frame \(NSStringFromRect(panel.frame), privacy: .public) occlusion visible \(panel.occlusionState.contains(.visible), privacy: .public), alpha \(panel.alphaValue, privacy: .public)")
        if let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(panel.windowNumber)) as? [[String: Any]])?.first {
            log.notice("snapshot: number \(panel.windowNumber, privacy: .public) onscreen \(String(describing: info[kCGWindowIsOnscreen as String]), privacy: .public) bounds \(String(describing: info[kCGWindowBounds as String]), privacy: .public) alpha \(String(describing: info[kCGWindowAlpha as String]), privacy: .public) layer \(String(describing: info[kCGWindowLayer as String]), privacy: .public) sharing \(String(describing: info[kCGWindowSharingState as String]), privacy: .public)")
        } else { log.notice("snapshot: no window server entry for \(panel.windowNumber, privacy: .public)") }
        log.notice("snapshot: screens \(NSScreen.screens.map { NSStringFromRect($0.frame) }.joined(separator: " "), privacy: .public); space active \(panel.isOnActiveSpace, privacy: .public)")
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let sc = content.windows.first(where: { $0.windowID == CGWindowID(panel.windowNumber) }) else { log.notice("snapshot: window not shareable"); return }
        let config = SCStreamConfiguration()
        config.width = Int(panel.frame.width * 2); config.height = Int(panel.frame.height * 2)
        guard let cg = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: sc), configuration: config) else { log.notice("snapshot: capture failed"); return }
        let rep = NSBitmapImageRep(cgImage: cg)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        log.notice("snapshot: saved")
    }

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
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
