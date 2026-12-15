# Next session

Where the work stopped, so a new session can pick it up. Replace this file's contents at the end of each session.

## State (15 Dec 2026, night)
- **Phase 3 in progress.** Model and controls decided (docs/decisions.md 3A–3F): a notch = a fixed step, speed = how quickly a glide finishes, fixed fast-spin boost, sliders chosen from mockups in 3c, live preview panel, profiles keep Same as Sleight / On / Off.
- **3a closed:** the Smoother posts scroll phases, then momentum (Grimm tested all three schemes in the six apps).
- **3b built, awaiting Grimm's test pass** (docs/testing.md, Phase 3b): `Core/Smoother.swift` (pure engine), `Core/SmoothAnimator.swift` (display links on the tap thread), routing and config. 162 unit tests pass. One fake notch through the running app gave an exact 120 px glide with the right labels.
- Smoothing is **on** in Grimm's `config.json` for testing (backup of the file before: scratchpad, not kept). No UI yet: tune with `step` / `durationMs` in config.json.
- Phase 3a and 3b are committed (not pushed).

## Next
1. Grimm's 3b test pass; tune the defaults (step, duration, fast-spin boost) by feel.
2. 3c: mockups of the controls (3D a/b/c) and the live preview panel (3E-a), using the grimm-design skill; build only what's picked.
