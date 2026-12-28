import AppKit

/// Menu bar shell: shows permission status and quits. The switcher itself comes next.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let accessibilityItem = NSMenuItem(title: "", action: #selector(requestAccessibility), keyEquivalent: "")
    private let screenItem = NSMenuItem(title: "", action: #selector(requestScreenRecording), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "V"

        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(NSMenuItem(title: "Volte", action: nil, keyEquivalent: ""))
        menu.addItem(.separator())
        accessibilityItem.target = self
        screenItem.target = self
        menu.addItem(accessibilityItem)
        menu.addItem(screenItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Volte", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
        refreshPermissionItems()
    }

    private func refreshPermissionItems() {
        accessibilityItem.title = Permissions.accessibility ? "Accessibility: granted" : "Grant Accessibility…"
        screenItem.title = Permissions.screenRecording ? "Screen Recording: granted" : "Grant Screen Recording…"
    }

    @objc private func requestAccessibility() { Permissions.requestAccessibility() }
    @objc private func requestScreenRecording() { Permissions.requestScreenRecording() }
}

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) { refreshPermissionItems() }
}
