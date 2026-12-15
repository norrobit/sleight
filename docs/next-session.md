# Next session

Where the work stopped, so a new session can pick it up. Replace this file's contents at the end of each session.

## State (15 Dec 2026, evening)
- **Phase 2 is closed.** The Phase 2e checklist passed: sections 1–5 and the on-screen parts by Grimm, 5–8 on the backend by Claude (config edits, logs, files). See `docs/testing.md`, Phase 2e.
- Bug found and fixed during the pass: a launcher rewritten in place with a new bundle ID was trashed at once (macOS's `Bundle` cache). `LauncherMaker.existingLaunchers()` now reads Info.plist directly. 133 unit tests pass. Committed and pushed.
- The 2e "Made during the build" list is confirmed by Grimm (all 12). Step 4 / no-Game-Mode banner wording changed to W1 ("Start it once from Steam, then try the launcher again. If it still fails, Sleight may need an update."). Committed and pushed (`f142aa6`).
- The Sleight running in the menu bar is the build from before W1: rebuild and restart before checking that wording.
- Testing tip: computer use can't reach Sleight (a menu bar app run from the build folder isn't indexed) or Notification Center (blocked). Backend checks go through `config.json`, the log and files; on-screen checks are Grimm's.
- Noted, not fixed: `Versions.crossOver` reads through `Bundle(url:)`, so a CrossOver update while Sleight runs could leave step 4 stamping the old version until Sleight restarts.

## Next
1. Phase 3 (smooth scrolling, PLAN.md). Its controls (scrolling speed and step) are decided with Grimm before any UI is built.
