/// The config file's contents (PLAN §5.7): `global.scroll` (Phase 1) and `global.pointer` (2a).
/// Profiles come in 2b.
///
/// Every key is optional when reading: a missing key takes its default. So an older file, or one
/// edited by hand, still loads, and new keys can be added without a migration.
struct SleightConfig: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int = SleightConfig.currentSchemaVersion
    var global = Global()

    struct Global: Codable, Equatable, Sendable {
        var scroll = Scroll()
        var pointer = Pointer()

        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            scroll = try c.decodeIfPresent(Scroll.self, forKey: .scroll) ?? Scroll()
            pointer = try c.decodeIfPresent(Pointer.self, forKey: .pointer) ?? Pointer()
        }
    }

    struct Pointer: Codable, Equatable, Sendable {
        /// The menu's "Pointer Acceleration" toggle (decision A1, 2026-12-15): a Sleight setting,
        /// applied while Sleight runs and restored when it quits.
        var acceleration: AccelerationSetting = .system

        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            // An unknown value (typo, newer build) falls back to "don't touch", never to a guess.
            let raw = try c.decodeIfPresent(String.self, forKey: .acceleration)
            acceleration = raw.flatMap(AccelerationSetting.init(rawValue:)) ?? .system
        }
    }

    struct Scroll: Codable, Equatable, Sendable {
        /// Flip the mouse wheel's direction, vertical and horizontal together.
        /// On by default: it's what Sleight is for.
        var reverseWheel = true

        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let defaults = Scroll()
            reverseWheel = try c.decodeIfPresent(Bool.self, forKey: .reverseWheel) ?? defaults.reverseWheel
        }
    }

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        global = try c.decodeIfPresent(Global.self, forKey: .global) ?? Global()
    }
}

/// What Sleight does with pointer acceleration.
enum AccelerationSetting: String, Codable, Equatable, Sendable {
    /// Leave it as the user has it in System Settings.
    case system
    /// Hold it on / off while Sleight runs.
    case on, off

    init(_ acceleration: Acceleration) {
        self = acceleration == .on ? .on : .off
    }

    /// The value to hold, or nil for "don't touch".
    var held: Acceleration? {
        switch self {
        case .system: nil
        case .on: .on
        case .off: .off
        }
    }
}

extension SleightConfig {
    /// What the scroll tap needs from the config.
    var scrollSettings: ScrollSettings {
        ScrollSettings(reverse: global.scroll.reverseWheel)
    }
}
