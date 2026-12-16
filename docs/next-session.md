# Next session

Where the work stopped, so a new session can pick it up. Replace this file's contents at the end of each session.

## State (16 Dec 2026)
- **Phase 4** runs in four steps (decisions.md, "Phase 4 · Steps"): 4a polish, 4b About and icons, 4c release build and docs, 4d publishing.
- **4a and 4b closed** (decisions 4A-1 … 4A-7, 4B-1 … 4B-3; docs/testing.md Phases 4a and 4b, both marked passed by Grimm). Committed and pushed as 8496f0f. The docs that close 4b (testing, decisions, PLAN, this file) came after it and may not be committed yet: check `git status`.
- 180 unit tests. Grimm's running Sleight is the 4b build.
- What 4b added: `App/AboutWindowController.swift` (About window, house colours as `GrimmColor`), `App/MenuBarIcon.swift` (template glyph), `tools/make_icon.swift` (draws the app icon into `App/Assets.xcassets`), `App/GrimmEye.pdf` (Hearsay's copy of the mark), `App/LICENSE.txt` (kept equal to LICENSE by a test).
- Rendering for review: docs/screenshots.md. Its last rule matters: the harness copy must never run launcher sync (it once trashed Grimm's CS2 launcher).

## Next
1. **4c:** Release build (Sleight Dev signature, hardened runtime; check the embedded helpers SleightGuard and SleightLauncher are signed and work in Release), zip or dmg (Grimm's call), README (what, why, install, the Gatekeeper first-launch step, permissions, FAQ with the polling-rate tip), `THIRD_PARTY_NOTICES.md` (credits: LinearMouse studied, not copied; no fonts bundled). Bring options before writing anything visible or user-facing (grimm-design skill for copy).
2. **4d:** version number, GitHub release; making `eyeofgrimm/sleight` public is Grimm's call (the About window's Source code link works for others only then).

## Open, outside Sleight
- Hearsay's notes and Siphon's brief also call themselves TOOL 01; Grimm made Sleight TOOL 01. Renumbering the others is their projects' business.
