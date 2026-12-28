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

    func applicationDidFinishLaunching(_ notification: Notification) {
        // One copy only: two would both install keyboard taps.
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0 != NSRunningApplication.current }
        if !others.isEmpty { NSApp.terminate(nil); return }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "V"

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
        menu.addItem(minimisedItem)
        menu.addItem(hiddenItem)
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

        // For testing: `--list-windows` prints what the switcher would show, then quits.
        if CommandLine.arguments.contains("--list-windows") {
            Task { @MainActor in
                print("current Spaces: \(Spaces.currentSpaceIDs().sorted()), private calls available: \(Spaces.available)")
                for w in await WindowSource.windows() { print("\(w.place)\t\(w.appName)\t\(w.title)") }
                exit(0)
            }
            return
        }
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

    @objc private func requestAccessibility() { Permissions.requestAccessibility() }
    @objc private func requestScreenRecording() { Permissions.requestScreenRecording() }
}

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) { refreshItems() }
}
