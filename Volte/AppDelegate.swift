import AppKit

/// Menu bar app: owns the switcher and the keyboard hook, and shows permission status.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let controller = SwitcherController()
    private lazy var hotkey = HotkeyMonitor(controller: controller)
    private var permissionTimer: Timer?

    private let shortcutItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let accessibilityItem = NSMenuItem(title: "", action: #selector(requestAccessibility), keyEquivalent: "")
    private let screenItem = NSMenuItem(title: "", action: #selector(requestScreenRecording), keyEquivalent: "")
    private let minimisedItem = NSMenuItem(title: "Show minimised windows", action: #selector(toggleMinimised), keyEquivalent: "")
    private let hiddenItem = NSMenuItem(title: "Show hidden apps", action: #selector(toggleHidden), keyEquivalent: "")
    private let appNamesItem = NSMenuItem(title: "Show app names", action: #selector(toggleAppNames), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        // For testing: `--list-windows` prints what the switcher would show, then quits.
        if CommandLine.arguments.contains("--list-windows") {
            Task { @MainActor in
                print("current Spaces: \(Spaces.currentSpaceIDs().sorted()); \(Spaces.report)")
                let t0 = Date()
                let listed = await WindowSource.windows()
                print("listed in \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
                for w in listed {
                    let sc = await WindowSource.preview(of: w) != nil
                    let image = Spaces.capture(window: w.id)
                    let direct = image.map { "\($0.width)x\($0.height)" } ?? "none"
                    if let image, w.place != .here, let out = ProcessInfo.processInfo.environment["VOLTE_PROBE_DIR"] {
                        let rep = NSBitmapImageRep(cgImage: image)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("\(w.id).png"))
                    }
                    print("\(w.place)\t\(w.appName)\t\(w.title)\tScreenCaptureKit preview: \(sc), window-server capture: \(direct)")
                }
                exit(0)
            }
            return
        }
        // For testing: `--switch-other-space` switches to the first window on another Space through the
        // same path as Cmd+Tab, and prints the Spaces before and after.
        if CommandLine.arguments.contains("--switch-other-space") {
            Task { @MainActor in
                guard let target = await WindowSource.windows().first(where: { $0.place == .otherSpace }) else { print("no window on another Space"); exit(0) }
                print("before: \(Spaces.currentSpaceIDs().sorted()); switching to \(target.appName) \(target.title) on \(Spaces.spaces(of: target.id).sorted())")
                print("preview: \(await WindowSource.preview(of: target).map { "\($0.size)" } ?? "none")")
                WindowActivator.activate(target)
                try? await Task.sleep(for: .seconds(1.5))
                print("after: \(Spaces.currentSpaceIDs().sorted())")
                exit(0)
            }
            return
        }
        // One copy only: two would both install keyboard taps.
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0 != NSRunningApplication.current }
        if !others.isEmpty { NSApp.terminate(nil); return }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = Self.menuBarIcon()
        statusItem.button?.setAccessibilityLabel("Volte")

        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(NSMenuItem(title: "Volte", action: nil, keyEquivalent: ""))
        menu.addItem(shortcutItem)
        let preview = NSMenuItem(title: "Show switcher", action: #selector(showSwitcher), keyEquivalent: "")
        preview.target = self
        menu.addItem(preview)
        menu.addItem(.separator())
        minimisedItem.target = self
        hiddenItem.target = self
        appNamesItem.target = self
        menu.addItem(minimisedItem)
        menu.addItem(hiddenItem)
        menu.addItem(appNamesItem)
        menu.addItem(.separator())
        accessibilityItem.target = self
        screenItem.target = self
        menu.addItem(accessibilityItem)
        menu.addItem(screenItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Volte", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu

        startHotkeyWhenAllowed()
        refreshItems()

        // For testing: `open Volte.app --args --show-switcher` opens the switcher at launch.
        if CommandLine.arguments.contains("--show-switcher") { showSwitcher() }
        // For testing: `--snapshot <path>` also saves a picture of the open panel after 2 s.
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
            let path = CommandLine.arguments[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [controller] in
                Task { await controller.snapshotPanel(to: URL(fileURLWithPath: path)) }
            }
        }
    }

    /// The event tap needs Accessibility. Start it once granted, and remove it if Accessibility is
    /// taken away while Volte runs, so a dead tap can never hold up the keyboard.
    private func startHotkeyWhenAllowed() {
        syncHotkey()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncHotkey() }
        }
    }

    private func syncHotkey() {
        let trusted = Permissions.accessibility
        if trusted && !hotkey.isRunning { hotkey.start(); refreshItems() }
        if !trusted && hotkey.isRunning { hotkey.stop(); controller.cancel(); refreshItems() }
    }

    private func refreshItems() {
        shortcutItem.title = hotkey.isRunning ? "Cmd+Tab is on" : "Cmd+Tab waits for Accessibility"
        accessibilityItem.title = Permissions.accessibility ? "Accessibility: granted" : "Grant Accessibility…"
        minimisedItem.state = Settings.showMinimised ? .on : .off
        hiddenItem.state = Settings.showHidden ? .on : .off
        appNamesItem.state = Settings.showAppNames ? .on : .off
        screenItem.title = Permissions.screenRecording ? "Screen Recording: granted" : "Grant Screen Recording… (for previews)"
    }

    /// Opens the switcher without the shortcut; Esc or a click outside closes it, a click on a tile switches.
    @objc private func showSwitcher() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [controller] in controller.open(backwards: false) }
    }

    @objc private func toggleMinimised() {
        UserDefaults.standard.set(!Settings.showMinimised, forKey: Settings.showMinimisedKey)
        refreshItems()
    }

    @objc private func toggleHidden() {
        UserDefaults.standard.set(!Settings.showHidden, forKey: Settings.showHiddenKey)
        refreshItems()
    }

    @objc private func toggleAppNames() {
        UserDefaults.standard.set(!Settings.showAppNames, forKey: Settings.showAppNamesKey)
        refreshItems()
    }

    /// The Grid app icon, drawn for the menu bar: four tiles, the picked one solid and the rest faint.
    /// A template image, so macOS colours it to suit the menu bar.
    private static func menuBarIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let w: CGFloat = 7.4, h: CGFloat = 6.3, gap: CGFloat = 1.2, radius: CGFloat = 1.7
            let x0 = (18 - (w * 2 + gap)) / 2, y0 = (18 - (h * 2 + gap)) / 2
            for row in 0..<2 {
                for col in 0..<2 {
                    let rect = NSRect(x: x0 + CGFloat(col) * (w + gap), y: y0 + CGFloat(row) * (h + gap), width: w, height: h)
                    NSColor.black.withAlphaComponent(row == 1 && col == 1 ? 1 : 0.42).setFill()
                    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
                }
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    @objc private func requestAccessibility() { Permissions.requestAccessibility() }
    @objc private func requestScreenRecording() { Permissions.requestScreenRecording() }
}

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) { refreshItems() }
}
