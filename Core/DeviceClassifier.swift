import CoreGraphics

/// Where a scroll event came from, as far as Sleight cares.
enum ScrollSource: Equatable, Sendable {
    /// A notched mouse wheel. Sleight may reverse (and later smooth) these.
    case wheel
    /// A trackpad, Magic Mouse or anything else that scrolls continuously. Never touched (hard rule 3).
    case continuous
}

/// Tells wheel scrolls from trackpad scrolls.
///
/// Rule verified in Phase 0 (docs/decisions.md, "Scroll fields"): wheel events have
/// `isContinuous == 0` and no phases; every trackpad event, momentum included, has `isContinuous == 1`.
enum DeviceClassifier {
    static func source(isContinuousField value: Int64) -> ScrollSource {
        value == 0 ? .wheel : .continuous
    }

    static func source(of event: CGEvent) -> ScrollSource {
        source(isContinuousField: event.getIntegerValueField(.scrollWheelEventIsContinuous))
    }
}
