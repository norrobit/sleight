# Next session

Where the work stopped, so a new session can pick it up. Replace this file's contents at the end of each session.

## State (15 Dec 2026)
- **Phase 2e (the Game Mode launcher) is built and uncommitted.** Phase 2d's work is committed; every 2e file is still in the working tree: `LaunchKit/`, `Launcher/`, the new `Core/Launcher*`, `GameModeSignal`, `LaunchLearner`, `ProcessReader`, `App/LauncherNotices.swift`, the app changes, `Tests/LauncherTests.swift`, the docs, and the spikes `adhoc-bundle/` and `launcher-probe/`.
- 132 unit tests pass.
- The follow-ups M3 (coloured second line on the menu's Game Mode line) and S1 (no profile note in Settings) are built and logged in `docs/decisions.md`.
- Still waiting for Grimm's confirmation: the list "Made during the build, not decided beforehand" in the 2e build entry of `docs/decisions.md`.

## Next
1. Grimm runs the Phase 2e checklist in `docs/testing.md` with CS2.
   - Quit the running Sleight, then build and run the new one.
   - Accessibility may need granting again after the rebuild.
   - Grimm's config has two `cs2.exe` profiles ("cs2" and "cs22"). Only the first is used, so its name becomes the launcher's name.
2. Fix whatever the checklist turns up, then record the results in `docs/testing.md`.
3. Commit only after Grimm says so, with no Claude attribution.
4. Phase 2 closes when 2e's checklist passes. Don't start Phase 3 before that.
