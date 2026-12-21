# Decisions — Sleight

Decisions and verified findings made during the build. PLAN.md holds the plan; this file holds what we learned and chose. Newest at the bottom.

---

## 2026-12-14 · Phase 0 · `gamepolicyctl` (PLAN §5.4, Phase 0 step 4)

Tested on macOS 27.2.1 (build 26B131), Xcode 27.2, `gamepolicyctl` 1.0.0.

**Findings (verified):**
- Location: `xcrun --find gamepolicyctl` → `/Applications/Xcode.app/Contents/Developer/usr/bin/gamepolicyctl`. Not on `PATH`.
- Subcommands: `game-mode status` and `game-mode set <auto|on|off>`. There is no `get`.
- **No admin needed.** `set on` and `set auto` both worked as the normal user, with no prompt.
- Changes apply instantly: after `set on`, `status` reported Game Mode on right away, with no game running.
- `status` prints two human-readable lines with ANSI colour codes, no machine-readable option:
  - `Game mode is on|off.` (current state)
  - `Game mode enablement policy is currently automatic. …` / `… currently disabled. Game mode is forced always on.` (the policy; note Apple says "disabled" for the forced-on policy)
- Exit code of `set`: not captured cleanly in this run (shell quirk); re-check when writing GameModeController.
- Test left the system as found: policy back to `automatic`, Game Mode off.

**Decisions:**
- No privileged helper needed. GameModeController runs `gamepolicyctl` directly as the user. (Closes the PLAN §8 open question.)
- Read the journaled "original" value from the **policy** line, not the state line, and match on key words (`automatic` / `forced always on` / `forced always off`) after stripping ANSI codes. If the text can't be parsed, treat the feature as unavailable (hard rule 7) rather than guess.

**Still open (Phase 0 step 4):** whether forced-on survives the game going windowed. That needs CS2 running.

---

## 2026-12-14 · Phase 0 · Pointer-acceleration preference keys (first look)

Read-only `defaults` check on this Mac, before any testing:
- `com.apple.mouse.linear = 1` (global domain). On macOS 14+ this is the key System Settings' "Pointer acceleration" switch is understood to write; `1` would mean acceleration is **off** right now. **Unverified**: the delta logger confirms or refutes it.
- `com.apple.mouse.scaling = 1` (tracking speed).

No mechanism chosen yet; that waits for the delta-logger runs.

---

## 2026-12-14 · Phase 0 · Delta logger runs 1–2 (PLAN §3.1, §5.3)

Mouse: Keychron M6 8K over Bluetooth LE. Mos quit for all runs. Logger: `spikes/delta-logger/` (ratio = processed pointer delta / raw HID counts, per 100 ms window).

| Raw speed (counts/s) | Run 1: switch off (`linear=1`) | Run 2: switch on (`linear=0`) |
|---|---|---|
| < 200 | 0.98 | 0.34 |
| 200–500 | 1.00 | 0.48 |
| 500–1000 | 1.00 | 0.69 |
| 1000–2000 | 1.00 | 0.90 |
| 2000–4000 | 1.00 | 1.14 |
| 4000+ | 1.00 | 1.59 |

**Findings (verified):**
- System Settings → Mouse → "Pointer acceleration" writes `com.apple.mouse.linear` in the global domain (`1` = off, `0` = on). Not in the `-currentHost` domain.
- Toggling it in System Settings applies **live**, with no re-login.
- With it off, processed delta equals raw device counts 1:1 at every speed (at tracking speed `com.apple.mouse.scaling = 1`): no hidden acceleration remains.

**Run 3: writing the key ourselves** (`defaults write -g com.apple.mouse.linear -int 1`, System Settings not touched), acceleration had been on:

| Raw speed (counts/s) | Run 3 ratio |
|---|---|
| < 200 | 0.38 |
| 200–500 | 0.50 |
| 500–1000 | 0.68 |
| 1000–2000 | 0.89 |
| 2000–4000 | 1.12 |
| 4000+ | 1.48 |

- **Writing the key alone does not apply live.** Acceleration stayed fully on. System Settings must also push the value to the HID system some other way.
- Side effect: the key and the live behaviour now disagree (key says off, pointer is accelerated). That's exactly the mismatch Sleight must never cause.
- After the write, System Settings' switch still showed **on**, matching the live pointer, not the key. So the switch reflects the live HID state (or a cached copy of it), not `com.apple.mouse.linear`. Caveat: the pane was already open; a freshly opened pane was not checked.
- Implication: on next login the stale key (off) would likely win, so the state would silently change. Sleight must always change the live HID value and the key together.

**Decision:** PLAN §5.3 needs a live mechanism on top of the key. Next spike: set the acceleration on the HID side (the IOKit HID path LinearMouse uses) and check it (a) applies live, (b) matches what the System Settings switch does, (c) whether we still write the key so the switch's UI stays in sync.

---

## 2026-12-14 · Phase 0 · What the "Pointer acceleration" switch changes on the HID side

Method: dumped every property of the Keychron's `AppleUserHIDEventService` (`ioreg -r -c AppleUserHIDEventService -l`) with the switch off, toggled it on in System Settings, dumped again, diffed. Script: scratch `snap.sh` (diff ignores event counters).

**Findings (verified):** apart from event counters, exactly two things change:
- `com.apple.mouse.linear`: `1` → `0` (preference key)
- `HIDUseLinearScalingMouseAcceleration` inside the service's `HIDEventServiceProperties`: `1` → `0` (live HID value)

