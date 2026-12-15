import CoreGraphics

/// What the tap needs to know for each scroll event: the config's `global.scroll`, with the
/// front app's profile applied (ProfileEngine).
struct ScrollSettings: Equatable, Sendable {
    /// Flip the wheel's direction, both axes (decided 2026-12-14: one switch, like macOS's own
    /// natural-scrolling switch, which also covers both axes).
    var reverse: Bool
    /// Smooth the wheel with these settings; nil while smoothing is off.
    var smooth: SmoothSettings? = nil
}

/// The two scroll axes, and the three event fields that carry each one.
enum ScrollAxis: CaseIterable, Sendable {
    case vertical, horizontal

    /// Whole lines (the classic wheel unit).
    var lineField: CGEventField {
        self == .vertical ? .scrollWheelEventDeltaAxis1 : .scrollWheelEventDeltaAxis2
    }
    /// Pixels.
    var pointField: CGEventField {
        self == .vertical ? .scrollWheelEventPointDeltaAxis1 : .scrollWheelEventPointDeltaAxis2
    }
    /// Fractional lines.
    var fixedField: CGEventField {
        self == .vertical ? .scrollWheelEventFixedPtDeltaAxis1 : .scrollWheelEventFixedPtDeltaAxis2
    }
}

/// One axis of a scroll event, in all three representations. Apps read different ones
/// (some lines, some pixels), so all three must change together or apps would disagree.
struct AxisDelta: Equatable, Sendable {
    var line: Int64
    var point: Int64
    var fixed: Double

    static let zero = AxisDelta(line: 0, point: 0, fixed: 0)

    func negated() -> AxisDelta {
        AxisDelta(line: -line, point: -point, fixed: -fixed)
    }

    init(line: Int64, point: Int64, fixed: Double) {
        self.line = line
        self.point = point
        self.fixed = fixed
    }

    init(reading event: CGEvent, axis: ScrollAxis) {
        line = event.getIntegerValueField(axis.lineField)
        point = event.getIntegerValueField(axis.pointField)
        fixed = event.getDoubleValueField(axis.fixedField)
    }

    /// Writes this delta into the event.
    ///
    /// Order matters: writing the line field makes CoreGraphics recompute point and fixed from it
    /// with its own conversion (spike `scroll-fields`, docs/decisions.md). So line goes first,
    /// then point and fixed overwrite the recomputed values with the exact ones.
    func write(to event: CGEvent, axis: ScrollAxis) {
        event.setIntegerValueField(axis.lineField, value: line)
        event.setIntegerValueField(axis.pointField, value: point)
        event.setDoubleValueField(axis.fixedField, value: fixed)
    }
}

/// Flips the scroll direction of a wheel event.
enum Reverser {
    /// Edits the event in place, both axes. An axis with no movement isn't written at all.
    /// The caller has already made sure this is a wheel event (see `ScrollRouter`).
    static func reverse(_ event: CGEvent) {
        for axis in ScrollAxis.allCases {
            let delta = AxisDelta(reading: event, axis: axis)
            guard delta != .zero else { continue }
            delta.negated().write(to: event, axis: axis)
        }
    }
}
