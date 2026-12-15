/// One per-app profile (PLAN §5.7), written by hand in config.json until the Phase 4 editor
/// (decision F1, 2026-12-15). Example:
///
///     { "name": "Counter-Strike 2",
///       "match": { "executableName": "cs2.exe" },
///       "whileFront": { "pointer": { "acceleration": "off", "enforce": true },
///                       "scroll":  { "reverse": true, "smooth": false } },
///       "whileRunning": { "gameMode": true },
///       "launcher": { "bottle": "Steam CS", "exe": "C:\\…\\cs2.exe", … } }
///
/// Any setting left out follows the global setting. Reading is strict inside a profile: a wrong
/// value makes the profile unreadable (it's then skipped, and Sleight stops writing the file),
/// rather than quietly meaning something else.
struct Profile: Codable, Equatable, Sendable {
    var name: String?
    /// The profile's on/off switch (decision EE1, 2026-12-15). nil means on; only "off" is saved,
    /// as `"enabled": false`. An off profile doesn't apply, but still counts as the app's profile
    /// (one per app), and its launcher keeps working (FF1).
    var enabled: Bool?
    var match: Match
    var whileFront = WhileFront()
    var whileRunning = WhileRunning()
    /// How to start the game, learned from its first normal run (decision N2, 2e). Kept when
    /// Game Mode is turned off, so turning it back on makes the launcher again at once.
    var launcher: LaunchDetails?

    var isEnabled: Bool { enabled ?? true }

    /// Shown in the menu ("Profile: …").
    var displayName: String {
        name ?? match.executableName ?? match.bundleID ?? "Unnamed profile"
    }

    /// Which app the profile is for. At least one of the two must be set.
    struct Match: Codable, Equatable, Sendable {
        /// e.g. `com.apple.Safari`. Compared ignoring case.
        var bundleID: String?
        /// The executable's file name, for apps without a bundle ID, such as Windows games under
        /// CrossOver (`cs2.exe`, docs/decisions.md 2026-12-14). Compared ignoring case.
        var executableName: String?

        init(bundleID: String? = nil, executableName: String? = nil) {
            self.bundleID = bundleID
            self.executableName = executableName
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            bundleID = try c.decodeIfPresent(String.self, forKey: .bundleID).flatMap(Self.nonEmpty)
            executableName = try c.decodeIfPresent(String.self, forKey: .executableName).flatMap(Self.nonEmpty)
            guard bundleID != nil || executableName != nil else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                    debugDescription: "match needs bundleID or executableName"))
            }
        }

        private static func nonEmpty(_ text: String) -> String? {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    /// Settings that apply while the app is in front.
    struct WhileFront: Codable, Equatable, Sendable {
        var pointer = PointerRule()
        var scroll = ScrollRule()

        private enum CodingKeys: String, CodingKey { case pointer, scroll }

        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            pointer = try c.decodeIfPresent(PointerRule.self, forKey: .pointer) ?? PointerRule()
            scroll = try c.decodeIfPresent(ScrollRule.self, forKey: .scroll) ?? ScrollRule()
        }

        /// Leaves out empty parts, so a saved file stays as short as the user wrote it.
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            if pointer != PointerRule() { try c.encode(pointer, forKey: .pointer) }
            if scroll != ScrollRule() { try c.encode(scroll, forKey: .scroll) }
        }
    }

    struct PointerRule: Codable, Equatable, Sendable {
        /// nil: leave macOS's own setting alone (there's no Sleight-wide setting any more,
        /// docs/decisions.md 2026-12-15).
        var acceleration: Acceleration?
        /// Put the profile's value back if anything changes it while the app is in front
        /// (decision G1). nil means the default: on.
        var enforce: Bool?

        var enforces: Bool { acceleration != nil && (enforce ?? true) }
    }

    struct ScrollRule: Codable, Equatable, Sendable {
        /// nil: follow the global "Reverse mouse wheel".
        var reverse: Bool?
        /// nil: follow the global smooth setting. Acts since Phase 3b; editable in the UI from 3c.
        var smooth: Bool?
    }

    /// Settings that apply while the app runs, front or not (2c).
    struct WhileRunning: Codable, Equatable, Sendable {
        /// Game Mode for this game: it comes from the game's launcher (2e), and only when the game
        /// is started from it. Sleight never forces Game Mode (decision GG1, 2026-12-15).
        /// Offered for CrossOver games only (AA3). nil/false: no launcher.
        var gameMode: Bool?
    }

    // Written out because this type both reads and writes itself; Swift then doesn't generate it.
    private enum CodingKeys: String, CodingKey { case name, enabled, match, whileFront, whileRunning, launcher }

    init(name: String? = nil, match: Match, whileFront: WhileFront = WhileFront()) {
        self.name = name
        self.match = match
        self.whileFront = whileFront
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled)
        match = try c.decode(Match.self, forKey: .match)
        whileFront = try c.decodeIfPresent(WhileFront.self, forKey: .whileFront) ?? WhileFront()
        whileRunning = try c.decodeIfPresent(WhileRunning.self, forKey: .whileRunning) ?? WhileRunning()
        launcher = try c.decodeIfPresent(LaunchDetails.self, forKey: .launcher)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(name, forKey: .name)
        if !isEnabled { try c.encode(false, forKey: .enabled) }   // "on" is the default: left out
        try c.encode(match, forKey: .match)
        if whileFront != WhileFront() { try c.encode(whileFront, forKey: .whileFront) }
        if whileRunning != WhileRunning() { try c.encode(whileRunning, forKey: .whileRunning) }
        try c.encodeIfPresent(launcher, forKey: .launcher)
    }
}
