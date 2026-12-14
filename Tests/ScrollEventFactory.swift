import CoreGraphics

/// Builds real scroll events for tests. Nothing is posted, so no permission is needed.
enum ScrollEventFactory {
    /// A wheel-like event: line units, so `isContinuous == 0`, with the given deltas written in.
    static func wheel(vertical: AxisDelta, horizontal: AxisDelta = AxisDelta(line: 0, point: 0, fixed: 0)) -> CGEvent {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: 0, wheel2: 0, wheel3: 0)!
        vertical.write(to: event, axis: .vertical)
        horizontal.write(to: event, axis: .horizontal)
        return event
    }

    /// A trackpad-like event: pixel units come out with `isContinuous == 1` (spike scroll-fields).
    static func continuous(verticalPixels: Int32) -> CGEvent {
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: verticalPixels, wheel2: 0, wheel3: 0)!
    }

    static func deltas(_ event: CGEvent, _ axis: ScrollAxis) -> AxisDelta {
        AxisDelta(reading: event, axis: axis)
    }
}

extension AxisDelta {
    /// One slow notch, as Phase 0 logged it on the Keychron: line 1, point 1, fixed 0.10.
    static let oneNotch = AxisDelta(line: 1, point: 1, fixed: 0.1)
    /// A fast spin after macOS's own wheel acceleration: line 9, point 94, fixed 9.4.
    static let fastSpin = AxisDelta(line: 9, point: 94, fixed: 9.4)
}
