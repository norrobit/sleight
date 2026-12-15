import Foundation

/// The config file's contents (PLAN §5.7): `global` settings and per-app `profiles` (2b).
///
/// Every key is optional when reading: a missing key takes its default. So an older file, or one
/// edited by hand, still loads, and new keys can be added without a migration.
struct SleightConfig: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int = SleightConfig.currentSchemaVersion
    var global = Global()
    /// Every profile in the file, in file order, including any that can't be read (2d).
    var profileEntries: [ProfileEntry] = []

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, global, profiles
    }

    /// The profiles that could be read, in file order. Everything that applies profiles uses
    /// this; only the Profiles window and saving look at `profileEntries`.
    ///
    /// Setting it replaces the readable profiles and keeps every unreadable one where it was:
    /// the new profiles fill the readable slots in order, any left over go at the end, and
    /// readable slots with nothing left to fill them are dropped.
    var profiles: [Profile] {
        get { profileEntries.compactMap(\.profile) }
        set {
            var remaining = newValue[...]
            var entries: [ProfileEntry] = []
            for entry in profileEntries {
                if case .unreadable = entry {
                    entries.append(entry)
                } else if let next = remaining.popFirst() {
                    entries.append(.readable(next))
                }
            }
            entries += remaining.map(ProfileEntry.readable)
            profileEntries = entries
        }
    }

    /// How many profiles in the file couldn't be read (typo, wrong value). They don't apply,
    /// but they're kept as written and saved back unchanged (2d; before, Sleight stopped writing).
    var skippedProfiles: Int {
        profileEntries.filter(\.isUnreadable).count
    }

    /// Settings for every app. Pointer acceleration isn't one of them any more: it's set per
    /// profile only, and everywhere else it's macOS's own setting (Grimm, 2026-12-15). An older
    /// file's `"pointer"` key is ignored and dropped on the next save.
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
        var smooth = Smooth()

        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let defaults = Scroll()
            reverseWheel = try c.decodeIfPresent(Bool.self, forKey: .reverseWheel) ?? defaults.reverseWheel
            smooth = (try? c.decodeIfPresent(Smooth.self, forKey: .smooth)) ?? Smooth()
        }
    }

    /// Smooth scrolling for the wheel (Phase 3, decisions 3A–3F). Off by default.
    /// `step` and `durationMs` are global only; a profile can only switch smoothing on or off.
    struct Smooth: Codable, Equatable, Sendable {
        var enabled = false
        /// Pixels one notch scrolls (the "step", 3A-a).
        var step = SmoothSettings.standard.step
        /// Milliseconds one notch's glide takes (the "speed", 3B-a).
        var durationMs = SmoothSettings.standard.duration * 1000

        /// Guard rails against a hand edit that would make scrolling useless. The sliders'
        /// own ranges are decided with the UI (3c).
        static let stepRange = 10.0...1000.0
        static let durationRange = 50.0...1000.0

        /// What the Smoother uses: the saved values, kept within the guard rails.
        var settings: SmoothSettings {
            SmoothSettings(step: step.clamped(to: Self.stepRange),
                           duration: durationMs.clamped(to: Self.durationRange) / 1000)
        }

        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let defaults = Smooth()
            enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled
            step = (try? c.decodeIfPresent(Double.self, forKey: .step)) ?? defaults.step
            durationMs = (try? c.decodeIfPresent(Double.self, forKey: .durationMs)) ?? defaults.durationMs
        }
    }

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        global = try c.decodeIfPresent(Global.self, forKey: .global) ?? Global()
        profileEntries = try Self.decodeProfiles(from: c)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encode(global, forKey: .global)
        try c.encode(profileEntries, forKey: .profiles)
    }

    /// Reads the profiles one by one. One that can't be read is kept as written and logged,
    /// instead of making the whole file unreadable: a typo in one profile shouldn't cost the others.
    ///
    /// Each element is first read as plain JSON (which can't fail for a file that parsed), then
    /// turned into a Profile. So a bad profile never leaves the list half-read.
    private static func decodeProfiles(from c: KeyedDecodingContainer<CodingKeys>) throws -> [ProfileEntry] {
        guard c.contains(.profiles) else { return [] }
        let raw = try c.decode([JSONValue].self, forKey: .profiles)
        return raw.enumerated().map { index, value in
            do {
                let data = try JSONEncoder().encode(value)
                return .readable(try JSONDecoder().decode(Profile.self, from: data))
            } catch {
                let reason = Self.describe(error)
                Log.config.error("Profile \(index + 1) in the config can't be read: \(reason, privacy: .public)")
                return .unreadable(raw: value, reason: reason)
            }
        }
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
        let smooth = global.scroll.smooth
        return ScrollSettings(reverse: global.scroll.reverseWheel, smooth: smooth.enabled ? smooth.settings : nil)
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        isFinite ? min(max(self, range.lowerBound), range.upperBound) : range.lowerBound
    }
}
