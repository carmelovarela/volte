import AppKit
import ApplicationServices

/// Windows on other Spaces, and jumping to them. macOS has no public API for either, so this
/// uses the window server's private calls, the same ones other switchers use. They are looked up
/// at run time: if a macOS update removes one, Volte keeps working on the current Space only.
enum Spaces {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CopyDisplaySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias CopySpacesForWindows = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias ProcessForPID = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
    private typealias SetFrontProcess = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UInt32, UInt32) -> CGError
    private typealias PostEventRecord = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>) -> CGError

    private static let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

    private static func symbol<T>(_ name: String, _ type: T.Type) -> T? {
        guard let pointer = dlsym(skyLight ?? UnsafeMutableRawPointer(bitPattern: -2), name) ?? dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)
        else { return nil }
        return unsafeBitCast(pointer, to: type)
    }

    private static let mainConnection = symbol("SLSMainConnectionID", MainConnection.self) ?? symbol("CGSMainConnectionID", MainConnection.self)
    private static let copyDisplaySpaces = symbol("SLSCopyManagedDisplaySpaces", CopyDisplaySpaces.self)
    private static let copySpacesForWindows = symbol("SLSCopySpacesForWindows", CopySpacesForWindows.self)
    private static let processForPID = symbol("GetProcessForPID", ProcessForPID.self)
    private static let setFrontProcess = symbol("_SLPSSetFrontProcessWithOptions", SetFrontProcess.self)
    private static let postEventRecord = symbol("SLPSPostEventRecordTo", PostEventRecord.self)

    /// Which private calls were found, for testing.
    static var report: String {
        "connection \(mainConnection != nil), displaySpaces \(copyDisplaySpaces != nil), spacesForWindows \(copySpacesForWindows != nil), processForPID \(processForPID != nil), setFront \(setFrontProcess != nil), postEvent \(postEventRecord != nil), capture \(captureWindows != nil)"
    }

    private typealias CaptureWindows = @convention(c) (Int32, UnsafeMutablePointer<CGWindowID>, UInt32, UInt32) -> Unmanaged<CFArray>?
    private static let captureWindows = symbol("SLSHWCaptureWindowList", CaptureWindows.self) ?? symbol("CGSHWCaptureWindowList", CaptureWindows.self)

    /// A picture of one window straight from the window server. Works for windows on other Spaces,
    /// which ScreenCaptureKit can't see. Needs Screen Recording.
    static func capture(window: CGWindowID) -> CGImage? {
        guard let mainConnection, let captureWindows else { return nil }
        var id = window
        // Ignore the screen's clip shape (1 << 11) and use the window's own resolution (1 << 9).
        guard let images = captureWindows(mainConnection(), &id, 1, (1 << 11) | (1 << 9))?.takeRetainedValue() as? [CGImage] else { return nil }
        return images.first
    }

    /// True when Volte can list windows on other Spaces.
    static var available: Bool { mainConnection != nil && copyDisplaySpaces != nil && copySpacesForWindows != nil }

    /// The Spaces showing right now, one per display.
    static func currentSpaceIDs() -> Set<UInt64> {
        guard let mainConnection, let copyDisplaySpaces,
              let displays = copyDisplaySpaces(mainConnection())?.takeRetainedValue() as? [[String: Any]] else { return [] }
        var ids = Set<UInt64>()
        for display in displays {
            if let current = display["Current Space"] as? [String: Any], let id = current["id64"] as? UInt64 { ids.insert(id) }
        }
        return ids
    }

    /// The Spaces a window is on: usually one, every Space for a window set to appear on all of them.
    static func spaces(of window: CGWindowID) -> Set<UInt64> {
        guard let mainConnection, let copySpacesForWindows,
              let ids = copySpacesForWindows(mainConnection(), 0x7, [NSNumber(value: window)] as CFArray)?.takeRetainedValue() as? [NSNumber]
        else { return [] }
        return Set(ids.map(\.uint64Value))
    }

    /// Brings one window to the front and makes it key, which takes the screen to its Space.
    /// Returns false when the private calls are missing, so the caller can fall back.
    @discardableResult
    static func focus(window: CGWindowID, pid: pid_t) -> Bool {
        guard let processForPID, let setFrontProcess, let postEventRecord else { return false }
        var psn = ProcessSerialNumber()
        let psnStatus = processForPID(pid, &psn)
        guard psnStatus == noErr else { log.notice("focus: GetProcessForPID failed \(psnStatus, privacy: .public)"); return false }
        // 0x200: the switch comes from the user, so macOS moves to the window's Space.
        let front = setFrontProcess(&psn, window, 0x200)
        log.notice("focus \(window, privacy: .public): set front process \(front.rawValue, privacy: .public)")
        guard front == .success else { return false }
        // Two window-server events that make this exact window the key window.
        var bytes = [UInt8](repeating: 0, count: 0xf8)
        bytes[0x04] = 0xf8
        bytes[0x3a] = 0x10
        withUnsafeBytes(of: window.littleEndian) { for (i, b) in $0.enumerated() { bytes[0x3c + i] = b } }
        for i in 0x20..<0x30 { bytes[i] = 0xff }
        bytes[0x08] = 0x01
        _ = postEventRecord(&psn, &bytes)
        bytes[0x08] = 0x02
        _ = postEventRecord(&psn, &bytes)
        return true
    }
}
