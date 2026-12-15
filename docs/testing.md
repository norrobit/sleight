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
