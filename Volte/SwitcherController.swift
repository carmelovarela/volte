import AppKit
import SwiftUI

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
            let found = await WindowSource.windows()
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

        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.cancel() }
        }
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
