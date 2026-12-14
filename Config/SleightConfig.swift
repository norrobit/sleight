/// The config file's contents (PLAN §5.7). Phase 1 holds only `global.scroll`; Phase 2 adds
/// pointer settings and profiles.
///
/// Every key is optional when reading: a missing key takes its default. So an older file, or one
/// edited by hand, still loads, and new keys can be added without a migration.
struct SleightConfig: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int = SleightConfig.currentSchemaVersion
    var global = Global()

    struct Global: Codable, Equatable, Sendable {
        var scroll = Scroll()

        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            scroll = try c.decodeIfPresent(Scroll.self, forKey: .scroll) ?? Scroll()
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

extension SleightConfig {
    /// What the scroll tap needs from the config.
    var scrollSettings: ScrollSettings {
        ScrollSettings(reverse: global.scroll.reverseWheel)
    }
}
