/// The config file's contents (PLAN §5.7): `global` settings and per-app `profiles` (2b).
///
/// Every key is optional when reading: a missing key takes its default. So an older file, or one
/// edited by hand, still loads, and new keys can be added without a migration.
struct SleightConfig: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int = SleightConfig.currentSchemaVersion
    var global = Global()
    var profiles: [Profile] = []

    /// How many profiles in the file couldn't be read (typo, wrong value) and were skipped.
    /// Not saved. While it's above zero, ConfigStore won't write the file, so a skipped profile
    /// is never silently dropped from the user's file (decision F1, 2026-12-15).
    var skippedProfiles = 0

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, global, profiles
    }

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
        var smooth = Smooth()

        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let defaults = Scroll()
            reverseWheel = try c.decodeIfPresent(Bool.self, forKey: .reverseWheel) ?? defaults.reverseWheel
            smooth = (try? c.decodeIfPresent(Smooth.self, forKey: .smooth)) ?? Smooth()
        }
    }

    /// Smooth scrolling. A placeholder until Phase 3 builds the Smoother (decided 2026-12-15):
    /// saved, shown greyed out in Settings, and does nothing yet. Phase 3 adds speed and step.
    struct Smooth: Codable, Equatable, Sendable {
        var enabled = false

        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        }
    }

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        global = try c.decodeIfPresent(Global.self, forKey: .global) ?? Global()
        (profiles, skippedProfiles) = try Self.decodeProfiles(from: c)
    }

    /// Reads the profiles one by one. One that can't be read is skipped and counted, instead of
    /// making the whole file unreadable: a typo in one profile shouldn't cost the others.
    private static func decodeProfiles(from c: KeyedDecodingContainer<CodingKeys>) throws -> ([Profile], Int) {
        guard c.contains(.profiles) else { return ([], 0) }
        var list = try c.nestedUnkeyedContainer(forKey: .profiles)
        var profiles: [Profile] = []
        var skipped = 0
        while !list.isAtEnd {
            let index = list.currentIndex
            do {
                profiles.append(try list.decode(Profile.self))
                continue
            } catch {
                Log.config.error("Profile \(index + 1) in the config can't be read, skipped: \(Self.describe(error), privacy: .public)")
            }
            // A failed decode doesn't move past the element. Step over it: `null` needs
            // decodeNil, anything else SkipElement.
            skipped += 1
            if (try? list.decodeNil()) != true {
                _ = try? list.decode(SkipElement.self)
            }
            if list.currentIndex == index { break }   // couldn't step over it: stop, never loop
        }
        return (profiles, skipped)
    }

    /// A short reason for the log, e.g. "match: match needs bundleID or executableName" or
    /// "whileFront.pointer.acceleration: wrong value".
    private static func describe(_ error: Error) -> String {
        guard let error = error as? DecodingError else { return error.localizedDescription }
        let (context, what): (DecodingError.Context, String) = switch error {
        case .dataCorrupted(let c): (c, c.debugDescription)
        case .keyNotFound(let key, let c): (c, "missing \(key.stringValue)")
        case .typeMismatch(_, let c): (c, "wrong type")
        case .valueNotFound(_, let c): (c, "missing value")
        @unknown default: (DecodingError.Context(codingPath: [], debugDescription: ""), "unreadable")
        }
        let path = context.codingPath.map(\.stringValue).filter { Int($0) == nil && !$0.hasPrefix("Index") }
        return path.isEmpty ? what : "\(path.joined(separator: ".")): \(what)"
    }

    private struct SkipElement: Decodable {
        init(from decoder: Decoder) throws {}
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
