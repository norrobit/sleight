# Sleight

Profile-based Game Mode and mouse smoothing. Pretty nifty combination if you ask me.

Sleight is a small menu bar app for a Mac with a wheel mouse beside a trackpad. It reverses the mouse wheel and leaves the trackpad alone, makes the wheel scroll smoothly, and changes settings per app while that app is in front. For Windows games in CrossOver, it can also give a game real macOS Game Mode, which CrossOver games never get on their own.

By Grimm.

## What it does

- **Reverses the mouse wheel only.** The trackpad and Magic Mouse keep natural scrolling. macOS's own scroll direction setting is never touched.
- **Smooth scrolling for wheel mice.** Each notch glides instead of jumping. Pick a feel (Soft, Standard, Far) or set the step and speed yourself, and try it in the window before you close it.
- **Per-app profiles.** While an app or game is in front, a profile can turn pointer acceleration off and keep it off, and switch reversing and smoothing off so a game's wheel binds still work. Leave the app and everything goes back.
- **Game Mode for CrossOver games.** Sleight makes a small launcher app for the game. Start the game from it and macOS treats it as a game: Game Mode turns on, with less going on in the background. Sleight checks that it worked and tells you if a launcher stops working.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-dark.png">
  <img alt="Sleight's Settings window: reverse mouse wheel, smooth scrolling with presets, step and speed sliders, and a preview to scroll in." src="docs/images/settings-light.png" width="440">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/profiles-dark.png">
  <img alt="Sleight's Profiles window with a Counter-Strike 2 profile: acceleration off and enforced, reversing and smoothing off, Game Mode on, its launcher ready and working." src="docs/images/profiles-light.png" width="760">
</picture>

## Tell me how it runs

I've only properly tested Game Mode in one game, Path of Exile 2, on one Mac. The fps stayed the same. Perhaps in other games the difference will be visible, but I don't have the time to test many. If you try one, [tell me](../../issues) the game, your Mac and what changed, even if nothing did.

## Requirements

- A Mac with Apple silicon.
- macOS 26 or later is tested. It's built to run on macOS 14 and 15 too, but that hasn't been tried, so some features (pointer acceleration especially) may not work there.
- For Game Mode: CrossOver, and a game that runs in it. Nothing else to install.

## Install

Download the dmg from [Releases](../../releases), open it and drag Sleight to Applications. Then open Sleight from Applications, not from the dmg: macOS ties its permission to the copy you run.

Sleight isn't notarized by Apple. It was made for personal use first, and may be notarized later if there's a need for it. Until then, macOS won't open it the first time:

1. Open Sleight. macOS says it can't check it for malicious software. Click Done.
2. Open System Settings > Privacy & Security, scroll down and click Open Anyway next to Sleight.
3. Enter your password. From then on it opens like any other app.

Or build it yourself (see below).

## Permissions

- **Accessibility** (called Device Control and Data Access from macOS 27). Sleight changes scroll events as they happen, and macOS only lets apps do that with this permission. Whenever it's missing, Sleight opens a window that takes you to the switch.
- **Notifications**, only if you set up Game Mode for a game. Sleight uses them to tell you when a launcher has a problem. Say no and the same news shows in Sleight's menu instead.

**Anything Sleight changes, it puts back.** Pointer acceleration is the only system setting it changes, and only while a profile asks for it. It writes the original value down before changing it and restores it when the app leaves the front or when you quit. If Sleight crashes or is force-quit, a small helper inside it restores the value straight away. If that's gone too, Sleight does it the next time it opens.

## FAQ

**My aim feels choppy in a CrossOver game. Will Sleight fix it?**
It depends which kind of choppy. Turn on a frametime graph in the game and move the mouse.
- If the graph spikes only while the mouse moves, it's the mouse's polling rate: a known Wine problem with 1000 Hz mice ([Wine bug 46976](https://bugs.winehq.org/show_bug.cgi?id=46976)). Set the mouse to 500 Hz or lower in its own software. Sleight can't change that.
- If frametimes stay flat but aim still feels inconsistent, it's pointer acceleration leaking into the game. Make a profile for the game with acceleration off. Sleight holds it off while the game is in front, even if something turns it back on.

**Why does Game Mode need a launcher?**
macOS turns Game Mode on for apps that say they're games. A CrossOver game is a Windows program running inside CrossOver, so there's nothing for macOS to read. Apple offers no way to turn Game Mode on from the outside. The launcher Sleight makes is a real Mac app that says it's a game, and it starts your game, so macOS gives that game Game Mode. Start the game any other way and it still gets the profile's mouse settings, just not Game Mode.

**How do I set up Game Mode for a game?**
In Profiles, add a profile for the game and switch Game Mode on. Then follow the steps under it: allow notifications, start the game once the usual way (from Steam or CrossOver) so Sleight can learn how it starts, and use the launcher it makes in `~/Applications/Sleight/`. You can drag the launcher to the Dock.

**Does it touch my trackpad?**
No. Sleight only changes scrolling from a mouse wheel. Trackpad and Magic Mouse scrolling pass through untouched.

**Do I need to allow it again after an update?**
No. Every release is signed with the same certificate, so the permission carries over to the new version.

**How do I uninstall it?**
If Launch at login is on, switch it off in Sleight's Settings. Quit Sleight from its menu, then delete:
- Sleight from Applications
- the launchers in `~/Applications/Sleight/`
- its settings in `~/Library/Application Support/Sleight/`

Optionally, remove Sleight from the Accessibility list in System Settings > Privacy & Security.

## Build from source

You need Xcode.

```bash
git clone https://github.com/eyeofgrimm/sleight.git
cd sleight
xcodebuild -scheme Sleight -configuration Release -derivedDataPath build build
open build/Build/Products/Release
```

A copy you build is signed ad hoc, so it opens without the Gatekeeper steps above. macOS ties the Accessibility permission to the app's signature, though, so after each rebuild remove Sleight from the list in System Settings > Privacy & Security and allow it again.

## License

GPL-3.0. See [LICENSE](LICENSE). Grimm's eye mark and Sleight's icons aren't covered: they're reserved, so a modified version needs its own. Details and credits: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
