import CoreGraphics

/// Decides what happens to one scroll event. Kept apart from the tap so it can be unit-tested
/// on real events without an event tap or any permission.
enum ScrollRouter {
    enum Outcome: Equatable {
        /// Sleight posted this event itself: left alone (hard rule 4).
        case ignoredSynthetic
        /// Trackpad / Magic Mouse: left alone (hard rule 3).
        case ignoredContinuous
        /// Wheel event, but reversing is switched off.
        case ignoredInactive
        /// Wheel event, reversed in place.
        case reversed
        /// Wheel event, handed to the Smoother (reversed there if reverse is on). The tap
        /// swallows the original; the Smoother posts the glide.
        case smoothed
    }

    /// `smoother` is nil in tests, and if the tap has none: then smoothing is skipped and the
    /// event is only reversed.
    @discardableResult
    static func route(_ event: CGEvent, settings: ScrollSettings, smoother: NotchSink? = nil) -> Outcome {
        if SyntheticEvent.isTagged(event) { return .ignoredSynthetic }
        guard DeviceClassifier.source(of: event) == .wheel else { return .ignoredContinuous }
        if let smooth = settings.smooth, let smoother,
           smoother.take(event, reverse: settings.reverse, settings: smooth) {
            return .smoothed
        }
        guard settings.reverse else { return .ignoredInactive }
        Reverser.reverse(event)
        return .reversed
    }
}
