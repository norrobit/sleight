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
