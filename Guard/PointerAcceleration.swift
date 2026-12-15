import IOKit.hid

/// Pointer acceleration as the System Settings switch shows it.
enum Acceleration: String, Codable, Equatable, Sendable {
    case on, off

    var toggled: Acceleration { self == .on ? .off : .on }
}

/// Reads and sets macOS pointer acceleration **live**, through the same legacy HID parameter the
/// System Settings switch uses (docs/decisions.md, 2026-12-14): `HIDUseLinearScalingMouseAcceleration`,
/// where 1 = linear (acceleration off) and 0 = accelerated (on).
///
/// It never writes the saved preference key `com.apple.mouse.linear` (decision D, 2026-12-15):
/// Sleight's changes are temporary, so after a restart the user's own saved choice comes back
/// by itself, even if Sleight crashed.
///
/// The API (`NXOpenEventStatus`, `IOHIDGet/SetParameter`) is public but deprecated, so the compiler
/// warns about it. It's still what Apple's own Mouse pane calls on macOS 27. Kept in this one file
/// so it's easy to replace. Both functions return nil/false on any failure: the caller then shows
/// the feature as unavailable (hard rule 7).
enum PointerAcceleration {
    // Computed rather than stored: a stored CFString constant isn't Sendable in Swift 6.
    private static var key: CFString { "HIDUseLinearScalingMouseAcceleration" as CFString }

    static func read() -> Acceleration? {
        let handle = NXOpenEventStatus()
        guard handle != 0 else { return nil }
        defer { NXCloseEventStatus(handle) }

        var value: Int32 = -1
        var actualSize: IOByteCount = 0
        let result = IOHIDGetParameter(handle, key, IOByteCount(MemoryLayout<Int32>.size), &value, &actualSize)
        guard result == KERN_SUCCESS else { return nil }
        switch value {
        case 1: return .off
        case 0: return .on
        default: return nil   // a value we don't understand: don't guess
        }
    }

    static func write(_ acceleration: Acceleration) -> Bool {
        let handle = NXOpenEventStatus()
        guard handle != 0 else { return false }
        defer { NXCloseEventStatus(handle) }

        var value: Int32 = acceleration == .off ? 1 : 0
        let result = IOHIDSetParameter(handle, key, &value, IOByteCount(MemoryLayout<Int32>.size))
        return result == KERN_SUCCESS
    }
}
