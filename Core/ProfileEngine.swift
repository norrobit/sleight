/// What applies right now, worked out from the config and the app in front (PLAN §5, ProfileEngine).
///
/// A pure function with no side effects, so every rule here is unit-tested. AppModel applies the
/// result (StateGuard for acceleration, the tap's settings for scrolling).
///
/// Precedence (approved 2026-12-15): active profile > manual setting > the system's own value.
/// A setting the profile leaves out follows the global/manual setting.
enum ProfileEngine {
    struct Effective: Equatable, Sendable {
        /// The profile in control, or nil.
        var profileName: String?

        var acceleration: AccelerationSetting
        /// Put the acceleration back if anything changes it (decision G1). Only ever true while
        /// a profile sets acceleration.
        var enforceAcceleration: Bool
        var reverse: Bool
        /// Placeholder until Phase 3; carried so profiles are already right when it lands.
        var smooth: Bool

        /// Which settings the profile sets: the menu greys these out (decision E1).
        var profileSetsAcceleration: Bool
        var profileSetsReverse: Bool
        var profileSetsSmooth: Bool
    }

    static func resolve(_ config: SleightConfig, front: FrontApp?) -> Effective {
        // A profile switched off doesn't apply (decision EE1): as if it weren't there.
        let active = config.profiles.filter(\.isEnabled)
        let profile = front.flatMap { matchingProfile(in: active, for: $0) }
        let rules = profile?.whileFront
        let profileAcceleration = rules?.pointer.acceleration
        return Effective(
            profileName: profile?.displayName,
            acceleration: profileAcceleration.map(AccelerationSetting.init) ?? config.global.pointer.acceleration,
            enforceAcceleration: rules?.pointer.enforces ?? false,
            reverse: rules?.scroll.reverse ?? config.global.scroll.reverseWheel,
            smooth: rules?.scroll.smooth ?? config.global.scroll.smooth.enabled,
            profileSetsAcceleration: profileAcceleration != nil,
            profileSetsReverse: rules?.scroll.reverse != nil,
            profileSetsSmooth: rules?.scroll.smooth != nil
        )
    }

    /// The first profile, in file order, whose bundle ID or executable name matches the app.
    /// Both compared ignoring case.
    static func matchingProfile(in profiles: [Profile], for app: FrontApp) -> Profile? {
        profiles.first { profile in
            if let wanted = profile.match.bundleID, let actual = app.bundleID,
               wanted.caseInsensitiveCompare(actual) == .orderedSame {
                return true
            }
            if let wanted = profile.match.executableName, let actual = app.executableName,
               wanted.caseInsensitiveCompare(actual) == .orderedSame {
                return true
            }
            return false
        }
    }
}
