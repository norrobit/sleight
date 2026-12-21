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

---

## Phase 2d — The Profiles window

Done when: profiles are made, edited, switched off and deleted in the Profiles window and apply at once; hand-editing config.json still works and the window follows it; a profile that can't be read is kept as written; a CrossOver game's profile shows Game Mode and its steps (step 1 works; steps 2–4 wait for 2e); Sleight no longer forces Game Mode.

### Setup
- Back up your config first: `cp ~/Library/Application\ Support/Sleight/config.json ~/Desktop/config-before-2d.json`
- Quit Sleight, build (`xcodebuild -scheme Sleight -configuration Debug build`), open the new build. Signed with Sleight Dev, so the permission should carry over.

### 1. Opening
- [x] The menu shows **Profiles…** above Settings…. It opens a window in front of the current app; ⌘W closes it; reopening puts it back where it was.
- [x] With no profiles: "No Profiles" / "Add one with +."

### 2. Adding: the + popover (decisions II1-a, JJ, MM, NN1, OO1, PP1, QQ1; retest, replaces the + menu that passed on the first pass)
- [x] With TextEdit open, click **+**: a popover opens **upward** from +, arrow at +, titled "Add a profile". Left: Search (focused) and "Running now" with icons, by name, without Sleight. Right: "Pick an app on the left."; Add Profile greyed out.
- [x] Click TextEdit: the right side shows its icon, "TextEdit", "App", "Matches com.apple.TextEdit", and no Running line. **Add Profile** (or Return): the popover closes, a row "TextEdit · App" appears, selected. `config.json` gets a profile matched by bundle ID only.
- [x] **+** again: TextEdit is greyed out with "Has a profile"; clicking it closes the popover and selects TextEdit's profile.
- [x] Search: "text" finds TextEdit; "com.apple" finds the Apple apps; "zzz" shows "No running app matches."
- [x] **Choose from Applications…**: the file picker opens as a sheet on the Profiles window, in Applications, with the popover still there behind it. Cancel: back to the popover as it was. Pick Calculator (not running): the right side shows Calculator, "Matches com.apple.calculator", "Running No". Add Profile adds it. Choose TextEdit: "Has a profile." and Add Profile stays greyed out.
- [x] **Type an exe name…**: an "Exe name" field appears on the right, focused; the list selection clears. Type `Gloomwood.exe`: "Windows game (CrossOver)", "Matches Gloomwood.exe", "Can get Game Mode through a launcher. You set it up in the profile." Add Profile: a row "Gloomwood · Gloomwood.exe · CrossOver". Empty field: Add Profile greyed out. `cs2.exe` once CS2 has a profile: "Has a profile."
- [x] Cancel, Esc, or a click outside closes the popover without adding anything.
- ✗ (Grimm) "Choose from Applications…" and "Type an exe name…" as links look bad and unintuitive.
- [x] (RR1) They are now plain buttons in the bottom row, left of Cancel / Add Profile. Grimm accepted it from the screenshot, no retest (2026-12-15).

### 3. Edits apply at once (decision Y1)
- [x] TextEdit's Reverse mouse wheel → Off; bring TextEdit to the front: the wheel isn't reversed; the menu shows "Profile: TextEdit" with Reverse greyed out. Back to "Same as Sleight": it follows Sleight's own setting again.
- [x] Pointer acceleration → Off: **Enforce** appears, on. With TextEdit in front, turn acceleration on in System Settings: back off within 1 s. Enforce off: your change wins.
- [x] Rename: type, press Return (or click elsewhere): the row and the menu line follow. Empty name (KK1, retested): the field fills with the app's own name ("TextEdit"; a Windows game: "cs2") and that's saved. (First pass: it stayed empty and the profile was named `com.apple.TextEdit`.)
- [x] Smooth scrolling is greyed out with "Not built yet."; a native app's profile has no "While running" section (AA3).

### 4. Profile on/off (decisions EE1, FF-a, FF-b)
- [x] Each profile's editor starts with **Use this profile**, on, with "Sleight applies these settings while the app is in front."
- [x] Turn TextEdit's profile off: the caption reads "Off: Sleight doesn't apply these settings."; the row dims and its grey line reads "Off"; `config.json` gets `"enabled": false`. With TextEdit in front, the menu has no "Profile:" line and its settings don't apply. On again: they apply at once, and the key is gone from the file.
- [x] An off profile still counts as the app's profile: in **+**, TextEdit stays greyed out.

