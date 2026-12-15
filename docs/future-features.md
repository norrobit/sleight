# Future features — Sleight

Ideas that were discussed and set aside for later, not planned work. Each says where it came from, so the reasoning can be found in docs/decisions.md. Moving one into PLAN.md is Grimm's call.

---

## Game Mode for native Mac apps

*From decision AA3, 15 Dec 2026 (Phase 2, Profiles window).*

Today the Game Mode switch only appears in a CrossOver game's profile. For native Mac apps:
- An app marked as a game in its Info.plist already gets full Game Mode from macOS, when it's in front and fullscreen. Sleight adds little there.
- An app not marked as a game (a Mac port missing the key, an emulator) gets nothing from macOS. Sleight could force Game Mode while it runs (the 2c mechanism, `gamepolicyctl`): the system-wide half only (background work paused, Bluetooth and Wi-Fi in console mode), not the per-game half.

The option considered (AA2): show the switch only for unmarked native apps, meaning forced system-wide Game Mode, and a grey note for marked games ("macOS turns on Game Mode for this game by itself"). A launcher for native apps was not considered workable: running an app's binary from another bundle tends to break how it finds its own files (untested).

## Global "lite gaming mode"

*Floated during 2c, 15 Dec 2026; not adopted.*

Forced (system-wide) Game Mode switched on by hand, with no game attached. Rejected because a switch for it would promise more than it gives; Game Mode belongs to a game profile. Revisit only if a real need shows up.

**Note (decision GG1, 15 Dec 2026):** Sleight no longer forces Game Mode at all; 2c's forcing code was removed. This feature would need it back: it's in git at commit 4947e71 (`Core/GameModeController.swift`, StateGuard's `holdGameMode`/`releaseGameMode`/`dropGameModeIfChangedElsewhere`). StateGuard still restores a leftover Game Mode entry, and `Guard/GameModeTool.swift` still reads and sets the policy.
