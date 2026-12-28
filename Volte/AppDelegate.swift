import AppKit

/// Menu bar app: owns the switcher and the keyboard hook, and shows permission status.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let controller = SwitcherController()
    private lazy var hotkey = HotkeyMonitor(controller: controller)
    private var permissionTimer: Timer?


    func applicationDidFinishLaunching(_ notification: Notification) {
        // Testing aids exist only in Debug builds, so the copy you use day to day can't be made to list
        // window titles, save pictures or write files by another program launching it.
        #if DEBUG
        // For testing: `--list-windows` prints what the switcher would show, then quits.
        if CommandLine.arguments.contains("--list-windows") {
            Task { @MainActor in
                print("current Spaces: \(Spaces.currentSpaceIDs().sorted()); \(Spaces.report)")
                let t0 = Date()
                var listed = await WindowSource.windows()
                print("listed in \(Int(Date().timeIntervalSince(t0) * 1000)) ms (first time, cold)")
                for _ in 1...3 {
                    let t1 = Date()
                    listed = await WindowSource.windows()
                    print("listed again in \(Int(Date().timeIntervalSince(t1) * 1000)) ms")
                }
                // VOLTE_LIST_AGAIN=<seconds>: wait, then list once more in this same process (to test across Spaces).
                if let wait = ProcessInfo.processInfo.environment["VOLTE_LIST_AGAIN"].flatMap(Double.init) {
                    try? await Task.sleep(for: .seconds(wait))
                    listed = await WindowSource.windows()
                    print("listed again after \(wait) s, on Spaces \(Spaces.currentSpaceIDs().sorted())")
                }
                let content = await WindowSource.shareableContent()
                for w in listed {
                    let sc = await WindowSource.preview(of: w, content: content) != nil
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
                print("preview: \(await WindowSource.preview(of: target, content: nil).map { "\($0.size)" } ?? "none")")
                WindowActivator.activate(target)
                try? await Task.sleep(for: .seconds(1.5))
                print("after: \(Spaces.currentSpaceIDs().sorted())")
                exit(0)
            }
            return
        }
        // For testing: `--switch-to <app>` switches to that app's first window here, then prints which app
        // owns the front window every 50 ms for a second.
        if let i = CommandLine.arguments.firstIndex(of: "--switch-to"), i + 1 < CommandLine.arguments.count {
            let name = CommandLine.arguments[i + 1]
            Task { @MainActor in
                guard let target = await WindowSource.windows().first(where: { $0.appName == name && $0.place == .here }) else { print("no \(name) window here"); exit(0) }
                let t0 = Date()
                WindowActivator.activate(target)
                var trace: [String] = []
                for _ in 0..<20 {
                    let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
                    let front = info.first { ($0[kCGWindowLayer as String] as? Int) == 0 && ($0[kCGWindowOwnerPID as String] as? pid_t) != ProcessInfo.processInfo.processIdentifier }
                    trace.append("\(Int(Date().timeIntervalSince(t0) * 1000)):\((front?[kCGWindowOwnerName as String] as? String ?? "?").prefix(7))")
                    try? await Task.sleep(for: .milliseconds(50))
                }
                print(trace.joined(separator: " "))
                exit(0)
            }
            return
        }
        // For testing: `--print-menu` prints the menu bar menu, then quits.
        if CommandLine.arguments.contains("--print-menu") {
            let menu = NSMenu()
            buildMenu(menu)
            for item in menu.items {
                print(item.isSeparatorItem ? "---" : item.view != nil ? item.title == "Highlight" ? "  Highlight: \(Settings.highlight)" : "  \(item.title): slider at \((item.view?.subviews.compactMap { $0 as? NSSlider }.first?.doubleValue ?? 0))" : item.isSectionHeader ? "[\(item.title)]" : "\(item.state == .on ? "✓" : " ") \(item.title)\(item.keyEquivalent.isEmpty ? "" : "  ⌘" + item.keyEquivalent.uppercased())")
            }
            exit(0)
        }
        #endif
        // One copy only: two would both install keyboard taps.
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0 != NSRunningApplication.current }
        if !others.isEmpty { NSApp.terminate(nil); return }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = Self.menuBarIcon()
        statusItem.button?.setAccessibilityLabel("Volte")

        let menu = NSMenu()
        menu.delegate = self
        buildMenu(menu)
        statusItem.menu = menu

        startHotkeyWhenAllowed()

        #if DEBUG
        // For testing: `open Volte.app --args --show-switcher` opens the switcher at launch.
        if CommandLine.arguments.contains("--show-switcher") { showSwitcher() }
        // For testing: `--snapshot <path>` also saves a picture of the open panel after 2 s.
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
            let path = CommandLine.arguments[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [controller] in
                Task { await controller.snapshotPanel(to: URL(fileURLWithPath: path)) }
            }
        }
        #endif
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
        if trusted && !hotkey.isRunning { hotkey.start() }
        if !trusted && hotkey.isRunning { hotkey.stop(); controller.cancel() }
        if trusted { hotkey.ensureEnabled() }
    }

    /// The menu: Open switcher, the three switches, permission lines only while one is missing, Quit.
    private func buildMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(item("Open switcher", #selector(showSwitcher)))
        menu.addItem(.separator())
        menu.addItem(item("Show minimised windows", #selector(toggleMinimised), on: Settings.showMinimised))
        menu.addItem(item("Show hidden apps", #selector(toggleHidden), on: Settings.showHidden))
        menu.addItem(item("Show app names", #selector(toggleAppNames), on: Settings.showAppNames))
        menu.addItem(.separator())
        menu.addItem(sliderItem("Size", value: Settings.tileSize, min: Settings.tileSizeRange.lowerBound, max: Settings.tileSizeRange.upperBound,
                                low: "square.grid.3x3", high: "square.grid.2x2", #selector(sizeChanged(_:))))
        menu.addItem(sliderItem("Frost", value: Settings.glassFrost, max: 1, low: "drop", high: "snowflake", #selector(frostChanged(_:))))
        menu.addItem(sliderItem("Darkness", value: Settings.glassDarkness, max: 0.6, low: "sun.max", high: "moon", #selector(darknessChanged(_:))))
        menu.addItem(highlightItem())
        menu.addItem(.separator())
        if !Permissions.accessibility || !Permissions.screenRecording {
            menu.addItem(.sectionHeader(title: "Needs your OK"))
            if !Permissions.accessibility { menu.addItem(item("Grant Accessibility…", #selector(requestAccessibility))) }
            if !Permissions.screenRecording { menu.addItem(item("Grant Screen Recording…", #selector(requestScreenRecording))) }
            menu.addItem(.separator())
        }
        menu.addItem(NSMenuItem(title: "Quit Volte", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    /// A labelled slider line in the menu, with a symbol at each end.
    private func sliderItem(_ title: String, value: Double, min: Double = 0, max: Double, low: String, high: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem()
        item.title = title
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 50))
        let label = NSTextField(labelWithString: title)
        label.font = .menuFont(ofSize: 0)
        label.frame = NSRect(x: 20, y: 28, width: 200, height: 18)
        let lowIcon = NSImageView(image: NSImage(systemSymbolName: low, accessibilityDescription: nil)!)
        lowIcon.frame = NSRect(x: 20, y: 6, width: 16, height: 16)
        lowIcon.contentTintColor = .secondaryLabelColor
        let highIcon = NSImageView(image: NSImage(systemSymbolName: high, accessibilityDescription: nil)!)
        highIcon.frame = NSRect(x: 206, y: 6, width: 16, height: 16)
        highIcon.contentTintColor = .secondaryLabelColor
        let slider = NSSlider(value: value, minValue: min, maxValue: max, target: self, action: action)
        slider.frame = NSRect(x: 42, y: 4, width: 158, height: 20)
        slider.controlSize = .small
        slider.setAccessibilityLabel(title)
        [label, lowIcon, highIcon, slider].forEach(view.addSubview)
        item.view = view
        return item
    }

    /// "Highlight", then a row of colour dots like System Settings' accent colours; the picked one has a ring.
    private func highlightItem() -> NSMenuItem {
        let item = NSMenuItem()
        item.title = "Highlight"
        let choices = Settings.highlightChoices
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 52))
        let label = NSTextField(labelWithString: "Highlight")
        label.font = .menuFont(ofSize: 0)
        label.frame = NSRect(x: 20, y: 30, width: 200, height: 18)
        view.addSubview(label)
        let size: CGFloat = 16, gap: CGFloat = 4.4
        for (i, choice) in choices.enumerated() {
            let dot = HighlightDot(frame: NSRect(x: 20 + CGFloat(i) * (size + gap), y: 6, width: size, height: size))
            dot.color = choice.id == "accent" ? nil : choice.color
            dot.picked = choice.id == Settings.highlight
            dot.toolTip = choice.name
            dot.setAccessibilityLabel(choice.name)
            dot.target = self
            dot.action = #selector(highlightPicked(_:))
            dot.identifier = NSUserInterfaceItemIdentifier(choice.id)
            view.addSubview(dot)
        }
        item.view = view
        return item
    }

    @objc private func highlightPicked(_ sender: NSControl) {
        guard let id = sender.identifier?.rawValue else { return }
        Settings.highlight = id
        sender.superview?.subviews.compactMap { $0 as? HighlightDot }.forEach { $0.picked = $0.identifier?.rawValue == id }
    }

    @objc private func sizeChanged(_ sender: NSSlider) { Settings.tileSize = sender.doubleValue }
    @objc private func frostChanged(_ sender: NSSlider) { Settings.glassFrost = sender.doubleValue }
    @objc private func darknessChanged(_ sender: NSSlider) { Settings.glassDarkness = sender.doubleValue }

    private func item(_ title: String, _ action: Selector, on: Bool? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        if let on { item.state = on ? .on : .off }
        return item
    }

    /// Opens the switcher without the shortcut; Esc or a click outside closes it, a click on a tile switches.
    @objc private func showSwitcher() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [controller] in controller.open(backwards: false) }
    }

    @objc private func toggleMinimised() {
        UserDefaults.standard.set(!Settings.showMinimised, forKey: Settings.showMinimisedKey)
    }

    @objc private func toggleHidden() {
        UserDefaults.standard.set(!Settings.showHidden, forKey: Settings.showHiddenKey)
    }

    @objc private func toggleAppNames() {
        UserDefaults.standard.set(!Settings.showAppNames, forKey: Settings.showAppNamesKey)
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
    func menuNeedsUpdate(_ menu: NSMenu) { buildMenu(menu) }
}

/// One colour dot in the menu's Highlight row. No colour means the Mac's accent colour, drawn as a rainbow ring.
final class HighlightDot: NSControl {
    var color: NSColor?
    var picked = false { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let inner = bounds.insetBy(dx: 2.5, dy: 2.5)
        if let color {
            color.setFill()
            NSBezierPath(ovalIn: inner).fill()
            NSColor.black.withAlphaComponent(0.15).setStroke()
            NSBezierPath(ovalIn: inner.insetBy(dx: 0.25, dy: 0.25)).stroke()
        } else {
            let colours: [NSColor] = [.systemRed, .systemOrange, .systemYellow, .systemGreen, .systemBlue, .systemPurple, .systemPink]
            let centre = NSPoint(x: inner.midX, y: inner.midY), r = inner.width / 2
            for (i, c) in colours.enumerated() {
                let path = NSBezierPath()
                path.move(to: centre)
                path.appendArc(withCenter: centre, radius: r, startAngle: CGFloat(i) * 360 / 7, endAngle: CGFloat(i + 1) * 360 / 7)
                path.close()
                c.setFill(); path.fill()
            }
        }
        if picked {
            NSColor.labelColor.setStroke()
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.75, dy: 0.75))
            ring.lineWidth = 1.5
            ring.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) { sendAction(action, to: target) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