### 5. Game Mode and its steps (CS2 profile)
- [x] Game Mode on: steps 1–4 appear; `config.json` gets `"whileRunning": { "gameMode": true }`. Off: the steps go, and the key is removed. (No warning yet: there's no launcher to delete until 2e.)
- [x] Step 1 reads "Not allowed yet." with **Allow Notifications**; clicking it shows macOS's prompt. Allow: the step turns **green**, "Allowed."
- [x] Turn Sleight's notifications off in System Settings, switch back to Sleight: step 1 is grey, "Not allowed. Problems will show in Sleight's menu only."
- [x] Steps 2–4 stay grey ("Waiting for the game…", "Made after step 2.", "Waiting…"): the launcher is 2e.
- [x] **No more forcing (GG1):** with Game Mode on, launch CS2 from Steam. The menu bar mouse stays an outline, there's no "Game Mode On" line, and `gamepolicyctl game-mode status` (full path in 2c above) says automatic. The profile's mouse settings still apply.

### 6. Deleting
- [x] Select a profile, **−**: "Delete the profile “TextEdit”?". Cancel keeps it. Delete removes it from the list and the file; with TextEdit in front, its settings let go at once. The Delete key does the same.

### 7. Hand-editing still works, and the window follows
- [x] With the window open, rename a profile in `config.json` and save: the list follows within a second, the selection stays.
- [x] Add a profile with a typo (`"acceleration": "Off"`): a greyed row "Profile N · Can't be read. Fix it in config.json."; selected, it shows the reason. Change another profile in the window: it saves, and the typo profile is still in the file exactly as written. Delete the typo row from the window: gone from the file.
- [x] Add a second profile for an app that already has one: its row is greyed, "Not used: another profile for this app comes first." (First try was missing a comma between the two profiles, so the whole file couldn't be read and Sleight paused, correctly; with the comma it worked as intended. That led to LL1.)
- [x] Save `config.json` half-written (delete a closing brace): the editor says "config.json can't be read right now. Changes are paused until it's fixed." and nothing can be changed. Fix it: editable again.
- [x] (LL1, retested) Leave out a comma between two profiles: the note adds "(around line N)", the line of the problem, and the log line gives macOS's reason ("Unexpected character … around line N, column M.").

### 8. Light and dark
- [x] Switch the appearance with the window open: it follows; the green step and grey lines read well in both.

**2d closed (Grimm, 2026-12-15).** Results: everything passed except the empty-name case in 3. Section 7: all passed (the duplicate-profile item after adding the missing comma). Log 15:01: the typo profile was read as unreadable and kept ("Profile 2 … can't be read … kept as written"); the broken save at 15:02 was left alone ("keeping the last good settings and not writing"). Grimm also asked for the + menu to become a window with more details and a confirmation (decision pending).
Log (14:48–14:57): profiles applied and released on every switch to and from TextEdit and cs2; acceleration held and restored each time ("Holding pointer acceleration off (system value on)" → "Restored … on" for TextEdit; on/off for cs2); the empty-name case shows as "Profile now: com.apple.TextEdit"; **no Game Mode lines at all while cs2 ran, so nothing was forced (GG1 confirmed)**. Not in the log: an Enforce put-back ("Enforce: pointer acceleration was changed…") or "changed outside Sleight", so the Enforce item in 3 isn't confirmed by the log. Its logic is unchanged since 2b, where it passed; what 2d adds is the switch saving `enforce`.

### Scripted (Claude, 2026-12-15)
- [x] 94 unit tests pass (was 87; new: empty-name fallback, the broken line in config.json, the popover's search and details). New: unreadable profiles kept in place and as written, editing around them, one profile per app, row IDs that survive a rename, hand-made duplicates, "Same as Sleight" mapping, the CrossOver-game rule, profile on/off. Removed with forcing (GG1): the hold/release Game Mode tests; the restore tests now start from a leftover journal entry.
- [x] Screenshots of the real window, light and dark, from a harness that loads the real views with a sample config in a temp folder and starts nothing.

---

## Phase 2e — The Game Mode launcher

### Setup
- Quit the running Sleight, build and run the new one (`xcodebuild -scheme Sleight -configuration Debug build`, or Xcode). Same certificate and path as before, so Device Control and Data Access shouldn't need granting again; if the menu says it's needed, grant it again (not a tap bug).
- Your config has two cs2.exe profiles ("cs2" and "cs22"); only the first is used, so that's the one that learns and gets the launcher ("cs2 (Game Mode)"). Rename it first if you want "Counter-Strike 2 (Game Mode)".
- Live log: `log stream --predicate 'subsystem == "com.eyeofgrimm.sleight"' --info`. The launcher logs under category `launcher`.

### 1. Menu and Settings (reverse and acceleration left the menu)
- [x] The menu is: [status line if something's wrong] [Game Mode line while a Game Mode game runs] [Profile: … while a profile is in control], then Profiles…, Settings…, Quit Sleight. No Reverse Mouse Wheel or Pointer Acceleration.
- [x] Settings shows "Pointer acceleration" with macOS's value (On/Off) and "Change it in System Settings. A profile can set it for one app while that app is in front." Change it in System Settings, come back to Sleight: the value follows.
- [x] `config.json`'s `global.pointer` key is gone after the next change in Sleight. With no profile in control, acceleration is whatever System Settings says (Sleight holds nothing: no "Holding pointer acceleration" in the log).
- [x] The profile editor's acceleration pop-up starts with "Same as macOS"; the other two still say "Same as Sleight".

### 2. Learning and making the launcher (steps 2–3, N2, K1, L1, O1)
- [x] Start CS2 from Steam's Play button. Within a few seconds: step 2 "Learned." (green); `config.json`'s cs2 profile gets a `"launcher"` block (bottle "Steam CS", the exe's Windows path, Steam's launch options, working folder, `"steamAppID": "730"`).
- [x] Step 3 turns green: "Launcher ready: cs2 (Game Mode)" / "You can drag it to the Dock." **Show in Finder** opens `~/Applications/Sleight/` with it selected. It has CS2's icon. The sidebar row shows CS2's icon too.
- [x] While this Steam-started CS2 runs, the menu's top line is "Game Mode Off: cs2" / "Started without its launcher." (second line grey); clicking it opens the Profiles window on cs2. The mouse icon stays outline.
- [x] Spotlight finds "cs2 (Game Mode)". It opens with no Gatekeeper prompt (tested in 3).

### 3. Starting from the launcher, Steam not running (TT1, UU1, VV, HH2, A2)
- [x] Quit CS2 and Steam. Open the launcher. Sleight shows nothing extra; CrossOver opens and Steam's window shows; CS2 starts once Steam is ready (log: "Steam ready after N s").
- [x] Menu while CS2 runs: "Game Mode On: cs2" / "Started from its launcher." (second line green; both lines white while the pointer is on it, M3), then "Profile: cs2" while it's in front. The menu bar mouse is **filled**. The rocket shows in the menu bar as before.
- [x] The profile's mouse settings apply to the launcher-started CS2 (acceleration off while it's in front: log "Profile now: cs2").
- [x] Step 4: "Working. Checked ‹today›, with CrossOver 26.3 and macOS 27.2.1." (green).
- [x] Quit CS2: the mouse goes back to outline, the Game Mode line goes. The launcher doesn't stay listed as running.

### 4. Steam already running
- [x] With Steam open and idle, open the launcher: CS2 starts within a few seconds.
- [x] Open the launcher while Steam is still starting (right after opening Steam yourself): the launcher waits for Steam, then starts CS2 (log shows the wait).

### 5. Does the launcher need the Steam app ID? (open question)
- [x] Remove `"steamAppID": "730"` from the profile's `"launcher"` block in `config.json` and save (the launcher is rewritten; no notice). Quit CS2, open the launcher. Note what happens: CS2 starts with Game Mode On (the app ID isn't needed), or Steam restarts CS2 itself (menu shows "Game Mode Off"), or something else.
- [x] Put it back (add the line again, or start CS2 once from Steam: it's learned again).
- **Result (Grimm, 2026-12-15):** CS2 started from the launcher with Game Mode On without `steamAppID`. The app ID isn't needed to start the game; it's still learned and kept.

### 6. A launch the launcher stops (WW2, N1, notice click)
- [x] In `config.json`, change the `"exe"` line **inside the `"launcher"` block** (the long Windows path ending in `cs2.exe`) so the file doesn't exist (e.g. `cs2x.exe` at the end) and save. Not `"executableName"` under `"match"`: that changes which app the profile is for. Open the launcher: CS2 doesn't start; a banner "cs2 wasn't started." / "Its Game Mode launcher can't find the game. You can still start it the usual way, without Game Mode."
- [x] Click the banner: the Profiles window opens on cs2. Step 4 is red: "Broken: the game can't be found (‹today›)."
- [x] Open the launcher again: another banner (R2: every launch while broken).
- [x] Start CS2 from Steam: the real exe is learned again, the launcher is rewritten. Then start from the launcher: step 4 back to "Working…".

- **Found on the first try (Grimm, 2026-12-15):** changing `"match"`'s `"executableName"` to `cs2x.exe` instead made the launcher disappear from `~/Applications/Sleight/`. Cause: the new match gave the launcher a new bundle ID under the same file name; Sleight rewrote it in place, then read the folder through macOS's `Bundle` cache, saw the old ID, and trashed it as "no longer wanted". Fixed: launchers are identified by reading their Info.plist directly. Unit test `launcherRewrittenInPlaceReadsAsItsNewID` (failed before the fix). To retest: after the new build, change `"match"` back to `cs2.exe` (the launcher reappears), then a profile's match change should leave a launcher in the folder.

### 7. Sleight not running
- [x] Quit Sleight, open the launcher: Sleight starts (mouse icon appears) and CS2 starts. During play the menu shows "Game Mode On".

### 8. Turning Game Mode off, renaming, on/off, deleting (ZZ1, K1, FF1, FF-b)
- [x] Rename the profile: the launcher is renamed (the old name goes to the Trash, the new one appears in `~/Applications/Sleight/`). A Dock icon you made for the old one may need re-adding.
- [x] Turn the profile off ("Use this profile"): the caption says the launcher still starts the game with Game Mode; the sidebar reads "Off · launcher still works". The launcher still gives Game Mode (rocket, filled mouse); the profile's mouse settings don't apply.
- [x] Turn Game Mode off: alert "Turn off Game Mode for cs2?" / "Its launcher, “cs2 (Game Mode)”, will be moved to the Trash." Cancel: nothing changes. Turn Off: the steps go, the launcher is in the Trash. The `"launcher"` block stays in `config.json`.
- [x] Turn Game Mode on again: steps 2–3 are green at once and the launcher is back.
- [x] Delete a profile with a launcher: the alert's second line names the launcher; Delete moves it to the Trash.
- [x] Break the JSON of another profile (typo) and save: no launcher is removed while that profile can't be read.

### Run (Claude, 2026-12-15, fixed build): sections 5–8 by config edits, logs and files
Driven from `config.json`, the launcher opened with `open`, and CS2 started "from Steam" through CrossOver's Counter-Strike 2 shortcut (it goes through Steam, like Play). Sleight's own windows and the banners can't be reached by computer use (a menu bar app run from the build folder isn't indexed; Notification Center is blocked), so what's on screen is left for Grimm below.
- **5:** "Put it back": re-learned from a Steam start (`steamAppID` 730 back).
- **6:** broken `"exe"` → launcher logged "Launch stopped: gameMissing", CS2 didn't start, `launchers.json` broken/gameMissing, "Notice posted: cs2 wasn't started."; again → a second notice. Steam start → "Learned cs2.exe … Steam app 730", launcher rewritten; launcher start → "working".
- **7:** Sleight quit → launcher logged "Sleight isn't running; starting it", Sleight started, CS2 started, Game Mode signal on, "working".
- **8:** rename ("Counter-Strike 2") → old launcher to the Trash (renamed), new one written. `"enabled": false` → launcher still gives Game Mode, CS2 in front, no "Profile now" (with the profile on, the same start logged "Profile now: cs2"). Game Mode off → launcher to the Trash, `"launcher"` block kept; on → written at once. TextEdit profile made unreadable + cs2's Game Mode off → launcher kept; profile fixed → trashed. Profile deleted → launcher to the Trash; put back → written.
- Config restored exactly as before the run ("cs2", real exe, app ID, Game Mode on). The Trash holds the launchers moved there by these tests.
- Noted: the health record (`launchers.json`) is kept by game identity, so a deleted and re-added profile's launcher still reads "Working" from before.

**On screen, confirmed by Grimm (2026-12-15):** the banners showed correctly during the run above, and the rest below is fine.
- 6: the banner's text; clicking it opens Profiles on cs2; step 4 red "Broken: the game can't be found (‹today›)." (break the exe again to see it, then start from Steam to fix).
- 8: the "Use this profile" caption and the sidebar's "Off · launcher still works"; the turn-off alert and its Cancel; the delete alert's line naming the launcher.

### 9. Not testable on purpose
- "Game Mode Not Working" during play (no Game Mode while front and fullscreen) and its banner at quit: needs a launcher macOS doesn't honour. Checked with unit tests and screenshots only.
- "Steam didn't finish starting within 2 minutes": needs a Steam that never finishes. Unit-tested rule only.

### Scripted (Claude, 2026-12-15)
- [x] 132 unit tests pass (was 94): launcher bundle ID and names, Windows ↔ Mac paths, reading `argv` bytes, learning launch details (steam_appid.txt and appmanifest), Steam's ready rule, CrossOver's env output, shortcut matching for the icon, the launcher's Info.plist, which launchers are wanted, health (waiting / working / not checked / broken), every sentence, the fullscreen rule, matching a launcher-started game to its profile. Retired with the manual acceleration setting: 3 config tests.
- [x] The real maker made a test launcher in the scratchpad: signed ad hoc, no quarantine flag, game keys and details in Info.plist, CS2's icon and Steam's shortcut found by their plist keys; a second sync skipped it (1 ms). Opened with a missing game it stopped and left a `gameMissing` report; with a missing bottle, `bottleMissing` (no bottle was created). Then unregistered and removed.
- [x] Screenshots of the built views (editor steps in five states, the menu's three Game Mode lines, Settings, the turn-off alert), light and dark.

---

## Phase 3a — Spike: smoothed scrolls in real apps

`spikes/smooth-post` in wheel mode swallows the wheel's notches and replays them smoothed (3A-a: 120 px a notch; 3B-a: each glide finishes in about 200 ms). It doesn't decide the feel. It decides **which phase scheme the Smoother posts** and whether any app misbehaves. Each scheme is one run.

### Setup
- **Quit Sleight** (the spike handles the wheel itself, reverse included).
- Claude starts the spike for each scheme: `./smooth-post wheel --reverse --phases none|scroll|momentum`.
- Have ready: a long web page in Safari and in Chrome, a Finder window with many files (list view), an Xcode source file, a multi-page PDF in Preview, an Ableton set (Arrangement view and a long browser list).

### For each scheme × each app
1. **Single notches, slow:** each moves the same short distance and glides to a stop. No jump at the start, no creep at the end.
2. **Fast spin:** keeps up, no lag that builds up, no jumps.
3. **Reverse mid-glide:** stops and goes the other way at once; no tug of war.
4. **At the top or bottom edge:** rubber-band (if the app has one) springs back and doesn't stay stretched.
5. **After stopping:** nothing keeps moving on its own (no stuck momentum); the next trackpad scroll behaves normally.
6. **Double scrolling:** one notch never moves twice as far (the app isn't also seeing the original notch).
7. **Hover during a glide:** move the pointer to another window mid-glide (note what happens; expected: the rest goes to the new window).

### Results

| App | none | scroll | momentum |
|---|---|---|---|
| Safari | fine, no stretch at edges | fine (stretch: unsure) | fine, stretches and springs back |
| Chrome | fine, no stretch at edges | fine (stretch: unsure) | fine, stretches and springs back |
| Finder | fine, no stretch at edges | fine (stretch: unsure) | fine, stretches and springs back |
| Xcode | fine, no stretch at edges | fine (stretch: unsure) | fine, stretches and springs back |
| Preview | fine, no stretch at edges | fine (stretch: unsure) | fine, stretches and springs back |
| Ableton | fine, no stretch at edges | fine (stretch: unsure) | fine, stretches and springs back |

**scroll (Grimm, 2026-12-15):** fine in every check. Fast spins felt the same as slow ones. That's expected: the spike has no fast-spin boost yet (3C-b comes in 3b), so every notch is 120 px however fast it comes.

**none (Grimm, 2026-12-15):** felt the same as scroll phases, except that pages **don't stretch at all** at the top or bottom (a hard stop, like an unsmoothed wheel).

**momentum (Grimm, 2026-12-15):** stops cleanly, nothing keeps moving or drifts; pages stretch at the edges and spring back; feels clean. Grimm thinks pages didn't stretch in the scroll run, but isn't sure.

### Measured (Claude, 2026-12-15)
- The display link runs on a background thread's run loop (the tap's thread in Sleight): **60.0 Hz** on the built-in display (max 60 fps), paused when idle.
- 3 notches 120 ms apart posted exactly −360 px in 32–33 frames (~0.55 s): the sub-pixel carry adds up exactly.
- Posting straight to an app (`postToPid`, window fields set) didn't scroll a background Finder window, with or without phases: scrolls only land through the normal path, so the app checks need the real wheel and pointer.

---

## Phase 3b — The Smoother, in Sleight (no UI yet)

### Setup
- Sleight from the current build, with `"enabled" : true` under `global.scroll.smooth` in `~/Library/Application Support/Sleight/config.json`. Settings still shows the greyed placeholder; that's expected until 3c.
- Tuning goes through the same file: add `"step"` (pixels a notch, default 120) and `"durationMs"` (how long a glide takes, default 200) next to `"enabled"`. Saved edits apply at once, no restart.

### 1. The 3a checks again, now in Sleight
In Safari, Chrome, Finder, Xcode, Preview and Ableton: slow notches; fast spin; reverse mid-glide; past the top and bottom edge (stretches and springs back); nothing keeps moving after you stop; one notch never moves twice as far (double scroll); pointer onto another window mid-glide.

### 2. Fast spins (3C-b)
- [ ] A long, fast spin goes clearly further than the same number of slow notches.
- [ ] A slow notch right after it is back to one step.
- [ ] Turning back mid-spin goes the other way at once, without the boost carrying over.
- Feel: too much, too little, about right?

### 3. Reverse
- [ ] With `reverseWheel` on, the direction is the same as before smoothing.
- [ ] With it off (Settings), the glide goes the other way.

### 4. Modifier keys
- [ ] ⌘+scroll zooms where it did before (Preview, Ableton).
- [ ] Shift+scroll scrolls sideways where it did before (a wide page in Safari, Ableton's arrangement).
- Note any app where a modifier+scroll does something different from before.

### 5. Profiles
- [ ] A profile with `"whileFront": {"scroll": {"smooth": false}}`: in that app the wheel is notched again (unsmoothed, still reversed if on); back to smooth when another app is in front.
- [ ] A profile that leaves smoothing out follows the global setting.

### 6. Never the trackpad
- [ ] Trackpad scrolling and its momentum are exactly as before (hard rule 3).

### 7. Ending a glide early
- [ ] Spin, and quit Sleight from its menu mid-glide: scrolling stops at once, and the next trackpad scroll in that app behaves normally.
- [ ] Optional: spin and close the lid mid-glide; after wake, scrolling is normal.

### 8. Tuning
- [ ] Try `step` 60 and 200, `durationMs` 120 and 400: each applies on save, and feels as described (shorter/longer notch, snappier/floatier).
- Settle the defaults: what step and duration feel right?

### Run (Grimm, 2026-12-15)
- §1, §2, §3, §4 (⌘ zoom), §5, §6: fine.
- **§4 shift+scroll didn't go sideways.** Fixed (see docs/decisions.md); recheck below.
- §8 (tuning) and settling the defaults: moved to 3c, with the sliders (Grimm: easier with the controls in the app).

### Recheck after the shift fix
- [x] Shift+scroll goes sideways, smoothly, in the six apps where it went sideways before.
- [x] Sideways goes the same way it did without smoothing.
- Passed (Grimm, 2026-12-15). **Phase 3b checklist complete.**

### Scripted (Claude, 2026-12-15)
- **Shift fix:** a fake shift+notch now posts a sideways glide (horizontal 34, 24, 17 … px; vertical 0) with the same labels.
- 162 unit tests pass (29 new: the engine's distances, fast-spin boost, phase labels and stop; routing with smoothing; notch direction; config values and guard rails).
- **§2 fast spin (numbers):** 10 fake notches 17 ms apart posted exactly 2010 px (16.75 steps: ×1, ×1.15 … ×2.35), as one gesture (began, 13 changed, ended) then momentum (begin, 18 continue, end). 10 slow notches stay 10 steps (unit tests).
- **§8 tuning applies live:** `"step" : 60` saved in config.json → Sleight reloaded the file, and the next notch posted exactly 60 px. Removed again afterwards.
- **§7 quit mid-glide:** a notch, then `kill` (SIGTERM → normal quit) ~30 ms later: Sleight posted 58 px, then the closing "scroll ended" event, then quit; the watchdog ran as usual.
- One fake wheel notch (line units, untagged, posted at the HID level) with smoothing on: Sleight posted 17 events adding up to exactly 120 px, reversed, all continuous and tagged: scroll began, changed ×2, ended; momentum begin, continue ×11, end. Tap created with the existing permission (no re-grant needed after this rebuild).

---

## Phase 3c — The smooth-scrolling controls

### Setup
- Sleight from the current build. Open Settings from the menu.

### 1. The switch
- [ ] Smooth scrolling off: the group is only its switch, the window gets shorter, and the wheel is notched again everywhere.
- [ ] On again: the presets, sliders and preview come back with the same values as before.

### 2. Presets and sliders
- [ ] Picking Soft, Standard or Quick moves both sliders, and the next notch (anywhere) feels different.
- [ ] Dragging either slider selects Custom; the slider snaps to its marks.
- [ ] Picking a preset after that moves the sliders back.

### 3. The preview
- [ ] Scrolling over the numbered lines glides with the current settings; a slider change shows on the next notch.
- [ ] Close the window and open it again: the preview starts at Line 1; the values and the selected preset are as you left them.

### 4. Profiles
- [ ] The profile editor's Smooth scrolling pop-up (Same as Sleight / On / Off) is active and works: Off for an app makes its wheel notched while it's in front.

### 5. Tuning (open decisions)
- [ ] Settle the values: each slider's range and steps, the three presets, the defaults (Standard), and the fast-spin boost.
- [ ] Settle the names: the presets (Soft / Standard / Quick are placeholders) and the words (Feel, Step, Short/Long, Speed, Slow/Fast, the preview line).

### Run (Grimm, 2026-12-15)
- §1–4 fine. Restore Defaults removed (the Standard preset is the defaults); the rest of the 3c build accepted as it is, the placeholder values and names included.

### Scripted (Claude, 2026-12-15)
- After removing Restore Defaults: 173 tests pass; re-rendered light and dark, the group now ends with the preview's caption.
- 173 unit tests pass (8 new: 10 marks per slider in order, Standard = the defaults, each preset found from its values, other values are Custom, nearest mark for hand edits, every mark inside the guard rails).
- The real Settings view rendered with scratch config files, light and dark: Standard, Custom (220 px / 140 ms), smoothing off. Matches the agreed layout.

---

## Phase 3d — Full pass, daily use

PLAN's "done when": smooth scrolling feels at least as good as Mos/LinearMouse in daily use, with no stuck momentum or double scrolling. Use Sleight as your normal setup for a few days with smoothing on; tick what holds, note what doesn't (app, what you did, what happened).

### 1. The apps PLAN names (they handle scroll phases differently)
- [ ] Safari: long pages, a page with its own scrolling panels, edge stretch.
- [ ] A Chromium browser (Chrome, Brave, Edge or an Electron app such as VS Code / Discord).
- [ ] Finder: list and icon views, a long folder.
- [ ] Xcode: a long source file, the navigator.
- [ ] A PDF viewer (Preview): continuous scroll through a long PDF.
- [ ] Ableton: arrangement and browser. Note anything odd: Ableton may read wheel input its own way.

### 2. What must never happen
- [ ] **No stuck momentum:** a page never keeps drifting after the glide should have ended, including when you move the pointer to another window or app mid-glide.
- [ ] **No double scrolling:** one notch never moves twice as far as expected, or jumps then glides.
- [ ] The trackpad (if you use one) is untouched: its own scrolling and momentum feel as before.

### 3. Everyday situations
- [ ] Turning back mid-glide stops and reverses at once.
- [ ] Fast spins go far; slow notches stay predictable.
- [ ] Shift+wheel scrolls sideways; ⌘+wheel zooms where the app zooms.
- [ ] A second display (if any): glides are smooth on each screen, including after plugging or unplugging one.
- [ ] After sleep/wake, smoothing still works.
- [ ] A profile with Smooth scrolling Off: notched in that app, smooth again when you leave it.
- [ ] Games through Game Mode launchers: check whether you want smoothing in them; if not, a profile switches it off.

### 4. The comparison
- [ ] Next to Mos or LinearMouse (if you have one installed: quit Sleight first, never run both): Sleight feels at least as good. If not, which part: distance, speed, the tail, fast spins.

### Run (Grimm, 2026-12-16)
- **Everything holds up** (§1–4: the six apps, no stuck momentum or double scrolling, the trackpad untouched, the everyday cases, the comparison), on the retuned build (f458727): fast spins on macOS's curve at 75 %, soft start, Standard = 60 px / 90 ms, Soft and Far tried. Phase 3 closed.

### Scripted (Claude, 2026-12-15)
- CPU: Sleight at rest 0%; during a 60-notch spin (25 ms apart) about 1%, back to 0% after. 14 MB memory, no growth.
- Double scrolling: a listen-only tap at the end of the session chain (it sees only what gets past Sleight) counted 0 raw notches and 120 smooth events for a 60-notch spin: the notches are swallowed, only the glide goes through.
- Stuck momentum: the same spin ended with scroll ended, one momentum begin, 11 continue and one momentum end. Every glide closes.
- Note for the tuning: that 60-notch fast spin travelled 25,020 px (the fast-spin boost reached about ×3.5 over 7,200 px unboosted). Grimm said in 3b that fast spins felt like normal spins; this is the place to judge it.
- 2026-12-16 retune (decisions.md): fast spins now use macOS's acceleration at 75 % (fake notches carry no acceleration, so the fast-spin figure above no longer applies; covered by unit tests); soft start measured through the app, 3 notches → exactly 180 px, labels closed.

---

## Phase 4a — Settings and Profiles polish (decisions 4A-1 … 4A-7)

Rebuild and run Sleight from Xcode first. If the build's signature changed, macOS may ask for Accessibility again.

### Settings
- [x] The Step and Speed tracks start and end at the same place; the end words are the same light grey as before (4A-1).
- [x] Launch at login and the permission line sit in one group with no "Permissions" header (4A-3). Turning Launch at login on and off still works; with the permission off, "Not granted" and Open System Settings show in that group.

### Profiles
- [x] Open Profiles from the menu: no text field is focused, and typing a letter changes nothing (4A-4). Close it, reopen: still nothing focused. Click into Name, rename, press Return: still saves.
- [x] First open is about 820 pt tall where the screen has room (4A-6). Your Mac already has a saved size, so to see it: quit Sleight, run `defaults delete com.eyeofgrimm.sleight "NSWindow Frame Profiles"`, start Sleight. After you resize it, it reopens at your size.
- [x] CS2 (launcher working, notifications allowed): one line, "Launcher ready: … (Game Mode)", green "Working. Checked …", Show in Finder (opens Finder on the launcher) (4A-5).
- [x] Turn notifications off for Sleight in System Settings, come back to Sleight: the four steps show, step 1 grey. Turn them back on: one line again.
- [x] A launcher that isn't working (e.g. after a CrossOver update, "Not checked"): the four steps show, step 4 grey.

### Menu
- [x] Start CS2 from its launcher: the menu shows "Game Mode On: ‹profile›" and no "Profile: ‹profile›" line under it (4A-7).
- [x] Alt-tab to an app with a different profile while CS2 runs: "Profile: ‹that app›" shows under the Game Mode line.
- [x] No game running, an app with a profile in front: "Profile: ‹name›" shows as before.

### Run (Grimm, 2026-12-16)
- Marked passed by Grimm ("we already tested all this"). Rebuilt and restarted afterwards (Claude): scroll tap enabled, Accessibility kept (Sleight Dev signature), the CS2 launcher remade by Sleight at start.

### Rendered (Claude, 2026-12-16)
- All seven checked in the scratch harness, light and dark: tracks aligned, words' colour unchanged, one group, no focus on open, 820 pt first open, one line when finished, four steps with notifications declined, no repeated name in the menu. 179 unit tests pass (2 new: finished setup, menu line).

---

## Phase 4b — About window, app icon, menu bar icon (decisions 4B-1 … 4B-3)

Rebuild and run Sleight from Xcode first.

### Menu bar icon
- [x] The menu bar shows the new mouse with its line through it, crisp, in a light and a dark menu bar (and over a coloured wallpaper with a translucent menu bar).
- [x] Start CS2 from its launcher: the icon turns filled (seam and wheel cut out). Quit the game: back to the outline.
- [x] Click it: the menu opens as before, the icon highlights like any other.

### About window
- [x] The menu has "About Sleight" just above "Quit Sleight". Choosing it opens the window in front.
- [x] Choosing it again while it's open (even behind another app) brings the same window forward; there's never a second one.
- [x] It can be dragged by its background, can't be resized, and ⌘W closes it.
- [x] Light mode: white, black name. Switch macOS to dark while it's open: it turns black at once, the stamp a lighter red. The eye and the line stay red in both.
- [x] The stamp says TOOL 01 and the version (V0.1.0).
- [x] "Source code" opens github.com/eyeofgrimm/sleight in your browser.
- [x] "Licence" opens the GPL-3.0 text in your text app.
- [x] No hover effects on anything.

### App icon
- [x] Finder (the app in DerivedData or wherever you keep it), Get Info, the Login Items list in System Settings, and a launcher notification all show the new icon, not the generic one. (Finder may cache the old one: if so, `killall Finder` or wait.)

### Run (Grimm, 2026-12-16)
- Marked passed by Grimm, on the rebuilt app (8496f0f). Claude checked after the rebuild: scroll tap enabled, the new glyph in the real menu bar, the CS2 launcher untouched.

### Rendered (Claude, 2026-12-16)
- About window rendered from the real view, light and dark: rule edge to edge, tokens for black floors in dark (ink-muted #a8a59d, red-light stamp). Menu bar glyph rendered as a template on light and dark bars, normal and filled. The built app's icon as macOS draws it at 128/64/32/16: macOS adds its own edge lighting, no grey frame. 180 unit tests pass (1 new: the bundled licence matches LICENSE).

---

## Phase 4c — Release build, dmg, README (decisions 4C-1 … 4C-8)

What only the Release build can show: the dmg, Gatekeeper's first launch, the permission carrying over to a differently built copy, and the Release helpers (watchdog, launcher).

### Build
- [x] Quit your running Sleight from its menu.
- [x] `bash tools/release.sh` ends with every line ✓, then the dmg's path and SHA-256. (It warns about uncommitted changes until 4c is committed; that's fine.)
- [x] To test Gatekeeper as a downloader would see it, mark the dmg as downloaded: `xattr -w com.apple.quarantine "0081;$(printf %x $(date +%s));Safari;" build/release/Sleight-0.1.0.dmg`

### The dmg
- [x] Opening it shows Sleight on the left and Applications on the right, large icons, on your main display.
- [x] Drag Sleight to Applications.

### First launch
- [x] Open Sleight from Applications: macOS refuses it ("can't check it for malicious software"). Click Done.
- [x] System Settings > Privacy & Security, Open Anyway next to Sleight, enter your password: it opens.
- [x] No permission window: Device Control and Data Access carries over from your own builds (same certificate). The README promises this for updates.

### Works as before
- [x] Wheel reversed, trackpad natural; smooth scrolling as you left it.
- [x] About window: V0.1.0.
- [x] CS2: Sleight rewrites the launcher once (its built-in launcher program changed). Start CS2 from it: Game Mode turns on, the menu bar icon fills, step 4 says Working.
- [x] With CS2 (or any app whose profile changes acceleration) in front, Force Quit Sleight in Activity Monitor: acceleration goes back to your setting within a second (the Release watchdog).
- [x] Quit Sleight normally: acceleration is your own setting.

### README
- [x] Read it on GitHub after it's pushed, in light and dark (GitHub's theme setting): the screenshots follow the theme, and the links (Releases, LICENSE, THIRD_PARTY_NOTICES, Wine bug) work.

### After the test
- Two copies of Sleight now exist (Applications and your Xcode build). Keep one running; Launch at login opens whichever copy turned it on last.

- Marked complete by Grimm on 2026-12-21, without a separate note per item. The dmg was rebuilt afterwards for v0.1.0, with the two launcher fixes below in it.

## Game Mode in Path of Exile 2 (2026-12-21, performance)

Grimm played the same area twice (Cemetery of the Eternals, same map seed), VSync and the frame limit off, on the built-in screen (1470 × 956), macOS 27.3, CrossOver 26.3 (D3DMetal): first from Steam, then from Sleight's launcher. Frame data: `metalperftrace collect` (macOS records it for every Metal app; no admin rights, nothing added to the game).

- **The launcher works for a second game.** Learned from the Steam start, Steam app 2694490, no relaunch through Steam. `gamepolicyd`: "Game mode enabled", "Enabled DPS for SleightLauncher"; `console_mode_changed` = 1 without a break from 20:31:31 to the quit at 20:36:27. No Game Mode in the Steam session. Grimm saw macOS's Game Mode notification.
- **No measurable gain in fps.** In the level, loading and the settings menu left out:

  | | Steam (273 s) | Launcher, Game Mode (242 s) |
  |---|---|---|
  | Average fps | 95.1 | 92.7 |
  | Lowest 5% of seconds, fps | 76.3 | 80.0 |
  | Frame time spread | 1.49 ms | 2.07 ms |
  | Seconds with a frame over 33 ms | 0 | 3 |
  | GPU time per frame | 10.45 ms | 10.72 ms |

  The difference (−2.4 fps, 95% range −6.1 to +2.3) is within normal variation. The GPU was busy for practically the whole frame in both, and Game Mode can't make it faster.
- Limits: one short run each, moving freely, nothing heavy in the background. It doesn't show what Game Mode does when other apps compete for the CPU or GPU.
- Found and fixed (docs/decisions.md, 2026-12-21):
  - The learned arguments ended with an empty one (`["--nopatch", ""]`), passed on to the game. No visible effect.
  - At 20:31:09 the Game Mode signal went on for 0.1 s, before the game was fullscreen, and Sleight recorded "working" from that.
- 185 unit tests pass (5 new: the empty argument, and judging a session).

Not checked in the game itself: skipped by Grimm ("the fixes are fine, no need for testing now"). Unit tests cover both. If a launcher's state ever looks wrong, start here:
- [ ] Start Path of Exile 2 from Steam once: `config.json`'s launcher block reads `"arguments": ["--nopatch"]`.
- [ ] Start it from the launcher: the menu says "Game Mode On" as before, and `launchers.json` gets a new "working" date about 5–10 s after the game is fullscreen, not before.

## Phase 4e — Automatic updates (decisions U1 … U5)

### Scripted (Claude, 2026-12-21)
Copies of the app with their own bundle ID, config and a test key, updating from a local server. Scripts: `spikes/sparkle-update/e2e/` (local only).
- [x] First launch: no question. Second launch: the question. After Don't Check: no question again, no daily check.
- [x] Check Daily: the next check finds 0.2.0 and opens nothing. The menu line and the red dot appear, and are still there after a restart.
- [x] The menu line opens Sparkle's window. Remind Me Later keeps the line and dot. Skip This Version removes them, and the next daily check stays quiet.
- [x] Check Now in Settings: "Up to date", "Couldn't check" (list missing, or signed for another app), "Couldn't connect" (offline), and it opens the window for a new version, also a skipped one, with daily checks on or off.
- [x] Install and Relaunch: 0.1.0 becomes 0.2.0, the signature is valid, the line and dot are gone.
- [x] 0.2.0 skipped, then installed by hand: Settings no longer says it was skipped.
- [x] A check sends the version number and "en", nothing else about the user.
- [x] `tools/release.sh`, in a scratch copy with the test key: refuses a released version, a build number that didn't go up, a missing CHANGELOG section and an empty key. The full run makes the dmg and `appcast.xml`, and the test app accepts that list and shows its notes (its Sleight name swapped for the test app's, signed again).
- [x] 0.1.0 and a 0.2.0 build have the same designated requirement (bundle ID and certificate), which is what macOS ties the Accessibility permission to.

### To do with real releases (Grimm)
0.1.0 has no updater, so the first real update is the one after 0.2.0.
- [x] 0.2.0 installed from its dmg: Check Now works against the public repo (Grimm, 2026-12-21).
- [x] 0.2.1 found and installed by an installed 0.2.0, whose feed address is the previous one (GitHub redirects it) (Grimm, 2026-12-21).
- [ ] The first update after 0.2.0, through Sleight: no first-launch warning from macOS, and the Accessibility permission carries over.
- [ ] With a profile holding acceleration off, click Install and Relaunch: your own setting is back, then the profile applies again.
- [ ] Settings with smooth scrolling on is 703 points tall now (it was 604). On a small or enlarged screen, everything can still be reached.
