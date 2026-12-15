import CoreGraphics

/// Marks events that Sleight posts itself, so the tap never processes its own output (hard rule 4).
///
/// The Reverser edits events in place; the Smoother (Phase 3) posts new ones, all tagged, so it
/// can't create a feedback loop.
enum SyntheticEvent {
    /// Written into the event-source user-data field of every event Sleight posts.
    /// The value is "SLEIGHT" in ASCII: unlikely to collide with another app's tag.
    static let tag: Int64 = 0x534C_4549_4748_54

    static func isTagged(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == tag
    }

    static func tag(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: tag)
    }
}
