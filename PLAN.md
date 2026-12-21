# PLAN — Sleight

Sleight is a native macOS menu bar utility for people who use a mouse and a trackpad on the same Mac, and who play games through CrossOver. FOSS under GPL-3.0, part of the Grimm Workshop.

Status: **Phase 3 closed (16 Dec 2026): smooth scrolling with presets and sliders, fast spins on macOS's curve, a soft start; Grimm's daily-use pass (docs/testing.md, 3d). Phase 4 (polish and release): 4a Settings and Profiles polish, 4b About and icons and 4c release build and docs closed; 4d: v0.1.0 released on 21 Dec 2026; 4e: automatic updates, released in v0.2.0 on 21 Dec 2026. The repo is still private until Grimm makes it public.** Phase 2 closed (15 Dec 2026): 2a–2c, 2d (Profiles window, pulled forward from Phase 4) and 2e (Game Mode launcher; Game Mode is launcher-only, forcing removed) all passed their checklists (docs/testing.md). Phases 0 and 1 closed; see docs/decisions.md. Manual checklist: docs/testing.md.

---

## 1. Goals

1. **Reverse the mouse wheel only.** Flip the scroll direction for wheel mice while the trackpad (and Magic Mouse) keeps natural scrolling. The global macOS setting is never touched.
2. **Smooth scrolling for wheel mice.** Turn notched wheel steps into smooth, eased scrolling, with tunable feel. **Requirement (Grimm, 14 Dec 2026):** when smooth scrolling is on, the app's settings let the user set **scrolling speed** and **step** (distance per notch). How these controls look and behave is decided with Grimm before Phase 3's UI is built.
3. **Per-app profiles that switch automatically.**
   - Pointer acceleration off while a chosen app/game is in front, back on when you leave it.
   - Full macOS Game Mode for a chosen CrossOver game, through a per-game launcher app (decided 15 Dec 2026; replaces forcing Game Mode system-wide while the game runs, see docs/decisions.md).
   - Per-app scroll: reverse and smoothing each on or off (or following the global setting), so game wheel binds keep working (decided 15 Dec 2026; replaces a single pass-through switch).
4. **Easy manual control.** ~~One click in the menu bar to toggle acceleration, independent of profiles.~~ Changed 15 Dec 2026 (Grimm): reverse and acceleration are set in Settings, not the menu; the menu shows state (profile, Game Mode). See docs/decisions.md.

## 2. Non-goals (for v1)

