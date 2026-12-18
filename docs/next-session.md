# Next session

Where the work stopped, so a new session can pick it up. Replace this file's contents at the end of each session.

## State (18 Dec 2026)
- **Phase 4** runs in four steps (decisions.md, "Phase 4 · Steps"): 4a polish, 4b About and icons (both closed), 4c release build and docs (in progress), 4d publishing.
- **4c built, waiting on Grimm's review and test pass** (decisions 4C-1 … 4C-8; docs/testing.md, Phase 4c). Not committed yet: check `git status`.
  - `xcconfig/Base.xcconfig`: arm64 only; no `get-task-allow` in Release.
  - `tools/release.sh`: tests, Release build, signature checks (Sleight Dev, hardened, arm64, no debug entitlement), dmg with Finder layout (`tools/dmg/DS_Store`, how to remake it in `tools/dmg/README.md`), SHA-256. Output in `build/release/`.
  - `README.md`, `THIRD_PARTY_NOTICES.md`, `docs/images/` (Settings and Profiles, light and dark, from a scratch harness per docs/screenshots.md; 1× because Grimm's displays are 1080p).
- Learned: `diskutil image create from` drops `.DS_Store` files from the source folder (hence writable image → copy → convert). macOS 26+ marks `hdiutil` create/attach deprecated.

## Next
1. Grimm reviews README and notices copy, then runs the 4c checklist. Fix what comes back, mark 4c closed (testing, decisions, PLAN status), commit (ask first).
2. **4d:** version number, GitHub release (upload the dmg and its SHA-256 from `tools/release.sh`); making `eyeofgrimm/sleight` public is Grimm's call (the README's Releases link and the About window's Source code link work for others only then).

## Open, outside Sleight
- Hearsay's notes and Siphon's brief also call themselves TOOL 01; Grimm made Sleight TOOL 01. Renumbering the others is their projects' business.