Nothing else moves: `HIDMouseAcceleration` stays `65536` (that's tracking speed, not the on/off switch), `HIDPointerAcceleration` stays `45056`.

Note: `hidutil property --get HIDUseLinearScalingMouseAcceleration` returns `(null)` per service. The value lives in the event-service properties dictionary, not as a top-level service property. Writing it may need the event-system-client API, not a plain property set. The next spike checks which write path takes effect.

---

## 2026-12-14 · Phase 0 · How the switch is applied live, and which write paths work

**Run 4** (`hidutil property --set` on the Keychron service + key written): no effect, acceleration stayed on (0.25 → 1.49). `hidutil` reported success, but the value in `HIDEventServiceProperties` didn't change.

**Public API** (`spikes/accel-toggle/`): `IOHIDEventSystemClientCreateSimpleClient`, then `IOHIDEventSystemClientSetProperty` or `IOHIDServiceClientSetProperty` → both return `false`. The simple client is read-only.

**Who applies the switch** (`log stream` while toggling in System Settings): process `MouseExtension` (`/System/Library/ExtensionKit/Extensions/MouseExtension.appex`, the System Settings mouse pane) opens an HID event-system connection and sets `HIDUseLinearScalingMouseAcceleration` on the **event system**. WindowServer fans it out to every pointer service and logs `IOHIDPointerScrollFilter … Acceleration key:HIDUseLinearScalingMouseAcceleration value:1 apply:yes`. MouseExtension has **no HID entitlement** (only `com.apple.bluetooth.system` plus sandbox exceptions that allow iokit set-properties).

**Client types** (no-op probe: value already 1, so writing 1 changed nothing; confirmed in WindowServer's log). Created with `IOHIDEventSystemClientCreateWithType` (SPI, declared via `@_silgen_name`):

| Type | `SetProperty` on event system | Applied (`apply:yes`)? |
|---|---|---|
| 0 admin | false | no (needs entitlement) |
| 1 monitor | true | yes |
| 2 passive | true | yes |
| 3 rate-controlled | true | yes, logged as `type:Rate Controlled entitlements:0x0` |
| 4 simple (public API) | false | no |

So an unentitled, unsandboxed process can make the same call as System Settings, using an SPI constructor.

**Not yet verified:** that a real change (0 → 1 and 1 → 0) through this path changes the pointer live and that System Settings' switch follows it. That's run 5.

---

## 2026-12-14 · Phase 0 · Run 5: real on/off through the event-system path

Each step wrote the key and called `accel-toggle --system <v> --type 3` (rate-controlled client, `IOHIDEventSystemClientSetProperty`). No System Settings involved.

| Raw speed (counts/s) | 5a: set on (`0`) | 5b: set off (`1`) |
|---|---|---|
| < 200 | 0.49 | 0.96 |
| 200–500 | 0.60 | 1.00 |
| 500–1000 | 0.70 | 1.01 |
| 1000–2000 | 0.92 | 1.00 |
| 2000–4000 | 1.09 | 1.00 |
| 4000+ | 1.47 | (few fast samples) |

**Findings (verified):**
- The path changes acceleration **live**, both directions. `HIDEventServiceProperties` follows (0 → 1).
- ~~After 5b, System Settings' switch showed **off**: the UI follows our change.~~ **Wrong, see the next entry.** It showed off because it was already off.
- Mac left as found: acceleration off, key `1`, live value `1`.

**Proposed mechanism for PointerController (PLAN §5.3), pending Grimm's call:** write `com.apple.mouse.linear` and set `HIDUseLinearScalingMouseAcceleration` through a rate-controlled event-system client, always together. Read the original from the key (the live value can't be read back through this API). Risk: `IOHIDEventSystemClientCreateWithType` is SPI; isolate it and fail soft if it's missing or `SetProperty` returns false (hard rule 7).

**ExactMouse comparison (Phase 0 step 2):** probably unnecessary. With the switch off, movement is already 1:1 raw at every speed, so there's no remaining acceleration for ExactMouse to remove. What it can still add is "force" (re-applying if something flips acceleration back on), which Sleight's enforce mode covers.

---

## 2026-12-14 · Phase 0 · Correction: the System Settings switch does NOT follow our change

Grimm asked to re-check 5a. Set acceleration on through `accel-toggle --system 0 --type 3` + key `0`. Pointer clearly accelerated. Every readable layer says on: key `0`, event-system property `0` (readable through a monitor/passive/rate-controlled client), Keychron service `0`. **The switch (Mouse → Advanced… → Pointer acceleration) showed off**, also after quitting and reopening System Settings (MouseExtension relaunched at 21:57:08, after our write at 21:56:23). Checked by screenshot.

Observed so far:
| Situation | Key | Live | Switch shows |
|---|---|---|---|
| After Grimm turned it on in Settings (run 2) | 0 | on | on |
| Run 3, we wrote key only | 1 | on | on |
| We set on via HID path + key | 0 | on | **off** |

So the switch reads neither the key nor any HID value we can see. Best fit: it shows the last value **MouseExtension itself** set, stored somewhere we haven't found (no other copy in any user/system plist; MouseExtension reads `com.apple.Mouse-Settings.extension` (empty) and the global domain, keys redacted in the log).

Implication for PLAN §5.3: our mechanism works live and keeps key + HID consistent, but **while Sleight holds a change, the System Settings switch shows the pre-change value**. When StateGuard restores the original, the switch is correct again.

Restored afterwards: key `1`, live `1`, acceleration off, matching the switch.

---

## 2026-12-14 · Phase 0 · Found it: the switch reads IOHIDSystem's legacy parameter store

**Method:** `nm -u` on MouseExtension. It imports `IOHIDSetParameter` / `IOHIDGetParameter` / `IOHIDSet|GetAccelerationWithKey` (the classic NXEventHandle API) plus `IOHIDServiceClientCopyProperty` and CFPreferences. It does **not** import `IOHIDEventSystemClientSetProperty`. (`MachineSettings.framework`, which it links, only holds the classic `com.apple.mouse.*` key list.)

**Findings (verified):**
- IOHIDSystem keeps its own copy in `ioreg -c IOHIDSystem` → `HIDParameters` → `HIDUseLinearScalingMouseAcceleration`.
- Setting the value through the event-system client changes the services (live) but **not** `HIDParameters`. Briefly set 0: params stayed 1, service went 0. Restored right after. That's why the switch went stale.
- `IOHIDGetParameter(NXOpenEventStatus(), "HIDUseLinearScalingMouseAcceleration")` reads it (returned 1, matching the pane). **Public, deprecated API, no SPI.**
- `IOHIDSetParameter` (no-op write, 1 onto 1) succeeded. WindowServer logged it as a `type:Passive` connection with `apply:yes`, **the same connection type MouseExtension shows**. So this is very likely the exact path the switch uses.

**Not yet verified:** a real change through `IOHIDSetParameter` (feel + pane both follow, with the pane reopened).

---

## 2026-12-14 · Phase 0 · Verified: `IOHIDSetParameter` is the switch's own path

Real change through `accel-toggle --legacy <v>` (`NXOpenEventStatus` + `IOHIDSetParameter`) plus writing `com.apple.mouse.linear`:

| Step | Key | Legacy `HIDParameters` | Event system | Keychron service | Feel | Pane (reopened) |
|---|---|---|---|---|---|---|
| Set on (`0`) | 0 | 0 | 0 | 0 | accelerated (Grimm) | **on** (Grimm) |
| Set off (`1`) | 1 | 1 | 1 | 1 | not accelerated (Grimm) | **off** (Grimm; pane was closed during the change) |

For the first time every layer moves together, and the System Settings switch agrees.

**Decision, adopted by Grimm 2026-12-14 (supersedes the event-system/SPI proposal above):** PointerController uses the **public (deprecated)** legacy API:
- **Read original:** `IOHIDGetParameter(NXOpenEventStatus(), "HIDUseLinearScalingMouseAcceleration")`. 1 = acceleration off, 0 = on. Journal this in StateGuard before any change.
- **Apply:** `IOHIDSetParameter` with the same key (Int32), **and** write `com.apple.mouse.linear` to match, so the value survives a re-login the same way the switch's does.
- No private API needed. `IOHIDEventSystemClientCreateWithType` is dropped.
- Fail soft (hard rule 7): if `NXOpenEventStatus` returns 0 or the get/set returns an error, the acceleration feature shows as unavailable.
- Risk: the API is deprecated (since macOS 10.12ish) but still what Apple's own pane uses on macOS 27. Keep it isolated in PointerController.

Mac left as found: acceleration off, all layers `1`.

---

## 2026-12-14 · Phase 0 · Scroll fields: wheel vs trackpad (PLAN §5.1)

`delta-logger --scroll`, ~75 s: Keychron wheel (slow notches, fast spins), then trackpad (slow two-finger, flicks with momentum). Mos quit. Natural scrolling on (system default, untouched).

| Source | Events | `isContinuous` | Scroll phase | Momentum phase |
|---|---|---|---|---|
| Keychron wheel | 219 | **0** (all) | 0 | 0 |
| Trackpad | ~1,700 | **1** (all) | 128 may-begin, 1 began, 2 changed, 4 ended | 1 begin, 2 continue, 3 end |

**Findings (verified):**
- The classifier rule holds cleanly: **`isContinuous == 0` means a wheel**. Not one wheel event had phases, and not one trackpad event (incl. momentum) was non-continuous. Reverser/Smoother act only on `isContinuous == 0`.
- One notch, slow: `line = ±1`, `point = ±1`, `fixed = ±0.10`. Reverse by negating all three (they stay consistent).
- **macOS already applies its own scroll acceleration to wheel events before our tap sees them:** fast spins arrive as `line` up to ±9 / `point` up to ±94 per event (`com.apple.scrollwheel.scaling = 0.5`). Reversing is unaffected. **Open for Phase 3:** the Smoother receives pre-accelerated deltas, so it has to decide whether to use them as-is or to count notches (sign only) and apply its own curve.
- Keychron M6 8K sends vertical only here (axis 2 always 0).
- Trackpad continuous events carry `point` deltas, with `fixed`/`line` 0 during finger phases. Not relevant, since we never touch them (hard rule 3).

---

## 2026-12-14 · Phase 0 · How macOS reports CS2 under CrossOver (PLAN §5.5, Phase 0 step 3)

`spikes/app-watcher/` logged NSWorkspace launch/terminate/activate notifications plus a 2 s poll of `ps` for `*.exe`. Grimm launched CS2 from Steam (CrossOver bottle "Steam CS"), switched in and out several times, quit from the menu.

**Findings (verified):**
- **No `didLaunchApplicationNotification`** for `cs2.exe` (zero LAUNCH events all session). Only the process poll saw it start (22:28:36).
- **`didActivateApplicationNotification` works:** first activation 4 s after start, then every switch in and out was reported.
- **`didTerminateApplicationNotification` works** on a normal quit (QUIT at 22:29:53, process gone a second later). Crash/kill not tested. The PID exit watch in PLAN §5.5 covers that case anyway.
- What NSWorkspace / `lsappinfo` report: `localizedName = "cs2.exe"`, **no bundle ID**, `executableURL = $TMPDIR/winetemp-<ids>/cs2.exe` (the hard link to Wine's loader; the folder name changes per session), activation policy regular, type Foreground.
- `ps` shows the process by its **Windows path**, which Wine sets: `C:\Program Files (x86)\Steam\steamapps\common\Counter-Strike Global Offensive\game\bin\win64\cs2.exe`.
- Steam's helpers (`steamwebhelper.exe`, `gameoverlayui64.exe`, `steamerrorreporter64.exe`) live in the same winetemp folder and come and go constantly. Matching by name only must ignore them.
- The CrossOver bottle's own app (`Steam (Steam CS)`, a `com.codeweavers.CrossOverHelper.*` bundle) takes focus briefly when switching out of the game.

**Matching rule (proposal for Phase 2):**
- Match on the **executable's file name**, case-insensitive (`cs2.exe`), from `NSRunningApplication.executableURL.lastPathComponent`. Not the winetemp path (changes every session), not a bundle ID (there isn't one).
- **Start detection:** don't rely on the launch notification. Watch `NSWorkspace.runningApplications` (KVO; unverified whether it includes Wine processes, so check in Phase 2) with the 2 s process poll as fallback. First activation also counts as a start signal.
- **Stop detection:** terminate notification plus a PID exit watch (`DispatchSource.makeProcessSource`), which also catches crashes.
- Optional later: also match the Windows path (from the process name) to disambiguate generic names like `game.exe`. Not needed for CS2.

---

## 2026-12-14 · Phase 0 · Frametime measurements dropped

Grimm's call: Sleight exists to provide the settings (reverse, smooth, acceleration per app, Game Mode per game). If they make gameplay better, good, but that's not something Phase 0 needs to prove. PLAN Phase 0 step 5 is struck. The polling-rate tip (Wine bug 46976) stays as README/FAQ material.

---

## 2026-12-14 · Phase 0 · Game Mode with CS2: auto vs forced, and a native comparison

Logged Game Mode state/policy every second (scratch `gmwatch.sh`) plus `gamepolicyd`'s log.

**1. CS2, automatic policy, fullscreen:** Game Mode stayed **off** the whole time. No icon, no notification. Confirms PLAN §3.2: macOS never grants it to a CrossOver game.

**2. CS2, forced on (`gamepolicyctl game-mode set on`):**
- `gamepolicyd`: "Updating … strategy to ConsoleModeEnablementStrategy(rawValue: 2)", "Game mode enabled.", "Set DPS to 2", "Game mode status is now on."
- State stayed **on without a single change** from forcing until restore, through fullscreen, windowed and ⌘⇥ to other apps. **Forced mode survives windowed and background** (closes the open item from Phase 0 step 4).
- **No notification and no menu bar icon** in any mode (Grimm).

**3. Native comparison: Apple's Chess, automatic policy, fullscreen:**
- "Full screen gaming session is now active", "Game mode enabled.", "Set DPS to 2", "status is now on", plus `gameDidBecomeForeground bundleID=com.apple.Chess` and the GameOverlayViewService. Grimm saw the "Game Mode on" notification and the Games (rocket) menu bar icon.
- The same `kern.console_mode failed with error: 2` appeared here too. `sysctl kern.console_mode` doesn't exist on this Mac (macOS 27.2.1). **Not a forcing problem:** it fails for real games as well.

**Conclusion:** forcing applies the same system-level actions as a real game session ("Game mode enabled" + "DPS 2"). What forcing lacks is the *attribution* to a foreground game, which is what drives Apple's notification and rocket icon. Sleight can't produce those. So **Sleight's own menu must show when it has Game Mode forced** (UI to be decided with Grimm in Phase 2). Mac left on `automatic`, Game Mode off.

---

## 2026-12-14 · Phase 0 · Is forced Game Mode worth it without game attribution? (Grimm's question)

**How macOS recognises games** (strings in `/usr/libexec/gamepolicyd` and `GamePolicyAgent`, the agent's `com.apple.GamePolicyAgent` defaults):
- The game library is keyed by **bundle ID** (+ LaunchServices identifier). Native Steam/Battle.net games are found through hint providers (`SteamGameMetadataHintProvider` reads `~/Library/Application Support/Steam/steamapps/appmanifest_*.acf`). Undertale and Planescape (native Steam) are in it. The CrossOver bottle's `Steam (Steam CS).app` was scanned and got no hints.
- A running process is labelled a game by e.g. `labelReason=Allow-listed process path, launchedBy=Steam` (Undertale).
- `cs2.exe` has no bundle ID, runs from `$TMPDIR/winetemp-…`, launched by a Wine process. **No supported way to get it recognised.** Faking an app bundle around Wine's loader would mean tampering with CrossOver's launch. Rejected: fragile, and outside what Sleight should do.

**What a recognised game gets vs what forcing gives** (Undertale log 22:45, forced log 22:35, Chess 22:38):

| Effect | Recognised game (Undertale) | Forced (CS2) |
|---|---|---|
| "Game mode enabled", status on | yes | yes |
| System-wide `com.apple.system.console_mode_changed: 1`: Bluetooth (bluetoothd), Wi-Fi (airportd), background-task scheduler suspends (duetactivityscheduler) | yes | **yes** |
| Per-process RunningBoard grants on the game (`IdentifiedGameGrant`, `FrontmostGrant`, `FullScreenGrant`, `ConsoleModeGrant`), "game mode runningboard domain" | yes | **no** |
| Launcher/overlay marked "critical service" | yes | no |
| Notification, Games rocket icon, overlay | yes | no |

**Conclusion:** forced Game Mode is **not** obsolete. It delivers the system-wide half: background activity suspended, Bluetooth and Wi-Fi in console mode. What it can't deliver for a CrossOver game is the **per-game half**: RunningBoard priority grants on the game process itself, which need Apple to identify the process. That's out of reach. (The game still gets normal foreground-app treatment from being frontmost.)

**For the UI/README:** describe the feature honestly, as system-wide Game Mode (background work paused, lower Bluetooth latency), not "macOS treats your game as a game".

---

## 2026-12-14 · Phase 0 · Full Game Mode for a CrossOver game: the launcher spike works (variant B)

**Idea:** a tiny app bundle that macOS recognises as a game (`LSApplicationCategoryType = public.app-category.games`, `LSSupportsGameMode = true`) starts CrossOver's Steam if needed, then **replaces itself** (execve, same PID) with the game. `gamepolicyd` keeps tracking a recognised game across exec ("process likely exec'd a new binary"). Code: `spikes/gamemode-launcher/` (`build.sh` makes `CS2 Launcher A.app` and `CS2 Launcher B.app` in `build/`). No CrossOver files touched.

**Variant A, CrossOver's supported path** (`exec bin/wine --bottle "Steam CS" C:\…\cs2.exe …`):
- Launcher recognised: `Found game … labelReason=LSSupportsGameMode (Info.plist)`, IdentifiedGameGrant, gaming session active, Games rocket icon shown.
- But CrossOver's `bin/wine` (Perl) execs Wine's loader on **`winewrapper.exe`**, which starts `cs2.exe` as a **separate process**. The recognised PID became winewrapper (11698); cs2.exe (11703) was "Ignoring". **Game Mode stayed paused/off.** ✗

**Variant B, same process** (ask CrossOver for the bottle's environment with `bin/wine --bottle "Steam CS" --no-update --ux-app /usr/bin/env`, then `execve($WINELOADER, C:\…\cs2.exe, -steam -nojoy -novid -high)` with that env + `SteamAppId=SteamGameId=730`, cwd = the game's `bin/win64`):
- `cs2.exe` ran **as the launcher's PID (11828)**. CS2 started normally (Grimm): graphics, Steam login fine; it attached to the already-running CrossOver Steam, no relaunch.
- `gamepolicyd` gave it **everything a native game gets**: IdentifiedGameGrant → FrontmostGrant → **FullScreenGrant → ConsoleModeGrant** on pid 11828, "Game mode enabled", "Set DPS to 2", **"Enabled DPS for launcher"** (the per-game step), `console_mode_changed: 1` (Bluetooth, Wi-Fi, background scheduler), "Posted game mode enabled notification". ✓
- Fullscreen *windowed* counted as fullscreen.
- When the game left the front, Game Mode went off after Apple's hysteresis timer. Normal behaviour.
- Harmless warnings: the agent couldn't look up the bundle record after the exec ("This process is not the executable of a bundle") for its per-game user toggle. Game Mode was allowed anyway.
- Grimm saw the rocket icon but no notification, although the agent logged that it posted one. Possibly suppressed while a fullscreen game is in front or by Focus. Not important.

**Trade-offs of variant B:**
- The game must be started from the launcher (Dock/Spotlight), not Steam's Play button. Steam-launched games still get forced (system-wide) Game Mode.
- It bypasses `winewrapper.exe`, CrossOver's process supervisor. CS2 ran fine, but CrossOver's own "running programs" handling may not see the process the usual way. Unverified.
- It depends on CrossOver's CLI behaviour (`--ux-app`, `WINELOADER` in the env), which is undocumented and could change between CrossOver versions → detect and fail soft (fall back to forced mode).
- Untested: the Steam-not-running path (launcher starts Steam first), and other games (anti-cheat, launchers that relaunch through Steam).

**Status:** proven for CS2. Whether it becomes a Sleight feature, and how it looks, is Grimm's call.

---

## 2026-12-14 · Decision: Game Mode = launcher with forced fallback, with breakage detection (Grimm)

**Decision (Grimm):** per game profile, Sleight can create a Game Mode launcher (spike variant B) for full Game Mode. When the game is started any other way (Steam's Play button), or the launcher can't work, Sleight forces system-wide Game Mode as planned. Grimm's condition: **we must be able to tell when the launcher broke**, so we know to update it.

**The missing notification, explained (logs):** for launcher B, `GamePolicyAgent` posted the "Game Mode on" notification (`req:"consoleModeEnableID"`) at 22:58:02.68. **About 1 s later the agent itself withdrew it** ("Removing all delivered notifications"), and NotificationCenter logged "Unable to find any match from visible notification groups": it was removed before it was ever shown. **Exactly the same happened for Undertale** (native Steam game: posted 22:45:13.60, withdrawn 22:45:14.67). Apple's agent does this, not something our launcher lacks. Grimm did see the Chess one, so it sometimes wins the race. Not a recognition signal, so we don't rely on it.

**Signal Sleight can use without Xcode:** `gamepolicyd` posts the darwin notifications `com.apple.system.console_mode_changed` (bluetoothd logged `: 1` when Game Mode turned on) and `com.apple.system.fullscreen_gaming_session_changed`. Their state is readable (`notifyutil -g …` → `0` with no game running). To confirm in Phase 2: state reads `1` while Game Mode is on.

**Breakage detection (approach; how it is shown to the user is decided with Grimm in Phase 2):**
1. **Pre-flight, every launch (inside the launcher):** CrossOver present; `wine --ux-app /usr/bin/env` returns `WINELOADER` + `WINEPREFIX`; the loader exists; the bottle and game exe exist. If any check fails, don't attempt variant B. Start the game through CrossOver's normal path instead (the game still runs), record the reason, and Sleight forces Game Mode.
2. **Hand-off:** right before exec, the launcher tells Sleight "profile X, PID N, method B" (small status file or distributed notification).
3. **Post-launch verification (Sleight):**
   - within ~30 s, PID N's executable name must be the game's (e.g. `cs2.exe`). Otherwise: "game didn't start in the launcher's process" (e.g. it relaunched through Steam);
   - when that PID is front and fullscreen, Game Mode must turn on within ~10 s (`console_mode_changed` = 1, or `gamepolicyctl` status if present). Otherwise: "macOS no longer recognises it".
   - On either failure: force Game Mode for this session (fallback) and mark the launcher **broken** with the reason.
4. **Version stamp:** store the CrossOver version (its Info.plist) and macOS version at the last successful verification. If either changes, the launcher shows as **unverified** until the next launch passes.

Each launcher thus has a state: working (last verified date + versions) / unverified (something updated since) / broken (reason). That tells us when to update it.

---

## 2026-12-14 · Phase 0 closed (Grimm)

"Done when" met: the acceleration mechanism is chosen (public `IOHIDSetParameter` + `com.apple.mouse.linear`), the Game Mode mechanism is chosen (`gamepolicyctl` without admin, launcher with forced fallback), and the CS2 matching rule is known (executable name; start by watch/poll, stop by terminate + PID watch). Scroll classification is verified (`isContinuous == 0` = wheel). Frametime measurements dropped by decision.

Carried into later phases, untested so far: launcher with Steam not running, crash/kill stop detection, `console_mode_changed` state = 1 during Game Mode, `runningApplications` KVO for Wine processes.

Next: Phase 1, in a fresh session.

---

## 2026-12-14 · Phase 1 · Decisions before building (Grimm)

**Signing.** No paid Apple Developer account for now; Sleight is mainly built for Grimm. Releases and dev builds are signed with **one self-signed code-signing certificate** ("Sleight Dev", made in Keychain Access, long validity), always the same one.
- Why not ad-hoc: macOS ties the Accessibility permission to the signature. Ad-hoc signatures change on every build, so the permission silently stops working after each rebuild (dev) or each update (users). A fixed certificate keeps it.
- For users nothing else changes: Gatekeeper still blocks the first launch (Open Anyway in Privacy & Security). The GitHub README explains the step and the reason.
- The private key must be backed up. If it's lost, everyone re-grants Accessibility once.
- **The certificate carries no personal details**: only the name "Sleight Dev", no email, organisation or location. Its contents are embedded in every signed app and readable by anyone (`codesign -d --extract-certificates`); Keychain Access autofills the email (found by Grimm) and keeps a country field even when cleared, so the certificate was made with `openssl` instead, subject `CN=Sleight Dev` only (Grimm's call, 2026-12-14; commands in docs/signing.md).
- The identity lives in a gitignored `xcconfig/Local.xcconfig`. Without it, builds fall back to ad-hoc, so anyone can build from source.
- Developer ID + notarization later, if people ask for it.

**Reverse semantics:** a "Reverse mouse wheel" switch that flips relative to the system setting (not an absolute direction). ~~Horizontal is a separate setting, off by default.~~ Changed: one switch for both axes, see "Phase 1 · Changes after first review".

**Config:** a minimal JSON ConfigStore now (`global.scroll` only, PLAN §5.7 shape); Phase 2 extends it.

**Accessibility onboarding:** a small window on launch whenever permission is missing: why, an "Open System Settings" button, live status; ~~it closes once access is granted~~ (changed: it never closes by itself, see "Phase 1 · Changes after first review").

**Menu bar icon:** SF Symbol `computermouse` as a placeholder until Phase 4. One icon for every state; state is shown as text in the menu.

**Menu:** status line (only when something's wrong), "Reverse Mouse Wheel" (checkmark), "Settings…", "Quit Sleight". Debug builds also get "Disable tap" and "Stall callback" to test recovery.

**Settings window:** one General pane: ~~reverse vertical, reverse horizontal~~ reverse mouse wheel (changed, see below), launch at login (off by default), Accessibility status. No placeholder tabs. It's an AppKit window hosting the SwiftUI view: the menu is AppKit (`NSStatusItem`), and SwiftUI's own Settings window can only be opened from inside SwiftUI views (`SettingsLink` / `openSettings`), and tends to open behind other apps in an app without a Dock icon.

**Architecture (reviewed by Grimm):** hand-written Xcode project with synced folders (no generator); Swift 6 language mode; the event tap runs on its own thread with its own run loop; settings reach it through a locked snapshot; tap health is re-checked on wake, session switch and every 5 s; no StateGuard in Phase 1, because reversing changes nothing system-wide.

---

## 2026-12-14 · Phase 1 · Writing scroll delta fields (hard rule 8)

`spikes/scroll-fields/`: built wheel-like scroll events with `CGEvent(scrollWheelEvent2Source:)`, wrote fields one at a time, read all three back.

**Findings (verified, on synthetic events):**
- Writing the **line** delta (`scrollWheelEventDeltaAxis1`) makes CoreGraphics **recompute point and fixed** from it, with its own conversion: line 3 → −3 gave point **−24** (not −30) and fixed −3.00.
- Writing **point** or **fixed** alone changes only that field.
- Writing one axis never touches the other.
- So the order matters. Line → point → fixed gives an exact negation of all three (−3 / −30 / −3.00; a fast-spin-like event 9 / 94 / 9.40 → −9 / −94 / −9.40). Line last would leave a recomputed point value.

**Decision:** the Reverser writes each axis as line, then point, then fixed, and a unit test pins this on real `CGEvent`s. Still to confirm live: the same holds for hardware wheel events (manual test in docs/testing.md).
- Side finding for Phase 3: an event created with `units: .pixel` comes out with `isContinuous = 1`. The Smoother's synthetic events will therefore already look continuous, so the tap skips them twice over (tag + classifier).
- The fixed-point field is **16.16 fixed point**: 0.1 is stored as 0.0999908… (6553/65536). Phase 0's "fixed = 0.10" was that value rounded for printing. Negating a stored value is exact, so the Reverser loses nothing. Tests compare an event with its own values read before the change, not with decimal literals.

---

## 2026-12-14 · Phase 1 · Changes after first review (Grimm)

**One reverse switch for both axes.** "Reverse mouse wheel" flips vertical and horizontal together. Config key `global.scroll.reverseHorizontal` is gone; `reverseWheel` covers both.
- Why: macOS's own natural-scrolling switch is a single setting for both axes, so the consistent opposite is a single switch too. Grimm's Keychron has no horizontal wheel. A split only helps someone who wants a thumb wheel to behave differently from the main wheel, and no one has asked for that.
- It also makes it irrelevant whether macOS turns Shift + wheel into horizontal scrolling before or after the tap sees it.
- An axis with no movement isn't written at all, so a vertical-only mouse never has its horizontal fields touched.
- Old config files with `reverseHorizontal` still load; the key is ignored and dropped on the next save (unit test `droppedKeyIsIgnored`).

**Onboarding never closes by itself.** Once access is granted, the status reads "Access granted." and "Open System Settings" is replaced by **Done** (default button), which closes the window. If access is revoked while it's open, the button switches back.

---

## 2026-12-15 · Phase 1 · Signed Debug builds crashed at launch: debug dylib vs library validation

First build signed with `Sleight Dev` (hardened runtime now on; ad-hoc builds leave it off) died at launch: dyld "Library not loaded: @rpath/Sleight.debug.dylib … mapping process and mapped file (non-platform) have different Team IDs".
- Cause: Xcode builds Debug apps as a stub plus `Sleight.debug.dylib` (for SwiftUI previews). Hardened runtime's library validation only loads libraries from the same Team ID. A self-signed certificate has no Team ID, so the dylib is refused.
- **Fix:** `ENABLE_DEBUG_DYLIB = NO` in `xcconfig/Base.xcconfig`. Debug builds are one binary, like Release. We don't use previews.
- Rejected: the `com.apple.security.cs.disable-library-validation` entitlement. It weakens the hardened runtime for no benefit.
- Release builds never use the debug dylib, so releases weren't affected. Any future embedded framework or helper would hit the same rule; sign it with the same certificate and test a signed launch.
- Verified: the signed app's embedded certificate holds only `CN=Sleight Dev` (subject and issuer); its designated requirement is the bundle ID plus that certificate's leaf hash, so the Accessibility permission survives rebuilds.

---

## 2026-12-15 · Phase 1 · First grant didn't take: two permission pitfalls

Grimm turned Sleight on in Accessibility; the app stayed on "Waiting for access". `tccd`'s log showed two causes:
1. **Rebuilt while running.** `xcodebuild test` also built (and re-signed) Sleight.app while the signed build was running. `tccd`: "cdhash mismatch … Failed to copy signing info". A process whose file changed under it gets nothing. **Fix:** the scheme no longer builds the app for testing (`buildForTesting = NO`; the test bundle compiles Core/Config itself). Rule: quit Sleight before rebuilding.
2. **Stale entry from an ad-hoc build.** "Failed to match existing code requirement": the stored entry was pinned to an old ad-hoc binary's cdhash, most likely registered when an earlier unsigned build's onboarding window was clicked. System Settings' switch enables the entry but never updates which build it belongs to. **Fix:** `tccutil reset Accessibility com.eyeofgrimm.sleight` (Grimm's OK), then grant again from the signed build, so the entry records "bundle ID + Sleight Dev certificate".

Both are in docs/testing.md under "Permission pitfalls".

---

## 2026-12-15 · Phase 1 · Manual test findings: tap recovery

- **A self-disable is answered at once.** `CGEvent.tapEnable(tap, false)` from Sleight itself makes macOS send `tapDisabledByUserInput` to the callback in the same millisecond, and the callback re-enables. So "Debug: Disable Tap" never showed anything. **Replaced** (Grimm's call) with "Debug: Kill Tap", which invalidates the tap's mach port with no notice: the case only the supervisor's 5 s check can catch (`ensureRunning` → `.created`).
- **Timeout path verified:** the 3 s stall made macOS send `tapDisabledByTimeout` ~3.4 s after the scroll; the callback re-enabled it.
- **Sleep:** after a real clamshell sleep the tap was still enabled and its port valid; the wake check found nothing to repair.
- **Permission:** revoked → tap removed within the 5 s check; re-granted → tap rebuilt within 1 s. With the certificate, a rebuild keeps the permission.

---

## 2026-12-15 · Phase 1 · Sleight's windows: coming to the front, and ⌘W

Found by Grimm while testing:
- **Windows opened behind the front app.** Since macOS 14, `NSApp.activate()` is only a request, and macOS often ignores it for an app with no Dock icon, especially while a status menu is closing. **Fix:** `App/WindowPresenter.swift` waits for the menu to close, still asks to activate, and raises the window with `orderFrontRegardless()` either way. Verified: the window lands on top on first open and on reopen.
- **Activation stays inconsistent:** the window is on top, but Sleight only sometimes becomes the active app (Grimm, real clicks). One click on the window selects it. The only reliable fix is a Dock icon while a window is open. **Decision (Grimm, 2026-12-15): keep it as is**: no Dock icon; one click selects the window when macOS didn't. Sleight stays invisible apart from its menu bar icon.
- **⌘W did nothing, even in a selected window.** ⌘W comes from the main menu's Close item, and an app with no Dock icon has no main menu unless it makes one. **Fix:** a hidden main menu with only Window → Close (⌘W). No ⌘Q in it, so closing a window can't quit Sleight. AppKit adds "Close All" (⌥⌘W) on its own.

---

## 2026-12-15 · Phase 1 · No System Settings paths in Sleight's text

macOS 27 **renamed** the Accessibility permission to **"Device Control and Data Access"** (Grimm noticed; the pane's English string for the key `ACCESSIBILITY` is now that name). Sleight's onboarding said "System Settings → Privacy & Security → Accessibility", which was already wrong on 27 and will drift again.

**Decision (Grimm): no paths in the app's text.** Onboarding says "Turn on Sleight in System Settings." and the Launch-at-login note says "Allow Sleight in System Settings." The onboarding button deep-links to the right pane on every version, so the path added nothing. Docs may still give paths, marked with the macOS version.

**Follow-up (Grimm, 2026-12-15): name the permission per macOS version.** `Core/PermissionName.swift` gives "Accessibility" on macOS 14–26 and "Device Control and Data Access" on 27+, used in the onboarding headline and body, the Settings row label and the menu line. "Accessibility" needs "access" after it in a sentence; the new name already ends in "Access", so each wording is spelled out whole ("Sleight needs Device Control and Data Access", not "…Access access"). Unit-tested.

---

## 2026-12-15 · Phase 1 closed

Every item in docs/testing.md → Phase 1 passed on Grimm's Mac (macOS 27.2.1, Keychron M6 8K): wheel reversed in several apps at the same feel, trackpad untouched, sleep/wake, kill/stall/revoke recovery, rebuild keeps the permission, quit restores at once, launch at login. The Magic Mouse check was dropped (Grimm has none); its events take the continuous path the trackpad already proved. Phase 2 starts next.

---

## 2026-12-15 · Phase 2 · Plan and decisions for step 2a (Grimm)

**Phase 2 is built in four steps, each with its own manual test pass:** 2a StateGuard + PointerController + menu toggle + restore on quit/kill; 2b AppWatcher + ProfileEngine + "while in front" profiles (acceleration, enforce, scroll pass-through); 2c GameModeController (forced, reference count, Xcode detection), after which Phase 2's "done when" is met; 2d the Game Mode launcher. Why: everything depends on "never leave the system changed", so that is proven first on the simplest setting; the launcher is the riskiest part and the "done when" doesn't need it.

**Architecture (approved):**
- **StateGuard journal:** `~/Library/Application Support/Sleight/state-journal.json`. One entry per setting: the original value, the value Sleight applied, when, and the PID of the Sleight that wrote it. Written (atomically) **before** the change is applied. The original is recorded once; later changes to the same setting never overwrite it.
- **Restore only if it's still ours:** before restoring, read the live value. If it still equals what Sleight applied, put the original back. If not, someone else changed it (the user in System Settings), so leave it and drop the entry. The user's own change always wins over a restore.
- **At launch with leftover entries:** restore everything first, then work out from scratch what should apply. Simpler and easy to show safe; costs a split-second flip if a game is already running.
- **ProfileEngine** (2b) is a pure function: config + front app + running apps → what should apply. One applier changes only what differs. Precedence: active profile > manual setting > the system's own value.
- **Xcode detection** (2c) without `xcrun`: on a Mac without developer tools `xcrun` opens an install dialog, which would break hard rule 7. Use `xcode-select -p` and look for the file.

**A. The manual acceleration toggle is a Sleight setting** (A1), like Reverse Mouse Wheel: saved in the config, applied while Sleight runs, restored when Sleight quits. Rejected: session-only (A2); changing the real switch without restoring (A3, breaks hard rule 1).

**B. Menu: "Pointer Acceleration", checkmark = acceleration on** (B1), under Reverse Mouse Wheel. Apple's wording, so the checkmark means the same as the System Settings switch. Rejected: "Disable Pointer Acceleration" (inverted logic vs System Settings). How a profile override shows is decided at the start of 2b.

**C. A watchdog helper restores the moment Sleight dies** (C1), crash and Force Quit included. Hard rule 1 says no exceptions; 2d needs a second executable anyway. Rejected: restore on next launch only (C2), which leaves acceleration (and in 2c Game Mode) changed after a Force Quit until Sleight is opened again. Next-launch restore stays as the second line of defence.

**D. Sleight no longer writes `com.apple.mouse.linear` while it holds a change** (supersedes part of "Verified: `IOHIDSetParameter` is the switch's own path", 2026-12-14). Sleight changes only the live value (`IOHIDSetParameter`). Why: the change is temporary. With the saved key untouched, a restart after a crash puts acceleration back to the user's own choice by itself; writing the key would bring the stale value back at every login. Pending the log-out test below (hard rule 8).

## 2026-12-15 · Phase 2 · Spike: live-only acceleration change (decision D)

`spikes/accel-toggle --legacy 0` (live on, key not written), acceleration had been off (key `1`, live `1`):
- Live value went to `0`; **`com.apple.mouse.linear` stayed `1`**. Nothing else in the global or `-currentHost` global domains changed (full export diffed): `IOHIDSetParameter` persists nothing by itself.
- **Opening System Settings' Mouse pane does not undo it** (MouseExtension started; live value read `0` every second for 6 s). So the pane doesn't push the saved key back on open.
- Restored: live `1`, key `1`. System Settings closed again.

**Log-out test (verified 2026-12-15, see the next entry):** after a log-out/log-in the live value came back from the saved key. Decision D holds.

---

## 2026-12-15 · Phase 2 · Step 2a closed

Every item in docs/testing.md → Phase 2a passed on Grimm's Mac (macOS 27.2.1, Keychron M6 8K).

**Verified:**
- **Decision D:** with only the live value changed (acceleration on, saved key off) and Sleight quit, a log-out/log-in brought the live value back to the saved key. Sleight doesn't need to write `com.apple.mouse.linear`; a restart after a crash restores the user's own setting by itself.
- **Every way out restores:** quit (menu / Apple Event), SIGTERM (`kill`), log-out, Force Quit (`kill -9`: the watchdog restored 21 ms after), Xcode's Stop (13 ms). Watchdog killed: replaced within 1 s. Watchdog and Sleight both killed: the relaunch restored first ("earlier run left changed"), then applied the setting again.
- **The user's change wins:** switching acceleration in System Settings while Sleight held it made Sleight drop its hold within 5 s (3 s in the test) and set its own setting to `"system"`. Changes in the pane while Sleight held nothing were left alone.
- **The pane agrees with the hold** (it reads the live value), and the saved key stayed untouched through every run except where Grimm flipped the switch himself.
- A hold survives lid sleep and a mouse power cycle (the value is system-wide, not per device).

**Built:** `Guard/` (journal with `flock` and owner PID, restore-if-still-ours, `PointerAcceleration` live read/write), `Watchdog/` (`SleightGuard` in `Contents/Helpers/`, signed with the app's certificate on copy), `Core/PointerController` + `WatchdogLauncher`, the menu item, SIGTERM/SIGINT/SIGHUP → normal quit, sudden termination disabled while holding. 14 new unit tests (46 in all).

**Noted for later:** the menu item shows greyed out when acceleration can't be read (standard macOS look; built without an explicit decision, Grimm didn't object on review). Two Sleights running at once isn't handled (it wasn't in Phase 1 either: their reversals cancel out); the journal's owner check at least keeps one from undoing the other's changes.

Next: 2b (AppWatcher, ProfileEngine, "while in front" profiles). Before building, decide with Grimm how the menu shows a profile override, and how profiles are made before the Phase 4 editor.

---

## 2026-12-15 · Phase 2 · Decisions for step 2b (Grimm)

**Per-profile scroll: reverse and smoothing, each chosen separately** (replaces the PLAN's single "scroll pass-through" switch). A profile's `whileFront.scroll` may set `"reverse": true|false` and `"smooth": true|false`; a key left out follows the global setting. "Pass-through" is just both `false`. Why: a smoothed notch breaks game wheel binds (one notch becomes a stream of small events), but a reversed notch is still one clean notch, so whether a game sees the wheel reversed is a preference. Grimm: let everyone choose. In 2b only `reverse` acts; `smooth` is read and kept, and takes effect in Phase 3.

**Smooth-scrolling placeholder:** `global.scroll.smooth.enabled` (off) in the config, and a greyed-out "Smooth scrolling" toggle in Settings with "Not built yet." under it. Can't be switched until Phase 3, which designs the real controls (speed and step, Goal 2).

**E1 · Menu while a profile is in control:** a grey, unclickable line "Profile: ‹name›" at the top; the items the profile sets ("Reverse Mouse Wheel", "Pointer Acceleration") are greyed out and show what's in effect. Items the profile doesn't set stay normal. Rejected: clickable items showing the user's own setting with notes (E2: two meanings for one checkmark); no indication (E3: the menu would say one thing while the game gets another).

**F1 · Profiles are written by hand in config.json until the Phase 4 editor;** Sleight watches the file and picks up each save. Rejected: a "New Profile for ‹front app›" menu item (F2) and a minimal Profiles list in Settings (F3), both UI that Phase 4 would redesign. Consequence for safety: a save with a typo must never cost the user their file. While running, an unreadable file is left alone (not moved aside) and Sleight keeps its last good config and stops writing until the file reads again; a profile that can't be read is skipped and also stops Sleight writing (so the skipped profile isn't dropped from the file).

**G1 · Enforce is a per-profile switch, on by default.** While the app is in front, an enforcing profile puts its acceleration back within 1 s if anything changes it (checked every second, only while such a profile is in front); what the system had becomes the value restored on leaving. Without enforce, the user's change wins until they leave the app. Rejected: always on (G2), which leaves no way to override in the game.

**Matching and precedence (from the 2b approach, approved):** a profile matches by bundle ID or by executable name, case-insensitive (`cs2.exe`); first match in list order wins. "In front" means the frontmost app (not the app under the pointer). Active profile > manual setting > system value. Manual setting and profile share one StateGuard entry, so the journaled original is always the user's own value.

---

## 2026-12-15 · Phase 2 · Step 2b closed

Every item in docs/testing.md → Phase 2b passed on Grimm's Mac.

**Verified:**
- **Profiles follow the front app:** applied and released on every switch, including quick ⌘⇥ back and forth; applied at launch when the app is already in front; quitting with a profile active restores.
- **E1 menu:** "Profile: ‹name›" line, the items the profile sets greyed out showing what's in effect.
- **CS2 under CrossOver** matched by `cs2.exe`. **Open question answered:** CrossOver passes Sleight's wheel direction through unchanged: in CS2 the wheel followed the profile's `reverse` both ways, including after a live config change.
- **Enforce (G1):** on, a change behind Sleight's back was put back within 1 s; with `"enforce": false` the user's change won and the profile let go until its app leaves the front.
- **Hand-editing (F1) never loses data:** saves are picked up in about 0.3 s, both in place and as an editor-style replace; a profile with a typo is skipped, logged with its path, and Sleight stops writing the file until it's fixed; a half-finished save is left as is and the last good settings are kept.

**Built:** `Config/Profile.swift`, profiles and the smooth placeholder in `SleightConfig` (lenient per profile), `ConfigStore.reload()`, `ConfigWatcher` (folder and file), `Core/AppWatcher`, `Core/ProfileEngine` (pure), enforce in `PointerController`, one `applyEffective()` in `AppModel`, the E1 menu, the greyed Smooth scrolling toggle. 18 new unit tests (64 in all).

**Fixed during the pass:** the first ConfigWatcher only watched the folder and missed in-place saves (`cp`, shell redirects); it now watches the file as well and re-arms after each event.

**Noted for later:** config errors are only visible in the log; how (or whether) Settings should show "a profile was skipped" is a decision for Phase 4's editor. `whileRunning.gameMode` is read and kept, and acts from 2c.

Next: 2c (GameModeController: forced Game Mode while a profile's app runs, reference count, Xcode detection). It builds on the Phase 0 `gamepolicyctl` results (top of this file).

---

## 2026-12-15 · Phase 2 · Decisions for step 2c (Grimm)

**H2 · Forced Game Mode shows in the menu bar icon and in the menu.** macOS shows no rocket icon or notification for a forced CrossOver game (Phase 0), so Sleight shows it: a grey line at the top of the menu, "Game Mode On: ‹profile›" (next to the E1 profile line), and a changed menu bar icon while forced, so it's visible without opening the menu. Supersedes the Phase 1 rule "one icon for every state". **Icon while forced: the filled mouse** (`computermouse.fill`, option A, Grimm), outline otherwise; still a template image, so macOS tints it for any menu bar. Rejected: an ink dot badge (B), a red dot (C: colour in the menu bar, and macOS's own camera/mic dots). The mouse is the Phase 1 placeholder; Phase 4's real icon keeps an outline/filled pair. Rejected: menu line only (H1), a greyed "Game Mode" checkmark item (H3).

**I1 · Without Xcode, Game Mode shows as unavailable only where it matters:** while a profile's game wants Game Mode and `gamepolicyctl` can't be found, the menu line reads "Game Mode unavailable: needs Xcode". Nothing otherwise, never a dialog (hard rule 7). Rejected: a permanent Settings line (I2), log only (I3).

**J1 · Restore the moment the last game that wanted it quits** (or crashes). Rejected: a ~10 s grace period (J2).

**No manual "Force Game Mode" menu item** (Grimm): forced mode is only the system-wide half of Game Mode, so a switch for it would promise more than it gives. Game Mode belongs to a game profile, and in 2d enabling it for a profile comes with making that game's launcher (full Game Mode); forced mode is the fallback when the game is started another way. A global "lite gaming mode" (forced Game Mode without a game) was floated and **not adopted**; revisit only if a real need shows up.

**Config key:** `"whileRunning": { "gameMode": true }` (replaces the PLAN's `"forceOn"`): it says what the user wants, Game Mode for this game; how (launcher in 2d, forced as fallback) is Sleight's business.

---

## 2026-12-15 · Phase 2 · Spike: forced Game Mode and seeing a Wine game run (2c, hard rule 8)

**`gamepolicyctl` (macOS 27.2.1, Xcode 27.2):**
- `game-mode set on|auto` exits **0** (also when already in that state); a bad value exits **64**. Output: "Game mode enablement policy set to …". Status reads in about 9 ms.
- `com.apple.system.console_mode_changed` reads **1** while forced and 0 after `set auto` (closes the Phase 0 open item; usable by 2d's launcher check without Xcode).
- **A forced policy survives log-out** (still "forced always on" after logging back in): `gamepolicyd` is a system daemon. Unlike acceleration, macOS does not undo it on its own. So after a power cut (watchdog gone too) only Sleight's restore at the next launch puts it back, normally at the next login via Login Items. Reboot not tested; the journal covers it either way.

**Seeing CS2 run** (`spikes/running-apps/`: KVO on `NSWorkspace.runningApplications`, launch/terminate/activate notifications, a 2 s poll):
- **KVO on `runningApplications` sees Wine processes at once:** `cs2.exe` added 1.3 s before the poll saw it and before its first activation; removed at the same millisecond as the terminate notification on quit.
- No launch notification for any `.exe` (as in Phase 0). Terminate does arrive on a normal quit.
- Steam's helpers (`steamwebhelper.exe`, `explorer.exe`, driver queries) come and go constantly; matching by exact executable name ignores them.

**Decision:** "while running" uses KVO on `runningApplications` (no polling), plus a process-exit watch on each matched game's PID so a crash is caught even if the list updates late (crash not yet tested: in the 2c checklist).

---

## 2026-12-15 · Phase 2 · Step 2c closed — Phase 2's "done when" met

Every item in docs/testing.md → Phase 2c passed on Grimm's Mac.

**Verified:**
- **Phase 2's "done when":** launching CS2 turns acceleration off and forces Game Mode; ⌘⇥ out brings acceleration back and keeps Game Mode; quitting or Force Quitting the game restores everything at once.
- **Two games at once:** Game Mode stays forced until the last one quits; the menu line lists every game that wants it.
- **The user's change wins:** `gamepolicyctl game-mode set auto` while held → Sleight lets go within 5 s and doesn't force it again until that game is restarted.
- **Every way out restores Game Mode:** game quit, game Force Quit / `kill -9` (process-exit watch), Sleight quit, Sleight `kill -9` (watchdog, 32 ms), log-out (Sleight's normal quit restored it; the watchdog found nothing left). Hard rule 2 has a unit test: the previous policy comes back whatever it was.
- **Icon (H2, A):** filled while forced, outline otherwise, checked in the real menu bar.

**Built:** `Guard/GameModeTool.swift` (`gamepolicyctl` via `xcode-select -p`, 5 s timeout, strict parsing); StateGuard's rules made generic over a `Slot` (journal entry + read/write) and used by both settings; journal `gameMode` entry, restored by the app, the watchdog and the next launch; `Core/RunningAppsWatcher` (KVO + process-exit watch); `Core/GameModeController`; `ProfileEngine.gameModeWanted`; profile key `whileRunning.gameMode: true`; menu line and icon. 14 new unit tests (78 in all). Spike: `spikes/running-apps/`.

**Noted:**
- Not checked by hand: I1 ("Game Mode unavailable: needs Xcode") needs Xcode removed; covered by unit tests.
- After the group 5 log-out, Sleight, eqMac and LuLu all started late or not by themselves; all Login Items alike, so taken as macOS. Watch for it; in 2a's log-out tests Sleight came up from Login Items normally.
- Copy made during the build, not decided beforehand: "Game Mode unavailable" (tool present but failing); several games joined with ", " in the menu line; VoiceOver label "Sleight, Game Mode on". Shown to Grimm with the build.

Next: 2d, the Game Mode launcher (full Game Mode for CrossOver games, forced mode as the fallback, breakage detection). Before building: how a launcher is created per profile, and how working / unverified / broken is shown (decide with Grimm).


---

## 2026-12-15 · Phase 2 · Decisions for step 2d (Grimm)

Context checked on Grimm's Mac before deciding: CrossOver 26.3, macOS 27.2.1; bottles "Steam CS" (CS2, app 730), "Steam-3", "Alan Wake" (GOG) and "Dark Souls III" (not Steam), so a launcher can't assume Steam. CrossOver keeps its own per-program shortcut apps in `~/Applications/CrossOver/<folder>/` (e.g. `Steam/Counter-Strike 2.app`, which opens `steam://rungameid/730` through a `.url`).

**K1 · A launcher is made automatically** when a profile has `"whileRunning": { "gameMode": true }` and Sleight knows the game's launch details (N2). Sleight rewrites it when those details change, and moves it to the Trash when `gameMode` goes off or the profile is removed. Rejected: a menu action (K2: an extra step, and menu UI Phase 4 redoes), a separate `"launcher": true` flag (K3: splits what Grimm decided belongs together). **Amended by Grimm:** Sleight must tell the user the steps to get there (e.g. "start the game once the normal way so Sleight can learn it"). How: options P, open.

**L1 · Launchers live in `~/Applications/Sleight/`**, beside CrossOver's own folder: Spotlight and Launchpad find them, they can go in the Dock. **Name: "‹profile name› (Game Mode)"**, e.g. "Counter-Strike 2 (Game Mode)", so Spotlight tells it apart from CrossOver's own "Counter-Strike 2" shortcut. Rejected: `/Applications/Sleight/` (all users), Application Support (Spotlight can't see it); names "‹game›" (two identical results) and "‹game› · Sleight" (says who, not what's different).

**M1 · The launcher's state shows in the menu while the game runs** (as I1: only where it matters): the Game Mode line says which kind is in effect (full, or system-wide as the fallback) and the reason when the launcher is broken. The full record (state, last verified date, CrossOver and macOS versions) goes in a status file and the log. Rejected: an always-present "Game Launchers" submenu (M2), a Settings section (M3: Phase 4 rebuilds it). **Amended by Grimm:** a broken launcher also posts a notification, so nobody plays on with it broken because they didn't open the menu. When and how often: options Q, open. Menu wording: decided after P and Q.

**N2 · Sleight learns the launch details from the game's first normal run** (Steam's Play button or CrossOver's shortcut): from the running process it reads `WINEPREFIX` (the bottle), the Windows exe path, the arguments (incl. Steam launch options; CS2: `-steam -nojoy -novid -high`) and `SteamAppId`, and writes them into a `launcher` block in the profile, where they can be read and corrected by hand. Works for non-Steam games too. Cost: the first session gets forced (system-wide) Game Mode only. Needs a spike first (reading another process's environment). Rejected: working them out from Steam's files and a search of the bottles (N1: undocumented formats, 72 GB to search, nothing for non-Steam games), typing them by hand only (N3: doubled backslashes in JSON).

**O1 · The launcher wears the game's own icon**, copied from CrossOver's shortcut app for that game when there is one; otherwise the plain default app icon. Rejected: always the default icon (O2), Sleight's icon (O3: every game alike in the Dock).

**Architecture (approved):**
1. The launcher is a new small target embedded in `Contents/Helpers` (like SleightGuard). Per game, Sleight copies it into a bundle, writes the game's launch details into the bundle's `Info.plist` and signs it ad hoc. Details live in the bundle so it works when Sleight isn't running or config.json is mid-edit.
2. Bundle ID comes from the match (`…launcher.cs2-exe`), not the profile name, so renaming a profile doesn't make macOS see a new game.
3. Hand-off: the launcher writes a small status file (PID, method, pre-flight result) and posts a distributed notification so a running Sleight reacts at once; the file covers a Sleight that starts later.
4. Sleight doesn't force Game Mode while a launcher-started game is being verified: forcing sets the `console_mode_changed` signal itself and would make the check meaningless. On a failed check it forces for the rest of that session and marks the launcher broken.
5. A failed pre-flight starts the game through CrossOver's normal path, with no dialog from the launcher (hard rule 7).
6. Unit tests for the pure parts: state (working / unverified / broken) from version stamps and check results, ID naming, Info.plist generation, Windows path ↔ bottle path.

**Spikes before Core code (hard rule 8):** (1) what NSWorkspace reports for the launcher's process after it execs into the game (launcher bundle or `cs2.exe`; if the bundle, today's executable-name matching misses it, incl. acceleration and scroll); (2) reading a Wine game's arguments and environment from Sleight (N2); (3) telling "front and fullscreen" without Screen Recording permission; (4) the launcher with Steam not yet running; (5) a bundle Sleight writes and signs ad hoc opens without a Gatekeeper prompt.

**P2 · Setup steps show in a window, like the Accessibility onboarding (Grimm).** When Sleight finds a Game Mode profile without a launcher, a small window lists the steps and ticks each off live. Rejected: notifications per step plus a menu line (P1), a menu line only (P3: easy to miss). Its behaviour and copy are agreed before it's built.

**Q1 · A broken launcher posts a notification as soon as it's found:** a failed pre-flight at once, a failed in-game check about 10 s after the game goes fullscreen, as a banner over the game. Rejected: holding in-game failures until the game leaves the front (Q2: a whole session could pass unnoticed).

**R2 · Every launch while it's broken** gets that notification (Grimm). Rejected: once per breakage (R1).

**Notification permission is asked as part of a game profile's setup** (a step in the P2 window), not during first-launch onboarding. If it's refused, problems show in the menu only and Sleight doesn't ask again.

**The launcher starts Sleight if it isn't running** (Grimm), so the check and the notification always happen. Sleight usually runs all the time anyway (Login Items).

Still to confirm in the spikes: whether banners show over a fullscreen game in Game Mode (Phase 0 saw Apple's own Game Mode notification withdrawn before it showed).

**Profiles window, pulled forward from Phase 4 (Grimm, supersedes P2's separate window and F1).** Sleight's menu gets **"Profiles…"** next to "Settings…". It opens one window listing every profile, where profiles are created and edited; creating a profile opens its editor in the same window. A profile's editor holds all its settings, including Game Mode, and the Game Mode setup steps live there with which are done and which aren't (numbered, with a grey status line each: U1). **No separate setup window pops up.** This replaces the setup-window details proposed earlier (S1 "Finish Game Mode Setup…" menu item, T1 one game at a time): the steps are simply part of each profile. F1 (profiles written by hand until Phase 4) no longer holds; the editor's layout and controls are decided with Grimm before building.

**Profiles window decisions (Grimm):**
- **V1 · Split:** 2d = the Profiles window (list, editor, every existing setting incl. the Game Mode switch, working with forced Game Mode as in 2c; the setup steps can't progress yet). 2e = the launcher, which brings the steps to life. Each has its own test pass. Phase 4 keeps scroll tuning, the icon and polish. Rejected: one large 2d (V2).
- **W1 · List on the left, editor on the right** (like Mail's accounts), + and − under the list; a new profile appears in the list with its editor open. Rejected: list that becomes the editor (W2), editor as a sheet (W3: modal).
- **X1 · Choosing the app:** a menu of running apps (CrossOver games by exe name, e.g. `cs2.exe`), plus "Choose…" (an app in Applications) and "Type an exe name…". Rejected: running apps only (X2), typing a bundle ID or exe name (X3).
- **Y1 · Changes apply as they're made**, like Settings. Rejected: Save/Cancel per profile (Y2).
- **Z1 · A pop-up per setting:** "Same as Sleight" / On / Off; "Enforce" shows only when acceleration is set. Rejected: override checkbox + switch (Z2), segmented Default | On | Off (Z3).
- **Smaller calls (agreed):** one profile per app (apps that have one are greyed out in the menu), so list order never matters; delete with − or the Delete key after a confirmation that names the profile and says its launcher goes to the Trash; the name starts as the app's name and can be changed; hand-editing config.json keeps working and the window follows each save; a profile that can't be read shows greyed out in the list with a note to fix it in the file; the window comes to the front and ⌘W closes it.
- **Open:** what the Game Mode switch means for a native Mac app (options AA).

**AA3 · Game Mode is only offered for CrossOver games, for now (Grimm).** The Game Mode switch and its setup steps appear only in a CrossOver game's profile. Native Mac apps get no Game Mode switch in the editor. Why: a native app marked as a game already gets full Game Mode from macOS, and for unmarked native apps (ports missing the key, emulators) only the system-wide half (forced) is possible. Rejected for now: forced for every native app (AA1), switch only for unmarked native apps with a note for marked ones (AA2). Kept as a possible future feature in docs/future-features.md.

**Profiles window, after the mockup (Grimm):** sidebar list (full height, like System Settings), not the bordered list. Rows: the app's icon, the name, and a grey line ("cs2.exe · CrossOver", or "App"); a profile that can't be read shows greyed with a warning sign and "Can't be read. Fix it in config.json." The App row is read-only: the app is chosen once, when the profile is made. Section titles "While in front" and "While running". Wording as in the mockup: "Enforce" / "Puts it back if anything changes it while the game is in front."; the steps "Allow notifications", "Start ‹game› once the usual way, from Steam or CrossOver.", "Launcher ready: ‹game› (Game Mode)" + "You can drag it to the Dock." + Show in Finder, "Start the game from the launcher."; statuses "Allowed.", "Learned.", "Waiting…".

**Step colours (Grimm: add colour so done and not done are easy to tell apart; no mockup needed, implement directly).** A done step's number and status line are green; a step still waiting stays grey; a problem (a broken launcher, from 2e) is red. macOS's own green and red (system colours), so they follow light/dark mode and accessibility settings. The step's title stays in the normal text colour, so the colour marks the state without making the list loud.

---

## 2026-12-15 · Phase 2 · Step 2d built (Profiles window), awaiting Grimm's test pass

**Built:** `Config/JSONValue.swift`, `Config/ProfileList.swift` (entries that keep unreadable profiles, row IDs, add/update/remove, one profile per app, the CrossOver-game rule, `SettingChoice`), `ConfigStore.readOnlyReason`; `AppModel` profile editing; `App/ProfilesWindowController`, `ProfilesView`, `ProfileEditorView` (with the Game Mode steps), `AppPicking` (+ menu, icons, exe-name dialog), `NotificationPermission`; menu item "Profiles…". 13 new unit tests (91 in all).

**Changed rule (from 2b):** a profile that can't be read no longer stops Sleight writing the file. It doesn't apply, but it's kept exactly as written and saved back in its place, so the editor can save everything else. The file is still never written while it's from a newer Sleight or can't be read at all.

**Made during the build, not decided beforehand (for Grimm to confirm or change):**
- Wording: "No Profiles" / "Add one with +."; "No Profile Selected"; "Not used: another profile for this app comes first."; the unreadable profile's editor ("This profile can't be read." / "Fix it in config.json: ‹reason›." / "Sleight keeps it as written until then."), where the reason is the technical one from the log; "config.json is from a newer version of Sleight. Profiles can't be changed here." and "config.json can't be read right now. Changes are paused until it's fixed."; the exe-name dialog ("Type an exe name" / "The Windows program's file name, as CrossOver runs it." / Add Profile, Cancel, placeholder `cs2.exe`); tooltips "Add a profile", "Delete the selected profile"; step 1 "Not allowed yet." + "Allow Notifications"; steps 2–4 while waiting: "Waiting for the game…", "Launcher: ‹name› (Game Mode)" / "Made after step 2.", "Waiting…".
- A new Windows game's name drops ".exe" ("cs2"); a native app's is its own name.
- A Windows game's row shows its running process's icon while it runs, else the plain app icon (2e brings the game's own, O1).
- Denied notifications: step 1 grey, not green (it counts as finished, but isn't done).
- The window is resizable (760 × 720 to start, remembers its size and place); Settings stays fixed.

**Amends K1 (Grimm, 2026-12-15): turning Game Mode off asks about the launcher.** Switching a profile's Game Mode off no longer moves its launcher to the Trash by itself: a dialog asks whether to delete the launcher too. If it's kept, Sleight must show that it still exists and offer an easy way to remove it completely. How it's shown, what a kept launcher does when opened, and what deleting a whole profile does with its launcher: options (BB–DD), decided before 2e is built. Nothing to build in 2d (no launcher exists yet).

**Game Mode = the launcher, nothing else (Grimm, 2026-12-15; supersedes the forced fallback and the BB–DD options above).**
- A profile's Game Mode *is* its launcher. Started from the launcher, the game gets full Game Mode from macOS. Started any other way (Steam's Play button), Sleight applies only the profile's mouse settings: **no forced, system-wide Game Mode any more**, as a fallback or otherwise. This reverses "Game Mode = launcher with forced fallback" (2026-12-14) and makes 2c's forcing unused.
- Switching Game Mode off for a game warns that its launcher will be deleted, and deletes it (to the Trash). No "keep" option: a launcher without Game Mode has no reason to exist.
- **Profiles get an on/off switch**, so a profile can be kept but not applied.
- Open, decided before building: where the on/off switch lives and what "off" does to a launcher (EE, FF); what happens to 2c's forcing code (GG); what the menu bar icon and Game Mode menu line show now (HH).

**EE1 · A profile's on/off switch sits at the top of its editor;** an off profile's sidebar row is dimmed with "Off" in its grey line. Saved as `"enabled": false` (left out while on). Rejected: a checkbox on each row (EE2: easy to hit by accident), both (EE3).

**FF1 · Turning a profile off keeps its launcher, which still works:** off means Sleight stops applying the profile's settings; macOS still gives the launcher Game Mode (it's marked as a game). Rejected: off deletes the launcher (FF2: setup redone each time). **Grimm: what "off" does must be made more obvious** — how: options FF-a/b/c, open.

**GG1 · 2c's forcing is removed, its clean-up kept:** GameModeController, holding Game Mode in StateGuard, the "Game Mode On / unavailable: needs Xcode" lines go. StateGuard, the watchdog and the next launch keep restoring a Game Mode entry an older build left in the journal (hard rule 2), using the `gamepolicyctl` wrapper for that alone. The forcing code stays in git (4947e71) for the native-apps future feature. Rejected: keep it unused (GG2).

**HH2 · The menu bar mouse is filled while a launcher-started game has Game Mode on** (checked with `console_mode_changed` = 1 and the launcher's game running), plus a menu line while such a game runs (wording later). Built in 2e; in 2d the icon stays outline. Rejected: outline always (HH1).

**FF-a + FF-b · What "off" does is spelled out (Grimm).** Under the profile's on/off switch, a caption that follows it: on, "Sleight applies these settings while the app is in front."; off, "Off: Sleight doesn't apply these settings."; off for a game with a launcher, "Off: Sleight doesn't apply these settings. The launcher still starts ‹game› with Game Mode." The sidebar's grey line reads "Off", or "Off · launcher still works" for a game with a launcher. Rejected: a dialog on turning off (FF-c). CLAUDE.md's first line now says Game Mode comes through per-game launchers (Grimm's OK); hard rule 2 stays, for clean-up of older builds' forcing.

**2d reworked for the above (2026-12-15):** forcing removed (GameModeController deleted; StateGuard's Game Mode hold/release/drop removed, its restore kept; the "Game Mode On" and "needs Xcode" menu lines and the filled icon gone until HH2 in 2e); profiles have `enabled` (only `false` is saved; an off profile doesn't apply but still counts for one-per-app); the editor starts with the on/off switch and its caption, an off row reads "Off". 87 unit tests pass. **Made during the build:** the switch's label, "Use this profile".

**After the 2d test pass (Grimm, 2026-12-15):**
- **KK1 · An empty name falls back to the app's own name** ("TextEdit"; for a Windows game, the exe name without ".exe"), shown in the field and saved. Found in testing: an empty name left the field blank and named the profile after its bundle ID. Rejected: bringing back the old name (KK2).
- **LL1 · Say where config.json is broken:** the window's read-only note gives the line ("config.json can't be read right now (around line 34). Changes are paused until it's fixed.") and the log adds macOS's own reason ("Unexpected character … around line 34, column 5."). Found in testing: a missing comma paused everything with no hint where. Rejected: log only (LL2).
- **JJ · The + window shows, per app:** icon and name; kind ("App" / "Windows game (CrossOver)"); what the profile will match (bundle ID or exe name); whether it's running; for a game, that it can get Game Mode through a launcher; apps that already have a profile stay listed, greyed, "Has a profile", and clicking one goes to it.
- **II1, amended:** a list with search, details for the selected app and **Add Profile** as the confirmation, with "Choose from Applications…" and "Type an exe name…" leading to the same details. Grimm: it should come up *upwards*, as there isn't much room below. A standard sheet always drops down from the title bar, so how it opens is to confirm (options II1-a/b).
- **II1-a · The + window is a popover that opens upward from the + button** (Grimm, 2026-12-15): native NSPopover, arrow at +; list with search, details, Add Profile as the confirmation; clicking outside or Esc cancels; with Reduce Motion, macOS fades it in. Rejected: a sheet dropping from the title bar (II1-b), a custom slide-up panel (II1-c). The layout inside goes to Grimm as a mockup first.
- **MM · + popover layout B: list beside details** (Grimm, 2026-12-15), about 640 pt wide: search and the running apps on the left, the selected app's details on the right, "Choose from Applications…" and "Type an exe name…" as links bottom-left, Cancel / Add Profile bottom-right. The "Running" line shows only for an app picked with "Choose from Applications…" (everything in the list is running). Rejected: list above details (A). Copy as shown in the mockup: "Add a profile", "Running now", "Matches", "Running", "Can get Game Mode through a launcher. You set it up in the profile."
- **NN1 · Nothing selected when the popover opens:** the details side says "Pick an app on the left." and Add Profile is disabled until one is picked. Rejected: preselect the first app without a profile (NN2).
- **OO1 · "Type an exe name…" shows a text field on the details side** ("Exe name", placeholder "cs2.exe"); the details below fill in as you type, and the list selection clears. Rejected: the old separate dialog (OO2).
- **PP1 · "Choose from Applications…" shows the picked app on the details side** with Running Yes/No; the list selection clears; the file picker is a sheet on the Profiles window and the popover stays open behind it; cancelling returns to the popover as it was. Rejected: adding it to the list (PP2).
- **QQ1 · Search filters by name, bundle ID and exe name;** with no match the list says "No running app matches." Rejected: name only (QQ2).
(All four Grimm, 2026-12-15.)

**+ popover built (2026-12-15):** `App/AddProfilePopover.swift`, an AppKit NSPopover (so it can stay open behind the file picker) with the SwiftUI content of layout B; the old + menu and the "Type an exe name" dialog are removed. Search and the kind/match labels are in `Config/ProfileList.swift` with unit tests; 94 tests pass. **Made during the build:** an app picked with "Choose…" or typed that already has a profile shows "Has a profile." with Add Profile greyed out (a listed one goes to its profile, per JJ); the Running line says "Yes" / "No". Reduce Motion check dropped (Grimm: irrelevant).
- **RR1 · "Choose from Applications…" and "Type an exe name…" are plain buttons in the bottom row**, left of Cancel / Add Profile (Grimm, 2026-12-15, after the retest: as links they looked bad and unintuitive). Rejected: full-width buttons under the list (RR2), one "Other App" pop-up button (RR3).

**Step 2d closed (Grimm, 2026-12-15):** the checklist in docs/testing.md passed; RR1 accepted from the screenshot. Next: 2e, the launcher.

---

## 2026-12-15 · Phase 2 · Step 2e: plan after GG1, and the spikes so far

**2d's launcher architecture, adjusted for GG1 (Grimm approved, 2026-12-15).** Sleight no longer forces Game Mode, so:
- Point 4 goes: a failed in-game check no longer forces Game Mode. It marks the launcher broken and notifies (Q1, R2); the game plays on without Game Mode.
- Point 5 stays, minus forcing: a failed pre-flight starts the game through CrossOver's normal path, marks the launcher broken and notifies.
- The check gets simpler: Sleight never sets `console_mode_changed` itself any more, so `= 1` while the launcher's game runs can only mean macOS gave the game Game Mode.

Order: spikes (hard rule 8), then the build, then the UI and copy decisions brought to Grimm as options (menu line, notification text, how steps 3–4 show working / unverified / broken, re-learning, a launcher opened after its profile is gone).

**Spike 5: a bundle Sleight writes and signs ad hoc (`spikes/adhoc-bundle/`).** macOS 27.2.1.
- A bundle written by a program (executable written as bytes, Info.plist marked as a game), signed with `/usr/bin/codesign --force --sign -` and opened with `NSWorkspace.openApplication`: **opened at once, no prompt.** `spctl --assess` says "rejected", as it does for any ad hoc code; Gatekeeper only checks quarantined files at launch, so that's informational.
- **`FileManager.copyItem` carries `com.apple.quarantine` across** (source marked as a downloaded file would be), and re-signing doesn't remove it. A quarantined ad hoc launcher would be blocked by Gatekeeper. Reading the bytes and writing a new file carries no flag.
- Every file the process wrote also got `com.apple.provenance` (macOS's own tag for files an app writes). It's not a quarantine flag and didn't stop anything.
- `/usr/bin/codesign` ships with macOS, so ad hoc signing doesn't need Xcode.

**Decision (follows from spike 5):** Sleight writes the launcher's executable by reading the embedded helper's bytes and writing a new file, never by copying the file, so a downloaded Sleight's quarantine flag can't reach the launcher.

**Spikes 2 and 3, first half (dry run, no game; `spikes/launcher-probe/`).** The probe is its own ad hoc app with no permissions, like Sleight (`CGPreflightScreenCaptureAccess()` = false).
- Spike 2: `sysctl(KERN_PROCARGS2)` reads another same-user process's exec path, arguments and full environment, and `proc_pidinfo(PROC_PIDVNODEPATHINFO)` its working folder, **also for a process with hardened runtime** (tried on Sleight). Whether Wine leaves a game's arguments readable (it rewrites the process name in memory) is for the CS2 session.
- Spike 3: without Screen Recording, `CGWindowListCopyWindowInfo` gives each window's owner, layer and bounds, not its title. **On a notched screen, size alone can't tell fullscreen from maximised:** a native fullscreen window sat at y=33, height 923 (display 1470×956, safe-area top 32); an ordinary maximised window sat at y=34, height 922. An exact "window = display" rule misses native fullscreen; a tolerant one also catches maximised windows. In fullscreen, Finder's desktop window leaves the list and a notch-strip window (`MenuBarAgent`, layer 25) appears; the menu bar's window stays listed. Both are undocumented. Which rule Sleight uses waits for what CS2's own window looks like.

**Still to run, in one CS2 session (step sheet: `spikes/launcher-probe/README.md`):** spike 1 (what NSWorkspace reports for the launcher's process after it execs into the game), spike 2 on a Steam-started CS2, spike 3 on CS2's real window, spike 4 (the Phase 0 launcher with Steam not running), and spike 6 (a banner over the fullscreen game).

**CS2 session, first try (Grimm, 2026-12-15): the Phase 0 launcher failed with Steam not running.** Logs: `~/Library/Logs/sleight-spike-launcher.log`, `sleight-spike-probe.log`, Steam's `logs/console_log.txt` in the bottle.
- **Spike 4:** the launcher did start Steam (`-silent`, so Grimm saw no window), but "web helpers up + 8 s" sent CS2 off 12 s in; Steam logged "System startup time: 26.57 seconds", 16 s later. CS2 quit within 4 s with an error. Grimm's second try came while Steam was still starting; the launcher saw `steam.exe` and didn't wait. **Waiting only for Steam's process is not enough.**
- **Steam started by the launcher made the launcher look alive:** the launcher's process was gone, but macOS listed it as "exited-with-subordinates" (Grimm: "the launcher keeps running in the background"), because Wine's server and Steam were its child processes.
- **Spike 1 (from the few seconds CS2 ran):** after the exec, NSWorkspace reports the process as the **launcher**: name "CS2 Launcher B", the launcher's bundle ID and bundle URL, executable `wineloader` (in `winetemp-…`), activation policy regular. **Not `cs2.exe`**, so today's matching by exe name misses a launcher-started game: Sleight must also match the launcher's bundle ID (acceleration and scroll included). It appeared in `runningApplications` ~4 s after the exec, not at launch.
- **Spike 2 (same process):** `argv` is readable: `argv[0]` the game's Windows path, then the arguments (`-steam -nojoy -novid -high`). The working folder is readable (the bottle path plus the game's `bin/win64`). **The environment read back empty** (0 entries); Wine seems to reuse that memory. Whether a Steam-started CS2 is the same: run B.
- Game Mode (`console_mode_changed` and `fullscreen_gaming_session_changed`) read 1 about 2 s after the exec, before CS2 had a window.

**Spike launcher changed for the rerun:** Steam is opened through CrossOver's own "Steam (Steam CS)" shortcut with `open` (LaunchServices), so it's not the launcher's child and CrossOver handles it as usual (Grimm: CrossOver's own game shortcuts open CrossOver too). Before CS2 starts, the launcher waits, even when Steam is already running, for two candidate "ready" signals and logs when each arrives: (a) `HKCU\Software\Valve\Steam\ActiveProcess` `ActiveUser` ≠ 0, read through `wine reg query` (~0.4 s; asked only once `steam.exe` runs, so it never starts Wine's server itself); (b) a new "System startup time" line in Steam's console log. Note: CrossOver and Steam write `\r\n` line ends, which Swift counts as one character: split on `isNewline` / `isWhitespace`, never on `"\n"`.

**CS2 session, second try (Grimm, 2026-12-15): the launcher works with Steam not running.** CS2 opened normally; Grimm saw the rocket icon; no Game Mode notification (as in Phase 0: Apple's agent withdraws it).
- **Spike 4 answered:** opening CrossOver's "Steam (Steam CS)" shortcut through LaunchServices also opened CrossOver itself, as its own shortcuts do. Steam's window showed. CS2 started cleanly once Steam was ready, and after CS2 quit the launcher no longer showed as running (no "exited-with-subordinates").
- **Ready signals:** (a) `ActiveUser` ≠ 0 came **4.5 s** after opening Steam, far too early (the value seems to be left from the previous Steam session); (b) Steam's "System startup time" line came at **20.4 s**, and CS2 started fine after it. **Signal (a) can't be trusted alone; (b) worked.** (b) is an undocumented log line, so the real launcher needs a fallback (a time limit) and must count a missed signal as a pre-flight problem, not wait forever.
- **Spike 1 confirmed** over CS2's whole 74 s run: the process stays "CS2 Launcher B" (launcher bundle ID, executable `wineloader`) throughout. Also: `proc_pidpath` once returned `gameoverlayui64.exe`, another hard link to the same Wine loader in `winetemp-…`, so **a Wine process's file path doesn't say which game it is**; its `argv[0]` does.
- **Spike 2:** the environment again read back empty; `argv` and the working folder were readable.
- **Spike 3, the real window:** CS2 in fullscreen has **one window on layer 26** (above the menu bar, 24), exactly the display (1470×956 at 0,0, notch area included), owned by the game's process. A maximised ordinary window is on layer 0 with its top at y=34. So **"the front app has a window exactly the size of a display, on any layer from 0 up" tells CS2's fullscreen apart from maximised**, at least on this setup. Windowed CS2 not yet seen.
- **Spike 6 not tested yet:** the probe only looked at layer-0 windows, so it never counted CS2 as fullscreen and never posted its banner. Fixed (any layer from 0 up); rerun pending.
- `console_mode_changed` went to 0 about 10 s after CS2 left the front and back to 1 when it returned (Apple's hysteresis, as in Phase 0).

**CS2 session, last runs (Grimm, 2026-12-15): spikes 1–5 answered, 6 answered for the launcher's case.**
- **Spike 4, Steam already running:** the ready wait passed at once (both signals already there), CS2 started fine.
- **Spike 6, a banner over the fullscreen game:** the probe posted its test notification 10 s after CS2 was front, fullscreen and in Game Mode (`add` returned no error). **Grimm saw nothing.** `getDeliveredNotifications` listed 0 at +2 s and +6 s and 1 at +15 s. So macOS accepted it, but it didn't show as a banner over CS2, whose window sits on layer 26, above where banners usually draw (not checked which), or held back while the game was in front. **Q1's premise, a banner over the game, doesn't hold.** How a broken launcher is reported instead goes to Grimm as options before 2e's UI is built.
- **Spike 3:** CS2's fullscreen window was exactly the display on layer 26 every time it was front. During the display-mode change it briefly showed as 1470×984 at y = −28, then once as the full display on layer 0 for about a second; windowed CS2 at the display's own size would match "exactly the display" too. **Rule for 2e: front and fullscreen = the front app has a window exactly a display's size, on any layer from 0 up.** Caveat noted: a game windowed at exactly the display size would count, which could mark a launcher broken wrongly. The check should allow for that, e.g. look again before calling it broken.
- **Game Mode signals, read without Xcode or any permission:** `fullscreen_gaming_session_changed` = 1 the whole time a recognised game runs, front or not, and 0 when it quits; `console_mode_changed` = 1 while the game is front, back to 0 about 15 s after it leaves the front (Apple's hysteresis), 1 again at once on return. **For a Steam-started CS2 both stayed 0** while it was front and fullscreen: no Game Mode without the launcher, as decided in GG1. So `fullscreen_gaming_session_changed` = 1 with the launcher's game running is the signal for HH2's filled icon and for the post-launch check.
- **Spike 2, CS2 started by Steam's Play button:** `NSRunningApplication` shows `cs2.exe`, no bundle ID (as in Phase 0). `argv` is readable: `argv[0]` the Windows path, then the Steam launch options (`-steam -nojoy -novid -high`). The working folder is readable and is the game's **root** (`…/Counter-Strike Global Offensive`), not `bin/win64` as the Phase 0 launcher used. **The environment reads back empty, as for the launcher's process: `WINEPREFIX` and `SteamAppId` can't be learned from it.** What can stand in: the bottle is the working folder's path up to `/drive_c/`; the Steam app ID is in `steam_appid.txt` beside CS2's exe (`730`), or in the `appmanifest_<id>.acf` whose `installdir` is the game's folder under `steamapps/common/` (CS2: `appmanifest_730.acf`, installdir "Counter-Strike Global Offensive"). Which of these Sleight uses, or whether the launcher needs the app ID at all, is decided before building (N2's details).
- **Not a bug: Sleight's menu bar mouse stayed outline** while CS2 ran from the launcher (Grimm). The filled icon (HH2) is part of the 2e build; 2d left it outline. Also per spike 1, Sleight's CS2 profile (matched by `cs2.exe`) does **not** apply to a launcher-started CS2 yet.

- **Spike 6, where it went (Grimm):** the test notification was in **Notification Center** afterwards. So macOS delivers a notification posted during fullscreen CS2, but straight to Notification Center, with no banner on screen.

**Spikes for 2e are done.** Next: the open questions and UI choices go to Grimm as options, then the build.

---

## 2026-12-15 · Phase 2 · Decisions for step 2e: launcher behaviour (Grimm)

After the spikes. Wording, the menu line and how the editor's steps show working / unverified / broken come next, as mockups.

**SS1 · A launcher found broken during play is announced when the game quits** (amends Q1): one banner right after quitting, which can be seen; while the game runs, Sleight's menu shows the problem (M1). Why: spike 6 showed a notification posted during fullscreen CS2 goes straight to Notification Center with no banner. Problems found **before** the game starts (pre-flight) still post a banner at once: nothing covers the screen then. R2 stands: every launch while broken gets its notice. Rejected: at once and again at quit (two notices for one problem), at once only (unseen during play).

**TT1 · The launcher starts Steam through CrossOver's own shortcut for the bottle** (e.g. "Steam (Steam CS)", opened by LaunchServices), so Steam's window shows and CrossOver opens, as with CrossOver's own game shortcuts. Why: Steam then belongs to CrossOver, not the launcher (a launcher-started Steam made the launcher look alive after quitting), and a Steam login prompt can be seen. Rejected: a hidden, silent Steam started by the launcher.

**UU1 · Nothing extra from Sleight while the launcher waits for Steam:** Steam's own window shows it's starting; the game follows when it's ready. Rejected: a menu line, a launcher progress window.

**VV · Steam not ready in 2 minutes: the launcher doesn't start the game.** It gives up, marks the launcher broken ("Steam's ready signal wasn't found") and posts a banner. The ready signal is Steam's "System startup time" log line (spike 4); the registry's `ActiveUser` came far too early. Rejected: starting anyway after 60 s or 2 minutes; a 60 s limit (Grimm chose patience for slow Steam starts with updates or a login).

**WW2 · Any failed pre-flight stops the launch** (supersedes 2d architecture point 5, "start the game through CrossOver's normal path"): CrossOver missing or moved, the bottle or the game's exe not found, CrossOver not giving the bottle's settings, Steam not ready in time. The launcher doesn't start the game, marks itself broken with the reason and posts a banner. Steam's Play button (or CrossOver's own shortcut) still starts the game, without Game Mode. Why: the launcher never plays without Game Mode by surprise. Rejected: starting through CrossOver's normal path on those failures (WW1).

**Technical calls from the spikes, for Grimm's review (not visual):**
- A launcher-started game is matched by **the launcher's bundle ID** as well as the exe name, so the profile's mouse settings apply to it (spike 1).
- **Front and fullscreen** = the front app has a window exactly a display's size, on any layer from 0 up (spike 3), compared with the display's size at the time of the check (so a real display-mode change follows); the post-launch check looks twice before calling a launcher broken, for a game windowed at exactly the display's size. **Measured only for CS2 in fullscreen windowed at the display's own size** (Grimm's setting: 1470 × 956, `fullscreen 0`, `nowindowborder 1`). Other resolutions and true fullscreen weren't tested (Grimm: not needed). If CrossOver letterboxes a different aspect ratio, the rule would likely say "not fullscreen", so that session isn't judged and the launcher stays unverified: a missed confirmation, never a false "broken".
- **Game Mode on** = `fullscreen_gaming_session_changed` = 1 while the launcher's game runs (spike 6 runs); used for the check and for HH2's filled icon.
- **Learning from a normal run (N2):** the Windows path and launch options from `argv`, the working folder as is (the game's root for CS2), the bottle from the working folder's path up to `/drive_c/` (the environment reads back empty, spike 2).
- The launcher's executable is written as bytes, never copied (spike 5).
- Still open: whether the launcher needs the Steam app ID at all (Phase 0 set `SteamAppId`/`SteamGameId` so CS2 attached to the running Steam instead of relaunching), and if so whether it comes from `steam_appid.txt` or Steam's `appmanifest`.

## 2026-12-15 · Phase 2 · Decisions for step 2e: menu, editor, notices (Grimm, from the mockups)

Mockups: real NSMenus and the app's own step rows, rendered in a scratch harness (light and dark).

**A2 · While a profile's game runs, the menu's top line names its Game Mode state and can be clicked:** "Game Mode On: ‹profile›" / subtitle "Started from its launcher."; "Game Mode Not Working: ‹profile›" / "macOS didn't turn it on. Click for details."; "Game Mode Off: ‹profile›" / "Started without its launcher." (a launcher profile's game started from Steam). Clicking opens the profile in the Profiles window. Uses `NSMenuItem.subtitle` (macOS 14.4+; on 14.0–14.3 the subtitle is left out). Item symbols were tried and don't show beside a subtitle on macOS 27, so none. The menu bar mouse is filled while Game Mode is on (HH2). Rejected: grey unclickable lines with the reason on a second line (A1).

**B1 · The launcher's state is step 4's status line** in the profile editor: green "Working. Checked ‹date›, with CrossOver ‹v› and macOS ‹v›."; grey "Not checked: CrossOver was updated to ‹v› since. Start the game from the launcher to check it." (or macOS); red "Broken: ‹reason› (‹date›). The launcher may need an update." Step 3 reads "Launcher ready: ‹name› (Game Mode)" / "You can drag it to the Dock." with Show in Finder, as in the approved mockup. Rejected: a separate "Launcher" row above the steps (B2: says it twice), the steps folding away once set up (B3: moves away from P2).

**N1 · Notices say what happened, then what can still be done:**
- Before the game starts (WW2, not started): title "‹profile› wasn't started." Body: "Its Game Mode launcher ‹reason›. You can still start it from Steam, without Game Mode." (e.g. "can't find CrossOver").
- After play (SS1, sent at quit): title "‹profile› had no Game Mode." Body: "macOS didn't turn it on this time. The launcher may need an update."
- Reasons, in the same plain words everywhere (notice, menu, step 4): CrossOver can't be found; the bottle "‹bottle›" can't be found; the game can't be found; CrossOver changed in a way the launcher doesn't understand yet; Steam didn't finish starting within 2 minutes; the game didn't start inside the launcher; macOS didn't turn on Game Mode.
Rejected: launcher-first titles (N2), a short form (N3).

**Clicking a notice opens that profile in the Profiles window** (Grimm agreed).

**Reverse Mouse Wheel and Pointer Acceleration leave the menu; they live in Settings only (Grimm).** Supersedes 2a's B1 (the menu item) and E1's greyed menu items; E1's "Profile: ‹name›" line stays. **Drops PLAN Goal 4** ("one click in the menu bar to toggle acceleration"). Settings has "Reverse mouse wheel" today but no acceleration switch, so one is added there (A1's setting stays: saved in the config, held while Sleight runs, restored on quit). Decided (Grimm):
- **XX1 · Settings gets a "Pointer acceleration" pop-up: Same as macOS / On / Off**, like the profile editor's pop-ups (Z1). "Same as macOS" (the default, config `"system"`) means Sleight leaves acceleration alone. Rejected: an on/off switch (XX2: no way back to leaving it to macOS).
- **YY1 · While a profile sets reverse or acceleration, Settings still shows the user's own setting, editable, with a grey note under it:** "‹profile›'s profile sets this while the game is in front." The change applies once that app leaves the front. Rejected: greyed out showing what's in effect (YY2, E1's menu style).

**Changed the same day (Grimm, on second thought): pointer acceleration is set only in profiles.** Supersedes XX1, YY1 and 2a's A1 (the manual acceleration setting). To set it for everything, use System Settings. Settings keeps a **read-only line, "Pointer acceleration" with macOS's current value (On / Off), and a short note under it that points to System Settings** (no path, per the Phase 1 rule). There's no switch or pop-up for it in Sleight's menu or Settings any more. The config's `global.pointer.acceleration` is no longer read; a file that has it loads fine and the key is dropped on the next save. With no manual setting, a profile that leaves acceleration out leaves macOS's value alone.
- Follows from it: the profile editor's acceleration pop-up reads **"Same as macOS" / On / Off** (it said "Same as Sleight", and there's no Sleight setting to follow now). The other pop-ups keep "Same as Sleight".
- YY1 isn't built: while Sleight's Settings window is open, Sleight is the app in front, so no game's profile is in effect and the note could never show.

**ZZ1 · Turning Game Mode off when the game has a launcher asks first:** "Turn off Game Mode for ‹profile›?" / "Its launcher, “‹profile› (Game Mode)”, will be moved to the Trash." / **Turn Off** (destructive) and Cancel. The delete-profile alert gets the same second line when there's a launcher. Rejected: "Move the launcher to the Trash?" (ZZ2).

**N1 for games not on Steam:** the not-started notice says "You can still start it the usual way, without Game Mode." **for every game**, Steam or not (Grimm). One wording everywhere.

---

## 2026-12-15 · Phase 2 · Step 2e built (Game Mode launcher), awaiting Grimm's test pass

**Verified before use (hard rule 8):**
- **A missing bottle:** `wine --bottle "<missing>" --no-update --ux-app /usr/bin/env` exits 1 and prints "bottle '…' not found in …" (CrossOver 26.3). No dialog, nothing created. The launcher reads that as "the bottle can't be found".
- **Steam's ready rule, refined from spike 4:** every Steam session in `console_log.txt` starts with a "Client version:" line, so "ready" = the newest "System startup time" line comes after the newest "Client version" line (a Steam that's still starting has a newer session start), and, when the launcher opened Steam itself, is stamped no earlier than that. Fixes the first-try failure where a launcher opened mid-start didn't wait.
- **CrossOver's shortcut apps name their bottle and program in Info.plist** (`CXHelperAppBottleName`, `CXOriginalMenuName`, `CrossOverHelperCommand`), so the launcher finds "Steam (‹bottle›)" and Sleight finds the game's own shortcut (for its icon) by those keys, not by folder names. The game's shortcut is the one whose `.url` opens `steam://rungameid/‹app ID›`, or whose `.lnk` holds the exe's name.

**Built:**
- `LaunchKit/` (shared by the app, the tests and the launcher): `LaunchDetails` (the profile's `"launcher"` block and the launcher's Info.plist), `LauncherProblem`, `LauncherReport` (file + distributed notification), Windows ↔ Mac paths, `SteamLog`, `CrossOverShortcut`.
- `Launcher/main.swift`: the `SleightLauncher` target, embedded in `Contents/Helpers/`. Starts Sleight if needed; pre-flight (CrossOver, bottle, CrossOver's environment, the exe); for a Steam game opens Steam through CrossOver's shortcut if it isn't running and waits up to 2 minutes; then execs Wine's loader on the game in its own process. Any failure: no game, a report, exit.
- `Core/`: `LauncherIdentity`, `ProcessReader` (argv via `KERN_PROCARGS2`, working folder), `LaunchLearner`, `LauncherMaker` (writes bytes, never copies; ad hoc signing; LaunchServices registration; rename and Trash; rewrite when details or the helper change, by a fingerprint in Info.plist), `LauncherHealth` + `launchers.json`, `GameModeSignal`, `FullscreenCheck`, `LauncherText`, `LauncherSupervisor` (learn, sync, check, reports, menu lines, icon). ProfileEngine matches a launcher's bundle ID to its game's profile.
- App: the menu (A2 lines, filled icon, no setting toggles), notices and their click, Settings' read-only acceleration line, editor steps 2–4 (B1), ZZ1, the delete alert's launcher line, "Off · launcher still works".
- The manual acceleration setting is gone (see the change above). 132 unit tests (was 94).

**Made during the build, not decided beforehand (for Grimm to confirm or change):**
- Settings' note: "Change it in System Settings. A profile can set it for one app while that app is in front."; the value reads "Unavailable" if it can't be read. Placed at the end of the first group.
- Step 3 when the launcher can't be written: red "Couldn't be made." (details in the log).
- Two problems not in N1's list: **"CrossOver's Steam shortcut for the bottle “‹bottle›” can't be found"** (a Steam game whose bottle has no Steam shortcut: TT1 opens Steam only through it) and the not-started wording for each reason ("Its Game Mode launcher can't find CrossOver / can't find the bottle “…” / can't find the game / doesn't understand this version of CrossOver yet / can't find CrossOver's Steam shortcut… / didn't see Steam finish starting within 2 minutes / couldn't start the game").
- Step 4's "The launcher may need an update." only follows reasons where the launcher may be behind (CrossOver changed, the game didn't start, no Game Mode), not missing CrossOver/bottle/game/Steam.
- "Not checked" when both changed: "Not checked: CrossOver and macOS were updated since. Start the game from the launcher to check it." A broken launcher also reads "not checked" after an update (it may be fixed).
- "Game Mode Off: ‹profile›" shows only once the launcher exists (before that, step 2's first run would otherwise read "started without its launcher" for a launcher that doesn't exist yet).
- "Game Mode On" needs the signal to be on; in the moment before it is, a launcher game has no menu line.
- A Windows game's sidebar icon is its launcher's (the game's icon, O1) once the launcher exists.
- Turning Game Mode off keeps the learned details in config.json, so turning it on again makes the launcher at once.
- Notices are also shown while Sleight's own window is in front (macOS hides them by default for the active app).
- A launcher's report older than 10 minutes (Sleight wasn't running and couldn't be started) is recorded on step 4 but gets no banner.
- Re-learning on every normal start (K1) overwrites a hand edit of the `"launcher"` block once the game is started from Steam again.

**Known limits:** "no Game Mode" is judged from a system-wide signal, so another recognised game running at the same time would make a broken launcher read as working. The fullscreen rule is measured for CS2 at Grimm's settings only.

### 2026-12-15 · 2e follow-up (Grimm): menu colour M3, Settings S1
- **M3:** the menu's Game Mode line keeps a black title; its second line is coloured: green "Started from its launcher." (on), red "macOS didn't turn it on. Click for details." (not working), grey "Started without its launcher." (off). While the pointer is on the line, both lines turn white (the menu's highlighted text colour), so red and green never sit on the blue highlight. Built as one two-line styled title instead of `subtitle`, which can't be coloured; side effect: the second line now also shows on macOS 14.0–14.3. Rejected: M1 (red title), M2 (red second line only).
- **S1:** Settings stays as built: no note naming profiles. Rejected: S2 (name the profiles that set their own value), S3 (a general note under each setting). YY1 stays unbuilt.

### 2026-12-15 · 2e test pass (Grimm), sections 1–5; bug found in 6
- **Sections 1–5 pass.** Answered the open question (section 5): the launcher doesn't need the Steam app ID. CS2 started with Game Mode On after `steamAppID` was removed. It stays learned and kept; nothing reads it as required.
- **Bug: a launcher rewritten in place was trashed at once.** Changing a profile's match (`cs2.exe` → `cs2x.exe`) gives its launcher a new bundle ID under the same file name. `LauncherMaker.existingLaunchers()` read IDs through `Bundle(url:)` first, which caches by path, so the rewritten launcher read as the old ID and the clean-up trashed it as "no longer wanted". Fix: read Info.plist directly, never through `Bundle` (the direct read already existed as a fallback for this reason). Unit test added; 133 tests pass.
- **Noted, not fixed:** `Versions.crossOver` also reads through `Bundle(url:)`, so if CrossOver updates while Sleight is running, step 4 could record the old CrossOver version until Sleight restarts.
- **Sections 5–8 run by Claude on the fixed build** (config edits, logs, files; details in `docs/testing.md`): all pass. On-screen parts (banner text and click, red step 4, captions, the two alerts) are left for Grimm: computer use can't reach Sleight's windows or Notification Center.
- **Phase 2e checklist complete** (Grimm confirmed the on-screen parts: banners, step 4, captions, alerts). Phase 2 is done.
- **"Made during the build" list (2e build entry): all 12 confirmed by Grimm (2026-12-15).**

### 2026-12-15 · "May need an update" wording (Grimm): W1
- **W1:** where the launcher itself may be behind (CrossOver changed, the game didn't start, no Game Mode), step 4 and the no-Game-Mode banner end with "Start it once from Steam, then try the launcher again. If it still fails, Sleight may need an update." It replaces "The launcher may need an update.", which pointed at something nothing in the window can do: a launcher is only updated by a newer Sleight, which rewrites its launchers on start (helper fingerprint). A Steam start re-learns the launch details, which fixes stale ones. One constant (`LauncherText.tryAgain`) feeds both. Rejected: W2 ("Sleight may need an update." alone, no first step).
- **What happens behind it:** CrossOver changed → a spike on the new CrossOver, then the launcher is adjusted; the game didn't start → stale details (fixed by the Steam start) or the same as CrossOver changed; no Game Mode → a spike on what the new macOS needs, then the launcher's Info.plist keys. A rebuilt Sleight rewrites every launcher by itself.
- Rendered: step 4 wraps to three lines at the editor's default and narrowest widths, light and dark.

---

## 2026-12-15 · Phase 3 · Smooth scrolling: model and controls (Grimm)

Before any Phase 3 code. Studied, not copied: LinearMouse's smoothed scrolling (`SmoothedScrollingEngine.swift`, `SmoothedScrollingTransformer.swift`, MIT). It feeds macOS's point deltas into a velocity model with decay (a push that coasts), runs a 120 Hz timer, posts pixel events with scroll and momentum phases, and smooths trackpads too. Sleight takes a different model (3A) and never touches trackpads (hard rule 3).

**Build order (same pattern as Phase 2, each with its own check):** 3a spike (how apps take Sleight's synthetic pixel scrolls with phases; a display-synced loop on the tap's thread), 3b engine with no UI (defaults tuned by feel through `config.json`), 3c UI (mockups and screenshots first), 3d test pass.

**Decided (Grimm, all as recommended):**
- **3A-a · One notch = a fixed distance (the step).** Each notch adds exactly one step to where the scroll is heading, and the scroll eases there. The Smoother counts notches (the sign of each wheel event) and ignores macOS's own wheel acceleration (Phase 0: fast spins arrive multiplied up to ×9), so a step is always the same distance. Rejected: 3A-b (macOS's distances × a multiplier: "step" would stop being a distance), 3A-c (a push that coasts, LinearMouse's model: distance would depend on two settings working together).
- **3B-a · "Speed" = how quickly each glide finishes, snappy to floaty** (the glide's duration). With step being the distance, a speed multiplier would only repeat it. Rejected: 3B-b (speed = how much faster fast spins get).
- **3C-b · Fast spins get a gentle, fixed boost when notches come quickly**: internal, not a setting, tuned in 3b. Rejected: 3C-a (none: tedious on long pages), 3C-c (a third slider).
- **3D · How the controls look: chosen from mockups in 3c.** Claude's lean: two plain sliders with labelled ends, no numbers (3D-a); also mocked: sliders showing values (3D-b), presets plus Custom (3D-c).
- **3E-a · Live preview: a small sample panel under the sliders** that the wheel scrolls with the settings as they are being dragged. Rejected: 3E-b (a curve drawing: shape, not feel), 3E-c (none).
- **3F · Behaviour:**
  - Speed and step are global only. A profile's smoothing keeps its three choices, Same as Sleight / On / Off (like reverse), which become live in 3c. Confirmed after Grimm asked whether On / Off would do: with only two, a profile pins whatever Settings said when it was made, so a later change in Settings wouldn't reach that app. "Same as Sleight" follows it.
  - Horizontal scrolling (shift+wheel, a tilt wheel) is smoothed with the same settings.
  - Changes apply live, no Apply button; a "Restore defaults" button.
  - While smoothing is off, its sliders are hidden, not greyed.
  - Reduce Motion doesn't switch smoothing off: the user turned it on themselves.

**Architecture (Claude, for review):** the tap callback swallows a wheel event and only notes the notch (direction, axis, time): arithmetic, no allocation (hard rule 5). The animation runs on the tap's own thread, synced to the display under the pointer, so tap and animation share state without locks and a main-thread stall can't make scrolling hitch; it stops when the glide ends (no CPU at rest). Reverse flips a notch before smoothing. Posted events are pixel, continuous, tagged (hard rule 4). If the tap is removed, the Mac sleeps or smoothing is switched off mid-glide, Sleight posts an "ended" event so no app is left mid-scroll.

### 2026-12-15 · 3a spike: first findings (Claude)
- **A display link drives the glide on a background thread.** `NSScreen.displayLink(target:selector:)` (macOS 14+) added to a non-main thread's run loop fires there at the display's rate (60.0 Hz on the built-in display), and pauses cleanly when idle. So the Smoother can share the tap's thread, as planned (3F architecture).
- **The 3A-a model adds up exactly:** 3 notches × 120 px posted −360 px; whole pixels per event, the fraction carried to the next.
- **Scrolls posted to one app directly (`postToPid`) don't scroll a background window** (Finder, with and without phases), so phase behaviour per app is checked with the real wheel by Grimm (docs/testing.md, Phase 3a). Not a path Sleight would use anyway.
- Still open: which phase scheme (none / scroll / momentum) each test app handles well.

### 2026-12-15 · 3a closed: the Smoother posts scroll, then momentum (Grimm)
Grimm ran all three schemes with the real wheel in Safari, Chrome, Finder, Xcode, Preview and Ableton (docs/testing.md, Phase 3a):
- **none:** fine, but pages never stretch at the edges (a hard stop, like an unsmoothed wheel).
- **scroll** (began/changed/ended): fine; whether pages stretched: Grimm isn't sure (probably not).
- **momentum** (scroll phases while notches arrive, the rest of the glide as momentum begin/continue/end): fine, stops cleanly with no drift, pages stretch and spring back, feels clean.

**Decision: scroll then momentum.** While notches keep coming, the glide is a gesture (scroll phase began, changed); once ~60 ms pass with no notch, it ends the gesture and posts the rest as momentum, closed by "momentum ended". A new notch during momentum ends it and starts a new gesture. Why: it passed every check and is the only scheme confirmed to rubber-band like a trackpad; the coasting end is labelled the way apps expect. Rechecking "scroll"'s edges couldn't change the pick.
Also seen: fast spins feel like slow ones in the spike (no boost yet; 3C-b is built in 3b).

---

## 2026-12-15 · Phase 3b · The Smoother engine, built (awaiting Grimm's test pass)

**Built:**
- `Core/Smoother.swift`: the pure engine (no clock, events or threads). Notch counting with sign only (3A-a); exponential ease where `duration` = 4 time constants (≈ 98 % done), finished below half a pixel; whole pixels per event with the fraction carried, so N slow notches are exactly N steps; a notch against the glide drops what's left; labels per 3a.
- `Core/SmoothAnimator.swift`: the driver on the tap thread. One display link per screen, made on the main thread (they come from `NSScreen`) and handed over with `CFRunLoopPerformBlock`; the glide plays on the screen under the pointer when it starts (`CGGetDisplaysWithPoint`, no AppKit off the main thread). Posts pixel events with the phase fields, the last notch's modifier flags, and the tag. Rebuilt when screens change; glides closed before sleep, when the tap is removed and when Sleight quits (the tap thread now waits up to 0.5 s for that on the way out).
- `ScrollRouter` hands wheel events to the Smoother when smoothing is on (it reverses there) and the tap swallows the original; if the Smoother can't take it (no display link yet), the event is only reversed, as before. The tap callback reaches the Smoother through its own thread, no lock.
- Config: `global.scroll.smooth` gains `step` (px, default 120) and `durationMs` (default 200); out-of-range hand edits are held to 10–1000 px and 50–1000 ms (guard rails only; the sliders' ranges come with the UI in 3c). `ScrollSettings` carries `smooth: SmoothSettings?` (nil = off); a profile still only switches smoothing on or off (3F).
- No UI changes: the Settings toggle and the profile pop-up stay greyed until 3c.

**Made during the build, not decided beforehand (internal; for Grimm to confirm or change):**
- **Fast-spin boost constants** (3C-b): a notch within 60 ms of the last one on the same axis adds ×0.15 to the multiplier, up to ×4; any slower notch or a turn-back resets it to ×1. Tracked per axis, so a notch on the other axis doesn't count. Starting values, to tune by feel.
- **Gesture window:** 60 ms with no notch ends the gesture and starts momentum (as in the spike).
- **A screen change mid-glide ends the glide** (its display link is replaced).
- **The glide stays on the display it started on** even if the pointer moves to another screen mid-glide; the next glide picks the new one.
- **Modifier keys** of the latest notch are copied onto every event of the glide (so ⌘+scroll zoom keeps working); untested yet (testing.md 3b §4).

### 2026-12-15 · 3b test pass (Grimm): shift+scroll fixed, tuning moved to 3c
- **Passed:** the six apps, fast spins, reverse, ⌘+scroll zoom, a profile with smoothing off, the trackpad untouched. Scripted by Claude: fast-spin totals exact (10 notches 17 ms apart → 2010 px), `step` edits apply live, quitting mid-glide sends the closing label.
- **Bug: shift+scroll stayed vertical.** macOS leaves a shift+wheel event vertical with Shift held; AppKit turns it sideways in each app, but only for wheel events, not for the trackpad-like events the Smoother posts. **Fix:** with Shift held and no horizontal notch, the Smoother glides the notch sideways itself, same sign (as AppKit does), and Shift stays on the posted events. Unit tests added (165 pass). Why the conversion must be AppKit's and not in the event: Sleight's tap reads both axes, so a shift-notch already sideways in the event would have glided sideways before the fix.
- **Tuning (step, duration, fast-spin boost) moves to 3c** (Grimm): easier to judge with the controls in the app. The "made during the build" values stay until then.
- **Recheck passed (Grimm):** shift+scroll glides sideways, the same way as before smoothing. **3b is closed.**

---

## 2026-12-15 · Phase 3c · The smooth-scrolling controls (Grimm)

Mockups (scratch harness, light and dark): 3D-a plain sliders, 3D-b sliders with values, 3D-c presets with sliders under Custom; then presets with the sliders always visible.

- **3D-d · Presets and plain sliders, both, sliders always visible.** A segmented "Feel" control (presets + Custom) above two plain sliders with labelled ends and tick marks: Step (Short … Long) and Speed (Slow … Fast). Picking a preset moves the sliders to its values; dragging a slider selects Custom. Why: you see what a preset does, fine-tuning from it is one drag, and the window doesn't change height when switching. Rejected: 3D-a (sliders alone), 3D-b (sliders with values: the numbers mean little, and speed in ms reads backwards), 3D-c (sliders only under Custom: presets stay black boxes, and the window grows).
- Shown in every mockup and not objected to: smoothing gets its own group under Reverse and Pointer acceleration; the live preview is a box of numbered lines ("Line 1…", 22 pt apart, so a notch's distance can be counted) with "Scroll here with the mouse wheel to try the settings." under it; "Restore Defaults" at the group's bottom right; with smoothing off the group is only its toggle.
- **Still open:** the preset names (Soft / Standard / Quick are placeholders) and every value (preset values, slider ranges, defaults): settled by feel once the controls are built. The wording (Feel, Step, Short/Long, Speed, Slow/Fast) is placeholder until then too.
- **Behaviour agreed before the build (Grimm):** picking a preset moves both sliders and applies at once; dragging a slider selects Custom; sliders snap to 10 tick marks; Restore Defaults = Standard; on a second visit the preset is worked out from the saved values (nothing extra saved); the preview uses the live settings and starts at Line 1 when the window opens; with smoothing off the group is only its switch and the values are kept; no hover effects; Reduce Motion changes nothing (3F). The profile editor's Smooth scrolling pop-up becomes active.

### 2026-12-15 · 3c built (awaiting Grimm's pass and tuning)
**Built:** `Config/SmoothScale.swift` (the two sliders' 10 marks each, and the presets as mark positions), model bindings (`smoothScrolling`, slider positions, `smoothPreset`, `applySmoothPreset`), Settings' smooth-scrolling group (`SmoothScrollingSection`, `TickedSlider`, `SmoothPreview`), a fresh Settings view each time the window opens (preview back to Line 1), the profile pop-up active, "Not built yet." gone. 173 unit tests pass (8 new). Rendered with the real view, light and dark: Standard, Custom, off.

**Made during the build, not decided beforehand (for Grimm to confirm or change):**
- **Each slider is a table of 10 values, not a straight line,** so the marks can sit where the feel changes. Placeholders: Step 40, 60, 80, 100, 120, 150, 180, 220, 270, 330 px; Speed (slow → fast) 500, 420, 350, 300, 250, 200, 170, 140, 115, 90 ms. Presets (mark positions): Soft (100 px, 350 ms), Standard (120 px, 200 ms, = the defaults), Quick (180 px, 115 ms).
- **Picking "Custom" by hand changes nothing:** Custom isn't a value of its own, it shows whenever the sliders aren't on a preset. Clicking it while on a preset leaves the preset selected.
- **Restore Defaults is always enabled,** even when already on Standard.
- **A hand-edited value between marks** (config.json) shows at the nearest mark, and the preset reads Custom; dragging the slider then snaps it to a mark.

### 2026-12-15 · 3c pass (Grimm)
- **No Restore Defaults button** (Grimm): the Standard preset already is the defaults, so a second way back is redundant. Removed; supersedes "Restore Defaults = Standard" in the agreed behaviour.
- **The rest of the 3c build is accepted as it is** ("the rest is fine"), so the "made during the build" list stands: the slider tables, the presets Soft / Standard / Quick and their values, Custom doing nothing when picked by hand, a hand edit showing at the nearest mark. The values can still be retuned after daily use (3d).

---

## 2026-12-16 · Phase 3d · Fast spins use macOS's curve (Grimm)

Grimm's first days on his own settings (step 60 px, speed 90 ms): "feels great apart from much too little fast spin boost", and a little too steppy (separate entry when decided).

**Why the 3C-b boost was weak:** it grew by ×0.15 per quick notch, so a hard flick (about 5 notches) reached only ×1.6 before it was over; the ×4 cap needed 20 quick notches in a row.

**Options given:** A stronger numbers for the same boost (a flick still starts slow); B Sleight's own speed curve (boost from how fast notches arrive now); C macOS's own wheel acceleration for fast notches, a slow notch still exactly one step (recommended).

- **3C-d · C, macOS's curve (Grimm).** Supersedes 3C-b, and partly 3A-a: a slow notch is still exactly one step, but a fast one is worth as many notches as macOS says. The boost is no longer Sleight's own, so there's nothing internal to tune, and it follows the System Settings scrolling speed. Why: it's the curve Grimm's hands already know, and it responds to a flick at once.

**Measured on Grimm's wheel** (Keychron M6 8K, scratch logger before Sleight's tap, 253 events; rule 8):
- Slow notch: `line 1, point 1, fixed 0.100`, always.
- Fast notches come 14–24 ms apart; flicks 300–500 ms apart. Within a spin fixed-point climbs 1.2 → 2.3 → 7.4 → 11 → 12–15 (line = the same, rounded; point ≈ fixed × 10, except the slow notch's point 1).
- So the multiplier is the fixed-point value, never below 1 (the slow notch's 0.1 counts as one), capped at 40 (Grimm's peak ≈ 14.7) so a strange device value can't fling the page. A long spin on Grimm's step 60: about 35–110 notches' worth instead of 12 × ~1.6.
- Not checked: other mice, or a higher System Settings scrolling speed (the slow notch should stay below 1 and count as one; if a device's slow notch reads above 1, a slow notch would scroll further than the step).

**Built:** `SmoothAnimator.notches(in:)` reads the value, `Smoother.notch(vertical:notches:…)` adds `notches × step`; the old boost and its tuning are gone. 174 unit tests.

## 2026-12-16 · Phase 3d · Steppy glides: soft start on trial (Grimm)

**Cause:** each notch's glide began with its biggest move (exponential ease-out), so every notch started with a jump; at Grimm's 90 ms, 52 % of a notch landed in the first 60 Hz frame (28 % at Standard's 200 ms).

**Options given:** A move Speed slower (no code; the jump stays, smaller); B a soft start (recommended); C drop the fastest Speed marks.

- **3G · Grimm: "A works, but we can try B as a test."** B is built and on in Grimm's build: a critically damped spring per axis, solved exactly per frame, ω = 5.8 / duration so a notch from rest is 98 % done by `duration`. A notch from rest now moves 29 % in its first frame at 90 ms (9 % at 200 ms), and a new notch keeps the current speed instead of restarting. The 3b ease-out stays behind `Smoother.Tuning.softStart` until Grimm decides which stays. Measured through the running app: 3 notches of 60 px → frames 3, 7, 12, 16, 19, 21, 21 px… then the tail, exactly 180 px, every label closed. 177 unit tests.
- **3G-b decided (Grimm, after trying it): "feels great with the soft start."** It stays; the 3b ease-out and the trial switch are removed.

## 2026-12-16 · Phase 3d · Fast spins toned down (Grimm)
With macOS's full curve (3C-d): "much better but a little bit too much now. Should we make it into an adjustable setting?"

**Options given:** A a fixed tone-down, no setting (recommended: "a little too much" is one amount that's off, not a matter of taste, and each slider makes the window harder to read); B macOS's own Mouse scrolling speed as the knob (unverified); C a third slider, Fast spins (reverses 3C-c).

- **3C-e · A (Grimm: "let's try A").** Sleight keeps one notch plus 60 % of macOS's extra: `1 + (macOS − 1) × 0.6`. A slow notch is still exactly one step; faster still always means further. Grimm's measured spin, 1.2 / 2.3 / 7.4 / 11 / 14.7, becomes 1.1 / 1.8 / 4.8 / 7.0 / 9.2. `SmoothAnimator.fastSpinShare`, tuned by feel. 177 unit tests.
- **Tuned (Grimm): 75 %** ("60 % … 75 % might be the sweet spot"). The measured spin becomes 1.1 / 2.0 / 5.8 / 8.5 / 11.8.

## 2026-12-16 · Phase 3d · Standard = Grimm's tuned settings (Grimm)
- **"Make how things are set now the Standard preset."** Standard and the defaults are now step 60 px (Step mark 2 of 10), speed 90 ms (Speed's fastest mark), with the soft start and fast spins at 75 %. One place sets both: `SmoothSettings.standard`; `SmoothScale.Preset.standard` points at the same marks (a test keeps them equal).
- **Open:** Soft (100 px, 350 ms) and Quick (180 px, 115 ms) were placed around the old Standard (120 px, 200 ms). Quick is now slower than Standard and has a bigger step, so the three no longer read as an order.
- **Re-spaced (Grimm: A).** Soft = 80 px, 200 ms (floatier, a little further); Quick renamed **Far** (first Long; renamed by Grimm, it clashed with the Step slider's "Long" label) = 120 px, 90 ms (Standard's snap, twice the distance). Values still placeholders until felt. Rendered light and dark.

## 2026-12-16 · Phase 3 closed (Grimm)
- **3d passed:** "everything holds up", the whole daily-use checklist, on the retuned build (f458727). PLAN's "done when" is met: as good as Mos/LinearMouse in daily use, no stuck momentum or double scrolling.
- The preset values (Soft 80 px / 200 ms, Standard 60 px / 90 ms, Far 120 px / 90 ms) and the names stand. Phase 3 closed; Phase 4 (polish and release) next.

---

## 2026-12-16 · Phase 4 · Steps (Grimm)
- **Four steps, visible work first:** 4a Settings and Profiles polish, 4b About page and icons, 4c Release build and docs, 4d publishing. Why: the README's screenshots and the release build depend on the final UI. Rejected for now: a Release-config build first (Debug and Release share the signing setup and helpers, so the risk is small).
- **4a starts with an audit:** every window and the menu rendered light and dark from the scratch harness; Grimm picks what changes from a list of rough spots with options.
- **Raised, decided in their steps:** an app icon (none exists; proposed for 4b), keeping the SF Symbol menu bar icon (proposed), Settings as one page or tabs (4a), making the repo public (4d).

## 2026-12-16 · Phase 4a · Audit picks (Grimm: "Yes, recommended")
Audit: every window and the menu rendered light and dark (scratch harness). Seven rough spots, each with options; Grimm took the recommended pick for all seven.
- **4A-1 · Sliders line up.** The end words get one fixed width, so the Step and Speed tracks start and end at the same place. Rejected: words under the track ends.
- **4A-2 · Settings stays one page; About is its own small window,** opened from an "About Sleight" item in the menu (normal for menu bar utilities; Settings is already tall). Rejected: tabs (General / Scrolling / About), an About section at the bottom. The window's content is 4b's, from mockups.
- **4A-3 · Launch at login and the permission share one group, no header.** Rejected: keeping two thin groups.
- **4A-4 · Nothing is focused when the Profiles window opens,** so a stray key can't rename the profile (the Name field used to open selected).
- **4A-5 · Finished Game Mode setup collapses to one line.** When all four steps are green (notifications allowed, learned, launcher made, working), the steps become one line: "Launcher ready: ‹launcher›", its step-4 status ("Working. Checked …"), and Show in Finder. Any step grey or red shows the four steps again, so a user who said no to notifications keeps seeing the steps (step 1 is grey). Rejected: keeping the four steps forever (P2 as built).
- **4A-6 · The Profiles window opens taller,** 820 pt where the screen has room, so all four steps fit. Only a first open: after that the window reopens where the user left it (frame autosave).
- **4A-7 · No repeated name in the menu.** The "Profile: ‹name›" line is left out while a Game Mode line already names that profile. Rejected: both lines, one merged line.

### 2026-12-16 · 4a closed (Grimm)
- The checklist (docs/testing.md, Phase 4a) marked passed by Grimm. 4b (About and icons) next.
- **The CS2 launcher incident:** the render harness's launcher sync moved Grimm's `cs2 (Game Mode).app` to the Trash. Finder offered no Put Back (a file trashed by `FileManager.trashItem` can lack Finder's put-back record). Restarting Sleight remade it from config.json's launch details: same bundle ID, so the "working" record in launchers.json still applies. A Dock icon pointing at the old copy has to be dragged in again. Prevention: docs/screenshots.md.


## 2026-12-16 · Phase 4b · About, icons, menu bar (Grimm)
Mockups (scratch, light and dark): About A (Hearsay's layout, always white), B (the same, following dark mode), C (A plus links); icons A mouse, B reverse arrows, C steps into a glide; menu bar A SF Symbol mouse, B the icon's mouse with its axis. All in Hearsay's family (its approved icon and About window).
- **4B-1 · About = B with C's links.** Hearsay's layout: the eye (Hearsay's `GrimmEye.pdf`, converted unchanged from the design system's `grimm-eye-full.svg`), a red rule edge to edge, the name, a serif line, a red stamp, then "Source code · Licence". White in light mode, house black in dark mode with the stamp in `red-light` (contrast). System fonts only, as Hearsay: no bundled fonts, no font licences.
- **Description (Grimm's words):** "Profile-based Game Mode and mouse smoothing. Pretty nifty combination if you ask me." (Hyphen added, Grimm's choice.)
- **Stamp:** `TOOL 01 · V‹version›` / `BY GRIMM · GPL-3.0`. **Sleight is Grimm's TOOL 01** (Grimm). Note: Hearsay's notes and Siphon's brief also say TOOL 01; renumbering them is outside Sleight.
- **Links:** Source code opens github.com/eyeofgrimm/sleight (works for others once the repo is public, 4d). Licence opens the GPL-3.0 text shipped inside the app (works offline, matches the running version).
- **Behaviour (Grimm: "good"):** "About Sleight" in the menu's last group, just above Quit Sleight; opens in front; drag by the background; ⌘W closes; choosing it again brings the same window forward; not resizable; no hover effects, no motion (Reduce Motion changes nothing).
- **4B-2 · App icon A, the mouse:** black squircle, white mouse, the red axis as its seam top to bottom, the wheel a red block on the axis. Drawn by a script in the repo, like Hearsay's.
- **4B-3 · Menu bar B:** the icon's mouse with its axis, as a template glyph; filled (seam and wheel cut out) while a launcher-started game has Game Mode on (HH2). Replaces the SF Symbol placeholder.

### 2026-12-16 · 4b closed (Grimm)
- The checklist (docs/testing.md, Phase 4b) marked passed by Grimm on the rebuilt app (8496f0f). 4c (release build and docs) next.



## 2026-12-18 · Phase 4c · Release build (Grimm)
A test Release build (scratch) built cleanly, all three binaries signed `Sleight Dev` with hardened runtime, `codesign --verify --deep --strict` passing. Two findings: the build was universal (x86_64 + arm64, Xcode's default), and it carried `com.apple.security.get-task-allow` (Xcode injects it because it can't tell a self-signed certificate from a development one; it lets a debugger attach to the running app, so it shouldn't ship).
- **4C-1 · A plain dmg:** Sleight.app and an Applications shortcut, no background art. Rejected: a zip like Hearsay's (recommended, for matching install steps across Grimm apps), both.
- **4C-2 · Apple silicon only** (`ARCHS = arm64`, all configurations). Why: Intel was never tested, and macOS Game Mode only exists on Apple silicon. Intel users can build from source. Rejected: universal, untested on Intel.
- **4C-3 · The README shows two screenshots,** Settings and Profiles. Rejected: one (Settings), none like Hearsay.
- **4C-4 · Releases are built by `tools/release.sh`:** builds Release, refuses an ad hoc signature or the debug entitlement, checks the helpers, makes the dmg, prints its SHA-256. Rejected: a written checklist only.
- **No debug entitlement in Release** (`CODE_SIGN_INJECT_BASE_ENTITLEMENTS = NO` for Release only). Debug keeps it.
- **4C-5 · The dmg window is arranged:** Sleight on the left, Applications on the right, 128 pt icons, a compact window (Finder's layout file, kept in `tools/dmg/DS_Store`, copied in by the release script). Rejected: Finder's default (sorted by name, so Applications sat left of Sleight in a mostly empty window). Note: the layout file stores the window's position; it's set on the main display (bottom-left origin), never on a second screen, or the window opens off-screen for most people.
- **4C-6 · The README opens with the About line,** "Profile-based Game Mode and mouse smoothing. Pretty nifty combination if you ask me." No separate tagline. Rejected: "The wheel turns the other way. Nothing else does." (recommended), "Small tricks for a wheel mouse."
- **4C-7 · README screenshots follow the reader's GitHub theme:** light and dark captures of each window, shown with `<picture>` and `prefers-color-scheme`. Rejected: light only, dark only.
- **4C-8 · The Profiles screenshot shows Counter-Strike 2 with its Game Mode launcher ready,** rendered with launcher sync disabled (docs/screenshots.md). Rejected: a generic app profile.
- **README outline (Grimm: agreed):** opening and who it's for · What it does + screenshots · Requirements · Install (drag, open from Applications, Gatekeeper) · Permissions (Accessibility, Notifications, everything put back) · FAQ (choppy aim under CrossOver: acceleration vs polling rate; why Game Mode needs a launcher; trackpad untouched; uninstall) · Build from source · License and notices.
- **4C-9 · Grimm's marks are reserved, not GPL** (Grimm: "A of course"): the eye mark (`App/GrimmEye.pdf`), the app icon and the menu bar icon. The code that draws the icons stays GPL-3.0; the designs are reserved under GPL-3.0 §7(e). Said in THIRD_PARTY_NOTICES.md and the README's License section; a modified version must replace them. Why: the eye is Grimm's sigil across all work, and a fork wearing it would pass for Grimm's. Rejected: reserving the eye only, leaving both under GPL. **Hearsay** has the same unreserved `GrimmEye.pdf`; left alone for now (Grimm: it isn't done yet).

### 2026-12-18 · Standard is slower (Grimm)
- **"Change the Standard profile to this":** Standard and the defaults are now step 60 px (Step mark 2 of 10, unchanged), speed **170 ms** (Speed mark 7 of 10; was 90 ms, the fastest mark). These are the Custom values Grimm had settled on in daily use. Soft (80 px / 200 ms) and Far (120 px / 90 ms) unchanged; Far is no longer "Standard's speed", just a quicker, longer step.
- Anyone already on 60 px / 90 ms now shows as Custom; nothing is migrated.

## 2026-12-18 · Phase 4d · What goes public (Grimm)
Researched how open-source apps are usually kept: decision records and plans normally live in the public repo, next to the code; publishing app-only snapshots of a privately developed repo is discouraged; history is rewritten mainly to remove secrets, and Sleight's history has none (noreply author email, no tokens or personal data).
- **The repo goes public with its plan and docs** (Grimm: "keep the plan and docs, do as recommended"): PLAN.md, decisions and the testing checklists stay. No history rewrite; the code's citations of decisions keep working. Rejected: app-only, by rewriting history (Grimm's first pick before the research), or by a separate public repo.
- **`spikes/` and `CLAUDE.md` leave git too** (Grimm), kept on his Mac only (`.git/info/exclude`). The Phase 0 spikes stay on disk as the evidence behind the early decisions; CLAUDE.md is the working rules for sessions. The public docs still mention `spikes/` paths (13 times in this log, a few in PLAN.md and testing.md): those now name files only Grimm has. Earlier commits still hold both; harmless.
- **`docs/next-session.md` leaves git** and stays on Grimm's Mac only (`.git/info/exclude`): it's a hand-off between work sessions, meaningless to visitors, and nothing public links to it. Earlier commits still hold it; harmless.
- `docs/testing.md` and `docs/screenshots.md` stay public after all: PLAN.md and this log cite them (17 and 2 times) as the record of each phase's pass.
- **README Requirements:** macOS 26 or later is tested; 14 and 15 are built for but untried, so some features (pointer acceleration especially) may not work there. Rejected: requiring macOS 26; a FAQ entry only.

## 2026-12-21 · Path of Exile 2: two launcher fixes, and Game Mode measured (Grimm: "we should fix that")
Test and numbers: docs/testing.md, "Game Mode in Path of Exile 2".
- **Empty arguments at the end aren't learned.** Path of Exile 2's running process ends its arguments with an empty one that isn't in the command Steam logs for its own start. Only trailing ones are dropped; an empty argument between others can carry meaning. A profile that already has one is corrected the next time the game starts from Steam.
- **"Working" needs Game Mode on for 5 s without a break** (was: the first moment it's on). `fullscreen_gaming_session_changed` went to 1 for 0.1 s before the game was fullscreen, so one look proves nothing. Step 4 turns green 5–10 s later than before; the menu line and the filled icon still follow the signal at once. "Broken" is unchanged: two looks in a row front, fullscreen and off. The rule is now `SessionCheck` (Core/LauncherHealth.swift), pure and unit-tested.
- **Game Mode gave no measurable fps gain in Path of Exile 2** on an M5 MacBook Air (GPU-limited, little running in the background). Matches PLAN §3.2. Not tested: with other apps competing.
- **Sleight will be released** (Grimm, after weighing it against the result above), and the README keeps opening with Game Mode. Rejected: leading with the mouse features (recommended). The README gets its own section after "What it does", "Tell me how it runs": Game Mode properly tested in one game, no fps change there, feedback wanted through Issues. It names only Path of Exile 2 (Grimm: Counter-Strike 2 wasn't really tested). Rejected: an FAQ answer, one line under the Game Mode feature.

## 2026-12-21 · Phase 4c closed, 4d: v0.1.0 (Grimm)
- **4c is complete** (Grimm). The launcher fixes above weren't tried in a game before the release (Grimm's call); unit tests cover them.
- **v0.1.0 is tagged and released on GitHub while the repo is still private.** Grimm makes it public later. The Sleight Dev certificate is backed up (Grimm).
- **CHANGELOG.md** follows Keep a Changelog, with a "Known limits" section added so the untested parts are said up front.

## 2026-12-21 · README rewritten (Grimm: plain, open about the limits, no hype, no "By Grimm")
- **New wording throughout,** simple enough for someone who has never heard of Game Mode or pointer acceleration, checked line by line against the code and docs/testing.md. A Limits section comes right after "What it does", with a warning at the top that points to it. It takes over "Tell me how it runs" and its request for feedback.
- **Replaces 4C-6** (opening with the About line): the README opens with what the app does, Game Mode still first. The About window keeps its line. **Replaces 4C-8:** the Profiles screenshot shows Path of Exile 2. 4C-3 and 4C-7 stand (two screenshots, light and dark), now captured at 2x; the Settings one also showed the old Standard speed.
- **Claims corrected:**
  - Tested on macOS 27 only. It said "macOS 26 or later", but every recorded test is on 27.2.1 or 27.3.
  - Wine bug 46976 is closed as fixed in Wine 11 (11.0-rc5, January 2026), and CrossOver 26.3 carries Wine 11.0. The polling-rate advice is now only for an older CrossOver.
  - Apple does have a tool that forces Game Mode (Xcode's `gamepolicyctl`); it said there was no way.
  - Acceleration reaching CrossOver games is a "maybe": PLAN §3.1 never verified it.
- **Limits said for the first time:** only Steam games tried; the game must be on the bottle's C: drive (`WindowsPath.split` finds the bottle by `/drive_c`, read from the code, not tried); one set of mouse settings for all wheel mice; no Magic Mouse test; no automatic updates; English only.
- **Game Mode's effect (Grimm):** the README gives no fps figures and doesn't predict a result. It might help or not, depending on the Mac, the use and the game; the one game measured showed no clear difference.

## 2026-12-21 · Copyright line (Grimm)
- **"Copyright © 2026 Grimm." opens the README's License section.** Nothing named the copyright holder before. It's a legal notice, so it stands beside the README's "no By Grimm" rule.
- **"Version 3 or later" isn't added** (Grimm: only if it becomes necessary). The licence stays stated as GPL-3.0.

## 2026-12-21 · Automatic updates, before going public (Grimm)
Why before: a copy without an updater has to be updated by hand once.
- **U1 · Sparkle 2** (MIT, the first dependency). Why: it already handles failed downloads, bad files and swapping the app safely, and a broken updater can't be fixed by an update. Cost: library validation has to be off (`com.apple.security.cs.disable-library-validation`), because a self-signed certificate has no Team ID. Rejected: our own updater; only a link to the new version. A paid Apple account would avoid that cost, but an individual one puts the legal name in the certificate.
- **U2 · Sleight checks daily; the user clicks to install.** It never restarts by itself. Rejected: installing silently at quit.
- **U3 · It asks once, on the second launch, whether it may check.** Rejected: on from the start.
- **U4 · A new version shows as a line at the top of the menu and a small dot on the menu bar icon.** Nothing pops up. Rejected: the line alone; a notification.
- **U5 · Settings holds both "Check for updates automatically" and Check Now.** The menu has no "Check for Updates…". The menu only shows the update line.

**Spike (`spikes/sparkle-update/`), Sparkle 2.11.0, macOS 27.** A throwaway app signed `Sleight Dev` with hardened runtime, updated from a local server.
- Without the entitlement the app doesn't start: dyld, "different Team IDs". With it, it does.
- **1.0 updated itself to 2.0 and reopened,** from the spike folder and from `/Applications`: no prompt in either, no quarantine flag on the new app, signature valid. The dmg on the server carried a quarantine flag, but a flag isn't sent over HTTP, so what this shows is that Sparkle's own download ends up unflagged. Install to relaunch took under a second.
- **The old copy quit normally** (`applicationWillTerminate` ran), so StateGuard's restore at quit applies to updates too.
- **Refused:** a dmg changed after signing, and an update feed changed after signing (`SUVerifyUpdateBeforeExtraction` and `SURequireSignedFeed` on). With no server, the check fails with an error and nothing changes.
- **Accepted: an ad hoc build signed with the right update key.** The EdDSA key alone decides what gets installed, not the certificate. So that key is as sensitive as the certificate, and `tools/release.sh`'s refusal of ad hoc builds matters more: such an update would also lose the Accessibility permission.
- **Not tested yet:** that the Accessibility permission survives an update. Expected, since both versions have the same designated requirement (bundle ID and certificate). To check on a real Sleight build.

### 2026-12-21 · Automatic updates: how it looks (Grimm, from the mockups)
- **The dot is red.** Rejected: the menu bar's own colour (recommended: 4B-3 keeps colour out of the icon). It's the one exception to 4B-3.
- **Settings: updates are their own group, at the bottom.** Rejected: its own group above "Launch at login"; inside the last group.
- **The update window is Sparkle's own.** Rejected: one in Sleight's style (recommended).
- **The first question is Sleight's own window.** Rejected: Sparkle's, which names a menu item Sleight doesn't have and offers automatic installs.
- **Behaviour (shown with the mockups, not objected to):** the line and dot stay until that version is installed or skipped. Check Now answers under the version number and still offers a skipped version. The question waits for the permission, never appears while a game runs, and closing it counts as Don't Check.
- **Sparkle comes in as a Swift package, pinned to exactly 2.11.0.** `tools/sign_sparkle.sh` signs its helper programs with Sleight's certificate and removes its XPC services, which only sandboxed apps need.
- **The feed is `appcast.xml`, attached to each GitHub release** (`releases/latest/download/`), so a version and its feed entry are published together. It can't be reached while the repo is private.

### 2026-12-21 · Automatic updates: found while testing
End-to-end runs with copies of the app and a local server. Checklist and results: docs/testing.md, Phase 4e.
- **Sparkle ignores requests for a moment after every check,** while it plans the next daily one, without any error. With daily checks on, Check Now found an update and no window opened. `Updates.whenReady` now waits for `canCheckForUpdates`. Rejected: trying again after a fixed delay.
- **Check Now offers a skipped version** as decided, now by looking for the skipped build in the list itself: Sparkle's answer to a quiet check doesn't mention it.
- **"You skipped 0.2.0" disappears once that version or a newer one is installed,** also by hand from a dmg.
- **`SURequireFeedBundleIdentifier` is on:** the list of versions must name Sleight. One update key can serve several Grimm apps, and without this another app's list, signed with the same key, would be accepted. Tried: such a list is refused.
- **A check sends no language.** macOS adds the user's preferred languages to every web request, but the question window says only the version number is sent. Sleight now always sends "en". Seen on the server: `Sleight/0.1.0 Sparkle/2.11.0` and `en`, nothing else about the user.
- **The release script refuses** a version that's already released, a build number that didn't go up, a version missing from CHANGELOG.md, an empty key or one that isn't in the keychain, a wrong feed address, and Sparkle parts not signed like the app. It then writes the signed `appcast.xml`, with that CHANGELOG section as the notes in the update window. The list only holds the newest version.
- **THIRD_PARTY_NOTICES.md is now also inside the app:** Sparkle's licences ask for their text to come with every copy.

## 2026-12-21 · The repo is public (Grimm)
- Made public after v0.2.0, with the update key backed up. Before that, the whole history was searched for keys, tokens, real names and private addresses: none. Checked signed out: pages, README links, pictures in both themes, the dmg and `appcast.xml`.

## 2026-12-21 · The GitHub account is now eyeofgrimm (Grimm)
- **0.2.1 only moves the addresses:** the update feed, the Source code link in About, the release script, README and CHANGELOG.
- **0.2.0 has the previous address built in** and finds updates through GitHub's redirect. The redirect ends if anyone, Grimm included, makes a repo called `sleight` under the previous name, so never make one, and never delete and remake this repo. If it does end, 0.2.0 copies have to be updated by hand. A stranger's feed would still be refused, because it has to be signed with the update key.
- **The history was rewritten** so it carries only the current name: author emails, links in files, and the commit IDs quoted in the docs. Dates, messages and code are otherwise unchanged. Rejected: a fresh repo without the old commits, which would end the redirect.
- **The 0.1.0 and 0.2.0 releases are deleted** (Grimm), once 0.2.0 had updated itself to 0.2.1: those apps still held the previous name. Their tags stay, because `tools/release.sh` compares build numbers with them.
