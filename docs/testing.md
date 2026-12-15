# Manual testing — Sleight

Unit tests cover pure logic (`xcodebuild -scheme Sleight test`). This file covers what only a person at the Mac can check: system-level behaviour. Updated each phase.

Watch Sleight's log while testing:

```bash
/usr/bin/log stream --predicate 'subsystem == "com.eyeofgrimm.sleight"'
```

(Use the full path: in zsh, `log` is a shell builtin.)

**Permission pitfalls** (both hit on 2026-12-15, see docs/decisions.md):
- **Quit Sleight before rebuilding it.** A rebuild re-signs the app on disk; the copy still running no longer matches its file, and macOS won't grant it anything until it's relaunched. (`xcodebuild test` no longer rebuilds the app.)
- **If access is granted but Sleight keeps waiting,** the stored entry may belong to an old ad-hoc build (it's pinned to that exact binary). Quit Sleight, run `tccutil reset Accessibility com.eyeofgrimm.sleight`, relaunch, and grant again from the onboarding window. Check with `/usr/bin/log show --last 5m --predicate 'process == "tccd"' | grep -i sleight`: "Failed to match existing code requirement" means a stale entry.

---

## Phase 1 — Skeleton and reverse

Done when: the mouse wheel is reversed, the trackpad is untouched, and the app survives sleep/wake and the tap being disabled.

### Setup
- [x] `Sleight Dev` certificate exists and `xcconfig/Local.xcconfig` is in place (docs/signing.md). `codesign -dv` shows `Authority=Sleight Dev`.
- [x] **Mos is quit.** Two reversers cancel each other out. Also not in Login Items: on 2026-12-15 it came back with the log-out/log-in test and its reverse cancelled Sleight's (wheel looked "not reversed").
- [x] Debug build, launched from Xcode or with `open` on the built app.

### Permission and onboarding
- [x] First launch without permission: the onboarding window appears; the menu's first line reads "Accessibility Access Needed…".
- [x] Clicking that menu line brings the onboarding window back after closing it.
- [x] On macOS 27+, the onboarding window, Settings row and menu line say "Device Control and Data Access"; on 14–26, "Accessibility". With access off, the Settings row (long label, "Not granted", button) fits without clipping.
- [x] "Open System Settings" opens the Accessibility list with Sleight in it (macOS 27 calls it "Device Control and Data Access") (macOS may show its own prompt the first time).
- [x] Turning Sleight on: within about a second the window says "Access granted." and the button changes to **Done**. The window stays open until Done (or Return, or the close button) is pressed. The menu's status line is gone; Settings shows Accessibility "Granted".

### Reverse
- [x] Wheel scrolls in the opposite direction to before, in: Safari, Finder, Terminal, Xcode, a PDF in Preview.
- [x] Slow single notches and fast spins both feel like the same speed as without Sleight, only reversed. (Checks that all three delta fields stay consistent on real hardware events, not just in the unit tests.)
- [x] Trackpad two-finger scroll and its momentum: unchanged (natural).
- [x] Menu → "Reverse Mouse Wheel" off: wheel back to the system direction straight away. On again: reversed.
- [x] Horizontal follows the same switch: Shift + wheel (or a tilt/thumb wheel) is reversed while "Reverse Mouse Wheel" is on, and not while it's off.
- [x] **Windows come to the front:** with another app in front, open Settings from the menu: it appears on top. Leave it open, switch to another app, choose Settings… again: it comes back on top. Same for the onboarding window via "Accessibility Access Needed…".
- [x] **⌘W closes** Settings and the onboarding window once the window is selected (click it first if macOS didn't make Sleight active).
- [x] Settings survive quit and relaunch; `~/Library/Application Support/Sleight/config.json` shows the values.

### Staying alive
- [x] **Sleep/wake:** Apple menu → Sleep, wake the Mac, scroll: still reversed. Log shows a "…Wake…: checking the tap" line.
- [x] **Tap killed:** Debug menu → "Kill Tap" destroys the tap's connection with no notice (as if it died during sleep). The wheel goes back to the system direction, and within 5 s it's reversed again. Log: "Debug: tap killed from the menu", then "Tap created".
- [x] **Tap timed out:** Debug menu → "Stall Next Scroll (3 s)", then scroll once. Scrolling freezes for about 3 s, then works reversed again. Log: "Tap disabled by the system (timeout); re-enabling". If macOS doesn't time the tap out at 3 s, note it here.
- [x] **Permission revoked while running:** switch Sleight off in Accessibility. Within 5 s the wheel is back to the system direction and the menu shows "Accessibility Access Needed…". Switch it on again: reversed within about a second.
- [x] **Rebuild:** rebuild and relaunch with the certificate: the permission still works, no re-grant needed.
- [x] **Quit:** Quit Sleight: the wheel goes back to the system direction immediately. Nothing else on the system changed.

### Results (2026-12-15, macOS 27.2.1, Keychron M6 8K): all passed
- Magic Mouse check removed: none available. It sends continuous events, the same path as the trackpad, which passed.
- Sleep/wake: lid close gave a real "Clamshell Sleep" + full wake; Sleight checked on wake and found the tap still running (no re-enable or rebuild needed). Lock + display off only fires the screen-wake check.
- Stall: macOS timed the tap out ~3.4 s after the scroll; re-enabled at once, twice.
- Revoke/re-grant: tap removed, then rebuilt 1 s after access came back.
- Rebuild with the certificate: tap created 30 ms after relaunch, no re-grant.
- Kill Tap: rebuilt by the 5 s check, 23 ms to 2.6 s after the kill (the timer doesn't run while a menu is open, so it fires as the menu closes).
- Settings window opened behind the front app, first time and on reopen (found by Grimm). Fixed with `WindowPresenter`: raise the window regardless, after the menu has closed. With real clicks too, macOS activates Sleight only some of the time (Grimm): the window is on top, but sometimes not selected.
- ⌘W did nothing even in a selected window: Sleight had no main menu, so no Close shortcut. Fixed with a hidden main menu (Window → Close ⌘W).
- The old "Disable Tap" item was replaced (see docs/decisions.md): a self-disable is repaired instantly by the callback, so it tested nothing new.

### Launch at login
- [x] Settings → "Launch at login" on: Sleight appears in System Settings → General → Login Items & Extensions, under "Open at Login".
- [x] Log out and in: Sleight is running.
- [x] Off again: removed from Login Items.

---

## Phase 2a — StateGuard, watchdog, pointer acceleration

Done when: the menu toggle changes acceleration live, the System Settings switch agrees, and quitting, killing or crashing Sleight always puts the user's own value back.

**How to tell acceleration apart by feel:** with acceleration **off**, the pointer covers the same distance for the same hand movement at any speed. With it **on**, a slow move covers noticeably less ground and a fast flick noticeably more. Easiest test: move the mouse slowly across the mousepad, then fast across the same distance, and compare how far the pointer went.

Commands (from the repo folder):

```bash
spikes/accel-toggle/accel-toggle --legacy-read      # live value: 1 = acceleration off, 0 = on
defaults read -g com.apple.mouse.linear             # saved key: Sleight must never change it
cat ~/Library/Application\ Support/Sleight/state-journal.json   # present only while Sleight holds a change
pgrep -lx SleightGuard                              # the watchdog
```

### Setup
- [x] Own setting noted: Pointer acceleration **off** (System Settings → Mouse → Advanced… on macOS 27). Every "restored" below means back to off.
- [x] Debug build launched; one watchdog running.

### 1. Menu toggle and System Settings
- [x] Menu shows "Pointer Acceleration" under "Reverse Mouse Wheel"; the checkmark matches the System Settings switch.
- [x] **Hold it.** Click "Pointer Acceleration". Expected: the pointer feels accelerated at once; reopening the menu shows a checkmark. Behind the scenes: live `0`, journal present, saved key still `1`, config `"on"`.
- [x] **The pane agrees.** Open System Settings → Mouse → Advanced…: the Pointer acceleration switch shows **on**.
- [x] **Your change wins.** In that pane, switch Pointer acceleration **off**. Expected: the pointer is unaccelerated straight away (that's macOS). Within 5 s Sleight notices and lets go: journal gone, config back to `"system"`. Reopening Sleight's menu shows no checkmark. Close System Settings.
- [x] **Toggle back from the menu.** Click "Pointer Acceleration" (on, held), then click it again. Expected: unaccelerated again; journal gone; config `"system"`.

### 2. Sleep and reconnect while holding
- [x] Click "Pointer Acceleration" so it's held on.
- [x] **Sleep:** close the lid (or Apple menu → Sleep), wait ~10 s, wake. Expected: still accelerated; checkmark still there.
- [x] **Reconnect:** switch the mouse off with its power switch, wait ~5 s, switch it on, wait for it to reconnect. Expected: still accelerated (a newly connected mouse gets the held value).
- [x] Click "Pointer Acceleration" again to release. Unaccelerated.

### 3. Stop from Xcode
- [x] Quit Sleight from its menu. Open `Sleight.xcodeproj` in Xcode, choose Product → Run (⌘R). Sleight's icon comes back.
- [x] Click "Pointer Acceleration" so it's held on.
- [x] In Xcode, press Stop (■). Expected: the pointer is unaccelerated within a second (the watchdog restored it). Log: "SleightGuard … exited; restoring".
- [x] Relaunch Sleight from Xcode or Finder. Expected: it holds acceleration on again (config is still `"on"`). Click the item to release it.

Results (Grimm, 2026-12-15, with Claude's state watcher): all as expected. The outside change was dropped 3 s after the switch flipped. While nothing was held, Grimm also switched acceleration on and off in the pane; Sleight left both alone, and the saved key followed the switch. The hold survived a lid sleep (wake checks logged) and a mouse power cycle. Xcode's Stop: the watchdog restored 13 ms after Sleight died.

### 4. Log out while holding
- [x] Click "Pointer Acceleration" so it's held on.
- [x] Apple menu → Log Out. (The Claude app quits too.) Log back in.
- [x] Expected: the pointer is **unaccelerated** right after login, before Sleight starts, if it starts at login at all. If Sleight starts at login, it then holds acceleration on again, because config is still `"on"`: release it from the menu.

### 5. Decision D: the saved key wins after a log-out (spike)
Tests the mechanism without Sleight: change the live value only, then log out.
- [x] Quit Sleight from its menu.
- [x] Set the live value to on without touching the saved key: `spikes/accel-toggle/accel-toggle --legacy 0`. Pointer accelerated; saved key still `1`.
- [x] Log out and back in.
- [x] Expected: unaccelerated; `--legacy-read` says `1`. That confirms a restart or log-out after a crash brings your own setting back by itself.
- [x] Relaunch Sleight.

Results (Grimm, 2026-12-15): group 4: at log-out Sleight restored acceleration off (10:07:26); at login it started from Login Items with no leftover to restore and logged "Holding … on (system value off)", so the user's setting was in effect at login. Group 5: live set to on with the saved key at off, Sleight quit; after log-out/log-in the live value was `1` (off) and Sleight (config `"system"`) logged no change: the saved key alone brought it back. Decision D verified.

### Scripted (Claude, 2026-12-15)
- [x] **Quit** via Apple Event (the menu's Quit path) while holding: restored at once; journal gone.
- [x] **Relaunch** with `"acceleration": "on"` in the config: held again at launch.
- [x] **`kill <pid>`** (SIGTERM): "Signal 15 received; quitting normally", restored.
- [x] **Force Quit** (`kill -9`): the watchdog restored 21 ms after Sleight died and removed the journal.
- [x] **Watchdog killed** (`kill -9 SleightGuard`): a new one started 1 s later ("Watchdog exited (status 9) while Sleight runs; starting a new one").
- [x] **Both killed** (watchdog, then Sleight): the change stayed held until relaunch; the relaunch restored it first ("Restoring settings an earlier run left changed"), then applied the setting again.
- Saved key `com.apple.mouse.linear` stayed `1` through every run. Config set back to `"system"` afterwards.

---

## Phase 2b — Profiles, front-app switching, enforce, per-profile scroll

Done when: a profile switches acceleration and wheel reversal as its app comes to the front and leaves it, enforce holds the profile's value, the menu shows the profile (decision E1), and a hand-edited config never loses data.

Profiles are written by hand in `~/Library/Application Support/Sleight/config.json` (decision F1); Sleight picks up each save. Add a `"profiles"` list next to `"global"`:

```json
"profiles": [
  { "name": "Counter-Strike 2",
    "match": { "executableName": "cs2.exe" },
    "whileFront": { "pointer": { "acceleration": "off" },
                    "scroll":  { "reverse": true, "smooth": false } } },
  { "name": "TextEdit test",
    "match": { "bundleID": "com.apple.TextEdit" },
    "whileFront": { "pointer": { "acceleration": "on" },
                    "scroll":  { "reverse": false } } }
]
```

Each setting is optional (left out = follow your own setting). `"enforce": false` inside `pointer` turns enforce off (it's on by default). `smooth` is kept but does nothing until Phase 3.

Watch it with `/usr/bin/log stream --predicate 'subsystem == "com.eyeofgrimm.sleight"'`: "Profile now: …", "Holding …", "Restored …", "Enforce: …", "Config file changed; reloaded …".

### 1. Settings
- [x] Settings shows "Smooth scrolling" under "Reverse mouse wheel", greyed out, with "Not built yet." under it. It can't be switched.

### 2. A profile follows the front app (TextEdit test profile)
- [x] Save the config with the TextEdit profile. Open TextEdit with a long document. Expected: the pointer is accelerated and the wheel scrolls the system direction (not reversed). Log: "Profile now: TextEdit test".
- [x] With TextEdit in front, open Sleight's menu. Expected (E1): a grey "Profile: TextEdit test" line at the top; "Reverse Mouse Wheel" greyed out and unchecked; "Pointer Acceleration" greyed out and checked.
- [x] Switch to another app. Expected: back to your own settings at once (unaccelerated, reversed). Menu: no profile line, items clickable again.
- [x] Switch back and forth a few times quickly: it always ends right.
- [x] Quit Sleight while TextEdit is in front: unaccelerated again. Relaunch Sleight with TextEdit still in front (from Terminal: `open` the app): the profile applies at launch.

Results (Grimm, 2026-12-15): all as expected. Log: the profile came and went with every switch ("Profile now: TextEdit test" / "none", held / restored each time). Quit with TextEdit in front restored acceleration; relaunched in the background (`open -g`) with TextEdit in front, the profile applied at launch.

### 3. Counter-Strike 2 under CrossOver
To feel the profile's "off" you need acceleration on outside the game: click "Pointer Acceleration" in the menu first (checked), and release it afterwards.
- [x] Launch CS2 from Steam. Once it's in front: unaccelerated aim. Log: "Profile now: Counter-Strike 2".
- [x] ⌘⇥ out to another app: accelerated again. Back into CS2: unaccelerated.
- [x] **Wheel direction in CS2:** with `"reverse": true`, then with `"reverse": false` (save the config while the game runs; it applies on the next switch into the game or at once if in front). Note which direction CS2 sees for each, e.g. with the weapon-switch binds. This answers the open question of what Wine's Mac driver passes through.
- [x] Quit CS2: back to your own settings.

Results (Grimm, 2026-12-15): all as intended. Log: "Profile now: Counter-Strike 2" on every switch into the game and "none" on every switch out, so matching on `cs2.exe` works under CrossOver. The wheel in CS2 followed the profile in both settings (`reverse: true` and, after a live config change, `reverse: false`): CrossOver passes Sleight's direction through unchanged.

### 4. Hand-editing never loses data
- [x] Change a profile's `"acceleration"` to `"Off"` (capital O) and save. Expected log: "Profile 1 in the config can't be read, skipped: whileFront.pointer.acceleration: …" and "… not writing the file until it's fixed". Toggle "Reverse Mouse Wheel" in the menu: the file is **not** rewritten (your typo is still there). Fix the typo and save: picked up again, and the next menu toggle writes the file.
- [x] Save the file half-finished (e.g. delete a closing brace). Expected log: "Config changed but can't be read … keeping the last good settings". The file is left as you saved it; no `config.invalid-*` file appears. Fix and save: picked up.

Results (Grimm, 2026-12-15): all as expected. Log: the typo gave "Profile 1 in the config can't be read, skipped: …acceleration: … invalid String value Off" and "not writing the file until it's fixed"; menu toggles left the file as saved. Fixed: "reloaded (2 profile(s))", and the next toggle rewrote the file. The half-finished save gave "can't be read … keeping the last good settings"; no `config.invalid-*` file; once the brace was back the file read again.

### Scripted (Claude, 2026-12-15, with a test profile for Firefox while Firefox was in front)
- [x] Saving a profile, in place (`json.dump`) and as an editor-style replace (`mv` over the file): picked up within ~0.3 s ("Config file changed; reloaded"). The first attempt missed in-place saves: the watch was on the folder only; fixed by also watching the file.
- [x] Profile matched by bundle ID applied at once: "Profile now: Test Firefox", acceleration held on (original off). Removing it: "Profile now: none", restored off.
- [x] A half-written save ("{ \"global\": "): "can't be read … keeping the last good settings", the hold stayed, the file was left as written and not moved aside.
- [x] Enforce on (default): acceleration switched off behind Sleight's back was set back on within 1 s ("Enforce: … set back to on").
- [x] `"enforce": false`: the same change was kept; within 5 s "profile lets go until its app leaves the front".
- Config restored byte for byte afterwards.

---

## Phase 2c — Forced Game Mode while a game runs

Done when (Phase 2): launching CS2 flips acceleration off and forces Game Mode; alt-tabbing restores acceleration but keeps Game Mode; quitting or killing the game restores everything.

Profiles used (in `config.json`):

```json
"profiles": [
  { "name": "Counter-Strike 2",
    "match": { "executableName": "cs2.exe" },
    "whileFront":   { "pointer": { "acceleration": "off" } },
    "whileRunning": { "gameMode": true } },
  { "name": "Calculator test",
    "match": { "bundleID": "com.apple.calculator" },
    "whileRunning": { "gameMode": true } }
]
```

Check Game Mode's real state with:

```bash
/Applications/Xcode.app/Contents/Developer/usr/bin/gamepolicyctl game-mode status
```

"forced always on" = Sleight holds it; "currently automatic" = your normal setting.

### 1. Icon and menu (Calculator test)
- [x] Open Calculator. Within a second the menu bar mouse turns **filled** (decision H2, option A). Sleight's menu shows a grey "Game Mode On: Calculator test" at the top. Calculator doesn't need to be in front.
- [x] Quit Calculator: the icon goes back to the outline at once, and the line is gone. `status` says automatic.
- [x] Force Quit Calculator (⌥⌘⎋) while it holds Game Mode: same result, at once.

### 2. Counter-Strike 2 (Phase 2's "done when")
Turn "Pointer Acceleration" on in the menu first, so the profile's "off" is something you can feel.
- [x] Launch CS2 from Steam. Once it's running: icon filled, "Game Mode On: Counter-Strike 2", and in the game the aim is unaccelerated.
- [x] ⌘⇥ to another app: acceleration back, **Game Mode stays** (icon still filled). Back in: unaccelerated again.
- [x] Quit CS2: icon outline, `status` automatic, acceleration back to your setting.
- [x] Launch CS2 again, then Force Quit it (⌥⌘⎋ → cs2.exe): restored at once.

### 3. Two games at once
- [x] With CS2 running, also open Calculator: the line reads "Game Mode On: Counter-Strike 2, Calculator test". Quit Calculator: still forced, line shows only CS2. Quit CS2: restored.

### 4. Your own change wins
- [x] With Calculator open (Game Mode forced), run `gamepolicyctl game-mode set auto` (full path as above). Within 5 s the icon goes back to the outline and the line disappears; Sleight doesn't force it again. Quit Calculator and open it again: Sleight forces it again.

### 5. Log-out with Game Mode forced
- [x] With Calculator open (forced), log out. Log back in, then check `status`: automatic. (Sleight quits normally at log-out and restores first; forced Game Mode would otherwise survive the log-out, see the 2c spike.)

Results (Grimm, 2026-12-15): all as intended. Log: CS2 held Game Mode from launch to quit while acceleration followed the front app; the user's `set auto` was seen within 5 s ("letting go until the game quits"); at log-out Sleight's normal quit restored Game Mode (13:15:43.98, "Restored Game Mode automatic"), and the watchdog found nothing left 3 s later. After logging back in, Sleight, eqMac and LuLu all came up about a minute late or not by themselves (all three alike, so not Sleight's doing); once Sleight was up, Calculator (restored by macOS) was forced and released normally.

### Not checked by hand
- I1, "Game Mode unavailable: needs Xcode": would need Xcode removed. Covered by unit tests (no tool → nothing changes, nothing journaled) and by the code path that reads the tool's location.

### Scripted (Claude, 2026-12-15, Calculator test profile)
- [x] Calculator launched in the background: Game Mode forced at once ("Holding Game Mode forcedOn (system value automatic)"); quit: "Restored Game Mode automatic".
- [x] Calculator `kill -9`: restored at once (process-exit watch / list update).
- [x] Sleight `kill -9` while forced: the watchdog restored automatic in 32 ms.
- [x] Sleight relaunched with Calculator running: forced again at launch. Sleight quit with it running: restored.
- [x] `gamepolicyctl game-mode set auto` while held: within 5 s "Game Mode changed outside Sleight; letting go until the game quits", left on automatic.
- [x] Menu bar icon captured: outline normally, filled while forced.
- 78 unit tests pass (14 new: Game Mode in StateGuard, `gamepolicyctl` output, ProfileEngine's Game Mode rule, old `"forceOn"` value skipped).
