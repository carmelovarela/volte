import AppKit

/// Watches the keyboard for the switcher shortcut (Option+Tab for v1) through an event tap.
/// Needs Accessibility. Swallows the keys it uses so the frontmost app never sees them.
final class HotkeyMonitor {
    private var tap: CFMachPort?
    private let controller: SwitcherController
    /// The held modifier that opens the switcher; releasing it switches.
    private let trigger: CGEventFlags = .maskAlternate

    init(controller: SwitcherController) { self.controller = controller }

    var isRunning: Bool { tap != nil }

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
        return true
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        return MainActor.assumeIsolated { () -> Unmanaged<CGEvent>? in
            let flags = event.flags
            let key = event.getIntegerValueField(.keyboardEventKeycode)
            let isOpen = controller.isOpen

            switch type {
            case .flagsChanged:
                if isOpen && !flags.contains(trigger) { controller.commit() }
                return Unmanaged.passUnretained(event)

            case .keyDown:
                let triggerOnly = flags.contains(trigger) && !flags.contains(.maskCommand) && !flags.contains(.maskControl)
                if key == Key.tab && triggerOnly {
                    let back = flags.contains(.maskShift)
                    isOpen ? controller.step(back ? -1 : 1) : controller.open(backwards: back)
                    return nil
                }
                guard isOpen else { return Unmanaged.passUnretained(event) }
                switch key {
                case Key.escape: controller.cancel()
                case Key.returnKey: controller.commit()
                case Key.left: controller.step(-1)
                case Key.right: controller.step(1)
                case Key.up: controller.step(-controller.columns)
                case Key.down: controller.step(controller.columns)
                default: break
                }
                return nil

            case .keyUp:
                return isOpen ? nil : Unmanaged.passUnretained(event)

            default:
                return Unmanaged.passUnretained(event)
            }
        }
    }

    private enum Key {
        static let tab: Int64 = 48, escape: Int64 = 53, returnKey: Int64 = 36
        static let left: Int64 = 123, right: Int64 = 124, down: Int64 = 125, up: Int64 = 126
    }
}
