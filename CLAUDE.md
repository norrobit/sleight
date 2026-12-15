# CLAUDE.md — Sleight

Sleight is a native macOS menu bar utility: reverse the mouse wheel without touching the trackpad, smooth scrolling for wheel mice, and per-app profiles that switch pointer acceleration, and Game Mode for CrossOver/Wine games through per-game launchers. Part of the Grimm Workshop. GPL-3.0.

**Read `PLAN.md` before any work.** It holds the research, architecture and phases. Decisions made during the build go in `docs/decisions.md`. That file plus PLAN.md are the record; update them, don't let chat be the only place a decision lives.

## Stack
- Swift, Xcode project. AppKit menu bar (`NSStatusItem`, `LSUIElement`), SwiftUI for settings.
- macOS 14+ deployment target; developed on macOS 26, Apple silicon.
- Not sandboxed; hardened runtime on; needs Accessibility permission.
- No third-party dependencies unless discussed first.

## Where things live
- `App/` menu bar, settings UI · `Core/` all system-level logic (see PLAN.md §5) · `Config/` JSON config store
- `Guard/` crash-safe state (StateGuard journal, restore, the low-level setters it needs), compiled into both the app and the watchdog · `Watchdog/` the `SleightGuard` helper (embedded in `Contents/Helpers/`)
- `LaunchKit/` what Sleight and a game's launcher share (launch details, reports, paths, Steam's ready rule), compiled into the app, the tests and the launcher · `Launcher/` the `SleightLauncher` program inside each game's Game Mode launcher (embedded in `Contents/Helpers/`)
- `spikes/` throwaway Phase 0 experiments, never imported by the app
- `docs/decisions.md` decision log · `docs/next-session.md` where the last session stopped (read it first) · `docs/screenshots.md` how to render the UI for review · `THIRD_PARTY_NOTICES.md` credits and licenses

## Hard rules
1. **Never leave the system changed.** Any system-wide change (pointer acceleration, Game Mode) goes through StateGuard: journal the original value *before* applying, restore on quit, and restore on next launch after a crash. No exceptions, no shortcuts "for now".
2. **Game Mode restores to its previous state (normally auto), never to "off".**
3. **Never touch trackpad/continuous scroll events** in Reverser or Smoother. Only non-continuous wheel events.
4. **Tag synthetic events** and ignore them in the tap.
5. **Event tap callback stays minimal**: no I/O, no allocation-heavy work, no blocking. Re-enable the tap on timeout/user-input disable events.
6. **Licensing:** LinearMouse (MIT) may be studied and adapted with attribution added to `THIRD_PARTY_NOTICES.md` in the same change. **Mos is CC BY-NC 4.0: never copy or closely port its code.**
7. **Optional features fail soft:** if `gamepolicyctl`/Xcode is missing or a mechanism fails, the feature shows as unavailable in the UI. It never crashes or nags.
8. Unverified API behaviour (private keys, undocumented fields, `gamepolicyctl` flags) is confirmed in `spikes/` and logged in `docs/decisions.md` before it's used in `Core/`.

## Workflow
- Work phase by phase as in PLAN.md; don't start the next phase until the current one's "done when" passes.
- Before building, explain the approach and the reasoning; Grimm reviews architecture calls. Once a plan is approved, run it without asking at each step.
- **Commits and pushes: always ask first.**
- Keep code readable for a reviewer who reads code but doesn't write much Swift: clear names, short functions, a comment on *why* for anything system-level or non-obvious.
- Pure logic (profile resolution, smoothing curve, delta transforms, config parsing) gets unit tests. System-level behaviour gets a manual test checklist in `docs/testing.md`, updated each phase.

## Build and run
- Build: `xcodebuild -scheme Sleight -configuration Debug build`
- Tests: `xcodebuild -scheme Sleight test`
- Accessibility permission is tied to the app's signature/path; after a rebuild changes either, macOS may need the permission re-granted. Say so when that happens instead of debugging the tap.

## UI and naming
- Use the **grimm-design** skill before any UI, copy, colour or naming work.
- Grimm flavour stays quiet: about page with the eye sigil, in the default Grimm edition (black/white/red house theme). All Grimm apps use the default edition; colour editions are for artwork only. The app should feel like a clean, native Mac utility first.
