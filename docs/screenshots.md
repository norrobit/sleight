# Rendering the UI for review

How to show Grimm real views and option mockups without touching the app's code or the repo.

- **Work in the session's scratchpad, never in the repo.** Never edit app code for a mockup.
- **Build a harness:** compile the app's own `App/`, `Core/`, `Config/`, `Guard/` and `LaunchKit/` sources (leave out `App/main.swift`) together with a harness `main.swift`, using `swiftc -swift-version 6 -Onone`.
- **Faking state:** when a view needs state the app keeps private, compile a scratch copy of that file edited with `sed` (for example `private(set) var` → `var`), and leave the original out of the build.
- **Bundle:** put the binary in a small `.app` with its own bundle ID (e.g. `local.sleight.shots`), and sign it ad hoc (`codesign --force --sign -`).
- **Windows:** capture with `screencapture -x -o -l <windowNumber>`.
- **Menus:** open them over a plain borderless backdrop window and capture their bounds with `screencapture -R`; this avoids dimmed captures. To show the highlighted state, call the private `highlightItem:` from a timer. That's for the harness only, never for the app.
- **Show light and dark.** Put several states side by side in one image.
- **Check each PNG yourself before sending it.**
- **App builds and tests** go to a scratch `-derivedDataPath`, not Xcode's default, so Grimm's own build isn't replaced.
- **Never let the harness run launcher sync.** `LauncherSupervisor.profilesChanged` (and anything that calls `sync()`) runs the real `LauncherMaker`, which writes to `~/Applications/Sleight/`. A harness profile named differently from the real one reads as a rename, and the real launcher goes to the Trash (happened 16 Dec 2026). In the harness copy, make `LauncherSupervisor.sync()` return at once and `LauncherMaker.sync` a `fatalError`, and set `present`, `records`, `profiles` and `sessions` directly.