- Button remapping, gestures, keyboard shortcuts.
- Changing the mouse's polling rate or DPI (hardware-side; done in the mouse's own software).
- Windows/Linux versions.
- Mac App Store distribution (impossible: the app needs Accessibility access and can't be sandboxed).

Ideas set aside for later (not planned): docs/future-features.md.

---

## 3. Research summary (why the app is shaped like this)

### 3.1 The CS2 / CrossOver "microstutter" and ExactMouse
- **SteelSeries ExactMouse Tool** works with any mouse and only disables macOS pointer acceleration. It has a "force" option that re-applies the setting if something turns acceleration back on. It does nothing hardware-side.
- **Why it matters more under CrossOver:** CS2 reads Windows *raw input*, which on Windows is unaccelerated. Wine has historically filled raw input with the desktop's processed movement, acceleration included. (This is documented for X11; Wine's Wayland driver only recently gained proper unaccelerated input. CrossOver's Mac driver: **unverified**.) So macOS acceleration likely leaks straight into CS2's aim, which feels choppy or inconsistent even when fps is stable.
- **A different, real stutter exists:** Wine bug 46976. With high-polling-rate mice (1000 Hz), games under Wine get frametime spikes while the camera moves. Lowering the polling rate (500/250/125 Hz) fixes it. ExactMouse can't help with this one.
- **Diagnosis rule:** if the frametime graph spikes only while moving the mouse, it's polling rate. If frametimes are flat but aim feels choppy, it's acceleration.
- **Open question:** macOS 14+ has a built-in "Pointer acceleration" switch, yet users report ExactMouse still helps. Either they set different things, or something re-enables acceleration. **Phase 0 answers this with a delta logger.**

### 3.2 Game Mode and CrossOver
- Game Mode activates for full-screen, front-most apps whose Info.plist marks them as games (`LSApplicationCategoryType = public.app-category.games`, plus `LSSupportsGameMode` on macOS 26 / `GCSupportsGameMode` on 14–15).
- **CrossOver games never qualify:** each Windows process registers as its own app with no bundle ID, run from `$TMPDIR/winetemp-*/` as a hard link to Wine's loader named after the .exe (e.g. `cs2.exe`). There's no Info.plist to classify. Editing CrossOver.app's plist doesn't help: child processes don't inherit Info.plist values, and editing it breaks the app's signature.
- **Apple has no public API to trigger Game Mode.** The only lever: Xcode's `gamepolicyctl game-mode set on`, which forces Game Mode **system-wide**. It needs Xcode installed and can't be redistributed inside the app.
- **Expected benefit:** less background activity, so steadier frametimes and better 1% lows, not higher average fps. Evidence from CrossOver users is mixed; measure it.

### 3.3 Prior art
- **LinearMouse** — MIT, Swift, actively maintained. Does per-device reverse, smoothed scrolling, acceleration off, per-app schemes, and matching bundle-less processes by executable name. **Main technical reference.** MIT code may be reused with attribution (compatible with GPL-3.0).
- **Mos** — CC BY-NC 4.0. **Read for ideas only; never copy its code** (license is incompatible with GPL-3.0).
- **Scroll Reverser**, **Mac Mouse Fix** — useful for behavioural comparison.
- Why build anyway: Grimm prefers his own utilities. This one gets a gaming-first focus (Game Mode handling, game profiles) and is a good learning project.

---

## 4. Stack and platform

- **Language/UI:** Swift. AppKit `NSStatusItem` menu bar app; SwiftUI for the settings window. No Dock icon (`LSUIElement`).
- **Why not Tauri** (Grimm's default stack): every feature lives in macOS-only low-level APIs (event taps, IOKit HID, NSWorkspace). Tauri would be a web view wrapped around Swift code you'd write anyway.
- **Minimum macOS:** 14 (Sonoma). Developed on macOS 26 Tahoe, Apple silicon.
- **Permissions:** Accessibility (for the scroll event tap). No sandbox. Hardened runtime on.
- **Distribution:** GitHub releases (zip/dmg); Homebrew cask later. Installed copies update themselves through Sparkle, from a signed list of versions attached to each release (4e). Notarization needs a paid Apple Developer account. Until then, document the Gatekeeper first-launch step in the README.
- **License:** GPL-3.0. A `THIRD_PARTY_NOTICES.md` file holds credits and the MIT notice for any LinearMouse-derived code.

---

## 5. Architecture

```
App/
  AppDelegate / MenuBar       status item, menu, quick toggles
  Settings (SwiftUI)          profiles editor, scroll tuning, permissions status
  Updates                     Sparkle: daily check, the menu line and dot, Check Now
Core/
  ScrollTap                   CGEventTap on scroll events; routes to Reverser/Smoother
  DeviceClassifier            wheel vs continuous (trackpad / Magic Mouse) per event
  Reverser                    flips deltas for wheel events only
  Smoother                    swallows wheel ticks, animates, posts synthetic scrolls
  PointerController           reads/sets pointer acceleration; saves + restores original
  Launchers (2e)              per-game Game Mode launcher apps, their checks and state
  AppWatcher                  front-most app changes; process launch/exit (incl. Wine)
  ProfileEngine               resolves the active settings from config + current state
  StateGuard                  crash-safe journal of anything changed system-wide
Config/
  ConfigStore                 JSON config file, schema versioned
```

### 5.1 Scroll interception
- A single `CGEventTap` on `scrollWheel`, session level, head insert, default (modifying) tap.
- Re-enable the tap on `tapDisabledByTimeout` / `tapDisabledByUserInput`; keep the callback fast.
- **Wheel vs trackpad:** continuous devices set the scroll event's "is continuous" field and carry scroll/momentum phases. A wheel's events don't. Reverse and smooth **only non-continuous** events.
- **Reverse:** negate the vertical and horizontal delta fields together (one switch, decided 14 Dec 2026): line delta, point delta and fixed-point delta, written in that order so they stay consistent (docs/decisions.md).
- **Synthetic events** the app posts are tagged (event source user data) so the tap ignores its own output.

### 5.2 Smoother
- On a wheel tick: add to a target distance and swallow the original event.
- A display-synced loop (`CADisplayLink` via `NSScreen`/`NSView` on macOS 14+) eases toward the target and posts continuous pixel scroll events with proper began/changed/ended phases.
- Tunables: step size, speed gain, duration/easing, acceleration on fast spins. **Step and speed are user-facing settings** (Goal 2); the others may stay internal or advanced, to be decided. **Decided 15 Dec 2026 (3A–3C):** step = distance per notch; speed = how quickly each glide finishes (duration); fast-spin boost fixed and internal; no separate gain.
- Phase 0 finding: macOS hands the tap wheel deltas that are already accelerated on fast spins (see docs/decisions.md). A user-set "step" is only predictable if the Smoother counts notches (sign of each event) and applies its own distance and curve, so that's the likely approach. Confirm in Phase 3.
- Hardest part, with the most tuning. Read LinearMouse's smoothed engine first. Known pitfall: smooth scrolling misbehaving in full-screen games, which is why game profiles bypass it.

### 5.3 PointerController (acceleration)
- **Mechanism (decided in Phase 0, see docs/decisions.md):** the same path System Settings' "Pointer acceleration" switch uses, so the two never disagree. Read with `IOHIDGetParameter` and apply with `IOHIDSetParameter` (via `NXOpenEventStatus`) on `HIDUseLinearScalingMouseAcceleration` (1 = off, 0 = on). Public but deprecated API; no private API. Writing the key alone does nothing live; setting the value through the HID event system works live but leaves the switch stale.
- **Sleight does not write the `com.apple.mouse.linear` preference key** (decision D, 15 Dec 2026): its changes are temporary, so only the live value changes, and a restart after a crash brings back the user's own saved choice.
- Optional "enforce" mode (ExactMouse-style): re-apply if something turns acceleration back on while a profile wants it off.
- Before changing anything, record the original value in StateGuard.

### 5.4 Game Mode

**Decided 15 Dec 2026 (docs/decisions.md, "Game Mode = the launcher, nothing else", GG1):** a game's Game Mode comes from its launcher only; started any other way, the game gets only the profile's mouse settings. Sleight no longer forces Game Mode: 2c's forcing was removed, and only its clean-up stays (StateGuard restores a Game Mode entry an older build left, hard rule 2). The bullets below about `gamepolicyctl`, forcing, reference counting and a forced fallback describe 2c and the earlier plan, kept as history.

- Locate `gamepolicyctl` via `xcrun --find gamepolicyctl`. If it's missing, the feature shows as unavailable ("requires Xcode"), not as an error.
- Before forcing: read and journal the current mode. Force on: `game-mode set on`. Restore: set back to the journaled state (normally `auto`). **Never "off"**, which would block Game Mode for native Mac games. Confirm the exact subcommands with `gamepolicyctl --help` in Phase 0.
- **Reference count** of running game processes: force on when the first starts, restore when the last exits.
- **Game Mode launcher (decided 14 Dec 2026, see docs/decisions.md):** for full Game Mode (per-game grants, not just the system-wide half), Sleight can create, per game profile, a small launcher app bundle marked as a game (`LSApplicationCategoryType = games`, `LSSupportsGameMode`). It starts CrossOver's Steam if needed, asks CrossOver for the bottle's environment, then `execve`s Wine's loader on the game exe, so the game runs in the process macOS recognised. Forced Game Mode stays the fallback (game started from Steam, or the launcher fails).
- **Launcher breakage detection (required):** pre-flight checks in the launcher, a PID hand-off to Sleight, post-launch verification (the PID became the game; Game Mode turned on when front + fullscreen), and a CrossOver/macOS version stamp. Each launcher shows working / unverified / broken (with reason). How this is presented: decide with Grimm in Phase 2.
- **2d decisions (15 Dec 2026, docs/decisions.md):** made automatically for a Game Mode profile once Sleight has learned the launch details from the game's first normal run (K1, N2), with a setup window that walks the user through it (P2); lives in `~/Applications/Sleight/` as "‹profile› (Game Mode)" with the game's icon (L1, O1); state in the menu while the game runs, plus a notification on every launch while a launcher is broken (M1, Q1, R2); the launcher starts Sleight if it isn't running.
- If it needs admin rights (Phase 0 finding), decide between a one-time privileged helper (`SMAppService` daemon) or dropping the feature to "manual with prompt".

### 5.5 AppWatcher and triggers
- **"While in front"** trigger: `NSWorkspace.didActivateApplicationNotification`. Used for acceleration and scroll pass-through.
- **"While running"** trigger: KVO on `NSWorkspace.runningApplications`, which sees Wine processes at once although they send **no launch notification** (Phase 0, confirmed in the 2c spike). Stop: the same KVO plus a `DispatchSource` process-exit watch on the PID (catches crashes). Used for Game Mode.
- **Matching:** by bundle ID, or by executable name/path for bundle-less processes (e.g. `cs2.exe` under CrossOver).

### 5.6 StateGuard (crash safety, non-negotiable)
- Every system-wide change (acceleration, Game Mode) is written to a journal file **before** it's applied, with the original value.
- Restore only if the live value is still what Sleight applied; if someone else changed it, leave it and drop the entry.
- On normal quit (and SIGTERM/SIGINT/SIGHUP): restore everything. A **watchdog helper** (`SleightGuard`, started by Sleight) restores the moment Sleight dies, crash and Force Quit included. On launch: restore any leftovers, then re-evaluate profiles from scratch.
- Goal: the user can never be left with acceleration stuck off or Game Mode stuck on.

### 5.7 Config
- `~/Library/Application Support/Sleight/config.json`, sorted keys, `schemaVersion` field.
- Draft shape:

```json
{
  "schemaVersion": 1,
  "global": {
    "scroll": { "reverseWheel": true,
                "smooth": { "enabled": false, "step": 60, "durationMs": 220, "gain": 1.0 } },
    "pointer": { "acceleration": "system" }
  },
  "profiles": [
    {
      "name": "Counter-Strike 2",
      "match": { "executableName": "cs2.exe" },
      "whileFront":   { "pointer": { "acceleration": "off", "enforce": true },
                        "scroll":  { "reverse": true, "smooth": false } },
      "whileRunning": { "gameMode": true }
    }
  ]
}
```

---

## 6. Phases

Each phase ends with a short entry in `docs/decisions.md` and a manual test pass.

### Phase 0 — Spike and diagnosis (throwaway code in `spikes/`)
1. **Delta logger** (CLI): log mouse-move events showing processed delta vs unaccelerated delta fields, plus the scroll "is continuous" field and phases.
2. Run it with: acceleration on / system switch off / ExactMouse running. **Record which setting changes what.** This answers the open question in 3.1 and picks the mechanism for 5.3.
3. **CS2 under CrossOver:** check what `lsappinfo` / `NSWorkspace` report for the game (name, path, launch/terminate notifications?).
4. **gamepolicyctl:** exact subcommands, how to read the current state, whether admin is needed, whether a forced mode survives the game going windowed.
5. ~~**Measure:** CS2 frametime graph with: polling 1000 vs 500 Hz, acceleration on vs off, Game Mode auto vs forced.~~ **Dropped (Grimm, 14 Dec 2026):** the app's job is to provide these settings; any gameplay improvement is a bonus, not something to prove.

Done when: mechanisms for acceleration and Game Mode are chosen, and the CS2 matching rule is known.

### Phase 1 — Skeleton and reverse
- Xcode project, menu bar app, no Dock icon, settings window shell.
- Accessibility onboarding: detect, prompt, deep-link to the System Settings pane, live status.
- ScrollTap + DeviceClassifier + Reverser.
- Launch at login (`SMAppService.mainApp`).

Done when: the mouse wheel is reversed, the trackpad is untouched, and the app survives sleep/wake and the tap being disabled.

**Passed 15 Dec 2026** (macOS 27.2.1, Keychron M6 8K): every item in docs/testing.md → Phase 1, on Grimm's Mac. Not tested: Magic Mouse (none available; it sends continuous events like the trackpad, which passed). Also added during testing: windows come to the front, ⌘W closes them, the permission is named per macOS version.

### Phase 2 — Profiles, acceleration, Game Mode
Built in five steps, each with its own test pass (decided 15 Dec 2026): **2a** StateGuard + watchdog + PointerController + menu toggle; **2b** AppWatcher + ProfileEngine + "while in front" profiles; **2c** GameModeController; **2d** the Profiles window (list + editor, Game Mode setup steps inside each profile); **2e** the launcher.

- ConfigStore, ProfileEngine, AppWatcher, StateGuard.
- PointerController (manual toggle in menu + "while in front" profiles, enforce mode).
- ~~GameModeController ("while running" profiles, reference counting, Xcode detection).~~ Built in 2c, removed in 2d (GG1): Game Mode comes from launchers only.
- Profiles window (2d): list + editor, on/off per profile, Game Mode setup steps.
- Game Mode launcher (2e): create per profile, pre-flight, PID hand-off, verification, version stamp, working/unverified/broken state, notification when broken; switching Game Mode off deletes it.
- Per-profile scroll reverse and smooth (smooth is a placeholder until Phase 3).

Done when: launching CS2 flips acceleration off; alt-tabbing restores acceleration; quitting or killing the app restores everything (met in 2c). And, since 15 Dec 2026: CS2 started from its launcher gets full Game Mode, and a broken launcher is detected and reported (2e).

### Phase 3 — Smooth scrolling
Built in four steps (decided 15 Dec 2026, docs/decisions.md 3A–3F): **3a** spike (synthetic pixel scrolls with phases in each test app; display-synced loop on the tap's thread); **3b** engine, no UI, defaults tuned through config.json; **3c** UI from mockups; **3d** test pass. One notch = a fixed distance (step); speed = how quickly each glide finishes; a fixed internal boost for fast spins; live preview panel.

- Smoother with display-synced animation and phases.
- Tuning UI with live preview, incl. the user-facing **speed** and **step** settings (Goal 2).
- Test in Safari, Chromium, Finder, Xcode, a PDF viewer and Ableton (apps that handle phases differently).

Done when: it feels at least as good as Mos/LinearMouse in daily use, with no stuck momentum or double scrolling.

### Phase 4 — Polish and release
Built in four steps (decided 16 Dec 2026, docs/decisions.md): **4a** Settings and Profiles polish (render every window and the menu, Grimm picks what changes); **4b** About page and icons (app icon added to scope); **4c** Release build, README, `THIRD_PARTY_NOTICES.md`; **4d** version and GitHub release (making the repo public is Grimm's call); **4e** automatic updates through Sparkle, before going public (added 21 Dec 2026, docs/decisions.md U1–U5).

- Settings UI built properly (scroll tuning; polish of the Profiles window built in 2d).
- Quiet Grimm flavour: about page with the eye sigil, in the default Grimm edition (black/white/red house theme; use the grimm-design skill).
- README (what, why, install, Gatekeeper step, permissions, FAQ incl. the polling-rate tip), `THIRD_PARTY_NOTICES.md`, signed release build, GitHub release.

---

## 7. Risks

| Risk | Mitigation |
|---|---|
| Acceleration mechanism changes between macOS versions | Isolate in PointerController; test on each major release; prefer the documented-ish path System Settings uses |
| `gamepolicyctl` is an undocumented tool and may change or need admin | Feature is optional, detected at runtime, fails soft |
| Event tap gets disabled by the system under load | Re-enable on timeout events; keep callback minimal |
| App crash leaves system state changed | StateGuard journal + restore on launch |
| Smooth scrolling breaks some apps | Per-app pass-through; ship smoothing as opt-in per profile if needed |

## 8. Open questions
- Does CrossOver's Mac driver send accelerated deltas as raw input? (Phase 0 measurement answers it in practice.)
- ~~Is a privileged helper worth it for Game Mode if `gamepolicyctl` needs admin?~~ Not needed: it runs as the user (Phase 0).

## 9. References
- LinearMouse: https://github.com/linearmouse/linearmouse (MIT)
- Mos: https://github.com/Caldis/Mos (CC BY-NC 4.0, ideas only)
- Wine bug 46976 (high polling rate stutter): https://bugs.winehq.org/show_bug.cgi?id=46976
- CrossOver forum, Game Mode never turns on for CrossOver games: https://www.codeweavers.com/support/forums/general/?msg=361553&t=27
- Apple, no programmatic Game Mode: https://developer.apple.com/forums/thread/755799
- Apple, enabling Game Mode keys: https://developer.apple.com/forums/thread/782343
- Info.plist not inherited by child processes: https://www.developer.apple.com/forums/thread/787774
