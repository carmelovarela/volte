import AppKit

/// Watches the keyboard for the switcher shortcut (Cmd+Tab) through an event tap.
/// Needs Accessibility. Swallows only the keys it uses, and their matching key-ups.
final class HotkeyMonitor {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private let controller: SwitcherController
    /// The held modifier that opens the switcher; releasing it switches.
    private let trigger: CGEventFlags = .maskCommand
    /// Keys whose key-down was swallowed, so their key-up (and repeats) are swallowed too, and nothing else's.
    private var swallowed = Set<Int64>()

    init(controller: SwitcherController) { self.controller = controller }

    var isRunning: Bool { tap != nil }

    /// Turns the tap back on if macOS switched it off and the notice was missed.
    func ensureEnabled() {
        guard let tap, !CGEvent.tapIsEnabled(tap: tap) else { return }
        log.notice("keyboard hook found off; switching it back on")
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1.rawValue)) }
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
            return monitor.handle(type, event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        return true
    }

    /// Removes the tap, e.g. when Accessibility is taken away while Volte runs.
    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        swallowed.removeAll()
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            log.notice("keyboard hook was switched off by macOS (\(type == .tapDisabledByTimeout ? "timeout" : "user input", privacy: .public)); switching it back on")
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            // A Cmd release may have been missed while the tap was off.
            DispatchQueue.main.async { [controller] in MainActor.assumeIsolated { controller.reconcileTrigger() } }
            return Unmanaged.passUnretained(event)
        }
        // The tap's run loop source is on the main run loop, so this runs on the main thread.
        return MainActor.assumeIsolated { () -> Unmanaged<CGEvent>? in
            let flags = event.flags
            let key = event.getIntegerValueField(.keyboardEventKeycode)
            let isOpen = controller.isOpen

            switch type {
            case .flagsChanged:
                if isOpen && controller.heldTrigger && !flags.contains(trigger) { later { $0.commit() } }
                return Unmanaged.passUnretained(event)

            case .keyDown:
                let triggerOnly = flags.contains(trigger) && !flags.contains(.maskAlternate) && !flags.contains(.maskControl)
                if key == Key.tab && triggerOnly {
                    swallowed.insert(key)
                    let back = flags.contains(.maskShift)
                    if isOpen { controller.step(back ? -1 : 1) } else { controller.open(backwards: back, heldTrigger: true) }
                    return nil
                }
                if !isOpen {
                    // Repeats of a key we swallowed (Esc held after cancelling) stay swallowed.
                    let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                    return isRepeat && swallowed.contains(key) ? nil : Unmanaged.passUnretained(event)
                }
                if key == Key.escape {
                    swallowed.insert(key)
                    controller.cancel()
                    return nil
                }
                // Until the panel is on screen, other keys go through, so a slow load never holds the keyboard.
                guard controller.isShown else { return Unmanaged.passUnretained(event) }
                switch key {
                case Key.returnKey: later { $0.commit() }
                case Key.left: controller.step(-1)
                case Key.right: controller.step(1)
                case Key.up: controller.step(-controller.columns)
                case Key.down: controller.step(controller.columns)
                default: break
                }
                swallowed.insert(key)
                return nil

            case .keyUp:
                return swallowed.remove(key) != nil ? nil : Unmanaged.passUnretained(event)

            default:
                return Unmanaged.passUnretained(event)
            }
        }
    }

    /// Runs after the tap callback returns, so slow work never stalls keyboard input.
    private func later(_ work: @escaping @MainActor (SwitcherController) -> Void) {
        DispatchQueue.main.async { [controller] in MainActor.assumeIsolated { work(controller) } }
    }

    private enum Key {
        static let tab: Int64 = 48, escape: Int64 = 53, returnKey: Int64 = 36
        static let left: Int64 = 123, right: Int64 = 124, down: Int64 = 125, up: Int64 = 126
    }
}
