# 2e spike session with CS2 (about 20 minutes)

One sitting answers spikes 1, 2, 3, 4 and 6. The probe and the Phase 0 launcher write everything to logs; you only start and quit things, and note three things you see.

Sleight can keep running: it no longer forces Game Mode, so it doesn't get in the way.

## Last runs (after the second try, 2026-12-15)

The probe is already running (restarted with a fix) and Steam is already up. Don't clear the logs.

1. **Run A again, Steam already running:** open `CS2 Launcher B.app`. In CS2's main menu, fullscreen, wait about 30 seconds and watch for the **Sleight Probe** banner. Then, if you can, switch CS2 to windowed for 15 seconds and back (Settings → Video → Display Mode), and ⌘⇥ to Finder for 5 seconds and back. Quit CS2.
2. **Run B:** in Steam, press **Play** on CS2. Wait about 20 seconds in the main menu. Quit CS2.
3. Quit the probe (menu bar "Probe" → Quit Probe) and tell Claude whether you saw the banner.

The sections below are the full first-time instructions.

## Before you start

1. Clear the two logs, so this session's lines stand alone:

   ```bash
   : > ~/Library/Logs/sleight-spike-probe.log; : > ~/Library/Logs/sleight-spike-launcher.log
   ```

2. Open the probe:

   ```bash
   open "/Users/grimm/Eye Of Grimm/WORKSHOP/sleight/spikes/launcher-probe/build/Sleight Probe.app"
   ```

   "Probe" appears in the menu bar. **Allow** its notifications when macOS asks (spike 6 needs them).

## Run A: the launcher, with Steam not running (spikes 1, 3, 4, 6)

1. Quit CrossOver's Steam completely (Steam menu → Exit). Wait until it's gone. (If "CS2 Launcher B" still shows as running from the first try, this clears it.)
2. Open `spikes/gamemode-launcher/build/CS2 Launcher B.app` from Finder.
   The launcher opens CrossOver's "Steam (Steam CS)" shortcut, so **Steam's window appears** (and CrossOver may open, as with its own shortcuts). Log in if Steam asks. CS2 opens only once Steam has finished starting, usually 30–60 seconds.
3. In CS2's main menu, in your usual fullscreen mode, wait about **30 seconds**. Watch for:
   - the Games (rocket) icon in the menu bar;
   - a banner from **Sleight Probe**, about 10 seconds after Game Mode comes on.
4. Optional, but useful for spike 3: switch CS2 to **windowed** (Settings → Video → Display Mode), wait 15 seconds, then switch back to fullscreen.
5. ⌘⇥ to Finder for 5 seconds, then back to CS2.
6. Quit CS2 from its menu. **Leave Steam running.**

## Run B: Steam's Play button (spike 2)

1. In Steam, press **Play** on CS2.
2. Wait in the main menu for about 20 seconds.
3. Quit CS2.

## When done

1. Quit the probe: menu bar "Probe" → Quit Probe.
2. Tell Claude:
   - Run A: did Steam start by itself, did CrossOver open too, and did CS2 open without an error?
   - Run A: after quitting CS2, does "CS2 Launcher B" still look like it's running (Dock, ⌘⇥)?
   - Run A: did you see the rocket icon? Did you see the probe's banner over the game?
   - Anything odd.

Claude reads both logs from there.
