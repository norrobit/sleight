# Sleight

Sleight is a small app that sits in your Mac's menu bar. It turns on macOS Game Mode for Windows games you play through CrossOver, and it changes how a mouse with a wheel behaves on a Mac.

It's free and open source.

**Before you download it:** it has only been tested on one Mac, and there are things it can't do. The full list is under [Limits](#limits).

## What it does

You can use any of these four things without the others.

### Flips the mouse wheel, but not the trackpad

macOS has one scroll direction for both the trackpad and the mouse wheel. If it feels right on one, it often feels backwards on the other. Sleight flips the wheel and leaves the trackpad alone.

This is on when you first open Sleight.

### Makes the wheel scroll smoothly

A mouse wheel turns in little clicks, and the page jumps a bit with each one. Sleight turns each jump into a short glide. There are three ready-made feels (Soft, Standard and Far), or you can set the distance and speed yourself.

This is off until you switch it on in Settings.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-dark.png">
  <img alt="Sleight's Settings window. Reverse mouse wheel and Smooth scrolling are on. Below them are the Soft, Standard and Far choices, sliders for step and speed, and a list to try the scrolling in. At the bottom are launch at login, the permission and updates." src="docs/images/settings-light.png" width="440">
</picture>

### Uses different mouse settings in different apps

You can make a profile for an app or a game. While that app is in front, its profile applies. When you switch to something else, your normal settings come back.

A profile can change three things:

- **Pointer acceleration.** Normally, macOS moves the pointer further when you move the mouse faster. Some people turn this off for games, so the same hand movement always covers the same distance.
- **Wheel direction.** Flipped or not.
- **Smooth scrolling.** On or off. In a game where the wheel switches weapons, for example, you may want it off.

### Turns on Game Mode for CrossOver games

Game Mode is part of macOS. While a game is full screen, macOS lets it use the processor and graphics chip first, and holds background work back.

macOS only does this for apps it recognises as games. A Windows game running in CrossOver isn't recognised, so it doesn't get Game Mode.

Sleight gets around this by making a small launcher app for your game:

1. The launcher is a real Mac app with a label that says "this is a game". When you open it, macOS reads the label and treats the running launcher as a game.
2. The launcher gets everything ready: it finds the game in CrossOver and opens Steam if the game needs it.
3. Then it turns into the game. It doesn't open the game as a second program next to itself, because macOS would see that as something new, without the label. Instead, the game takes the launcher's place inside the same running program.

macOS is still looking at the program it recognised in step 1, but now that program is your game. When the game goes full screen, Game Mode comes on for it. Sleight doesn't change the game's files or CrossOver.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/profiles-dark.png">
  <img alt="Sleight's Profiles window with a profile for Path of Exile 2. Pointer acceleration, the reversed wheel and smooth scrolling are off. Game Mode is on, and its launcher is ready and working." src="docs/images/profiles-light.png" width="760">
</picture>

## Limits

**Game Mode**

- **It might make a game run better, or it might not.** That depends on the game, your Mac and what else is running. I've only measured one game, Path of Exile 2 on an M5 MacBook Air, with little else open, and saw no clear difference there. Yours may be different.
- **You have to start the game from its launcher.** If you press Play in Steam, the game still gets its profile's mouse settings, but not Game Mode.
- **Only Steam games have been tried.** Games from other stores, games that open through their own launcher and games with strict anti-cheat may not work.
- **The game has to be installed on its CrossOver bottle's C: drive.** Sleight can't set up a game on another drive.
- **An update can break it.** The launcher relies on how CrossOver, Steam and macOS work today, and some of that isn't documented. Sleight checks when you play from the launcher and tells you if it sees that Game Mode didn't come on, but fixing it may take a new version of Sleight.

**Mouse**

- **All wheel mice share the same settings.** You can't set up two mice differently. The glide's distance and speed are also the same in every app.
- **Some mice may not be affected.** Sleight ignores anything that scrolls the way a trackpad does. That should include the Magic Mouse, but I don't have one to test.
- **Don't run it next to another app that flips or smooths scrolling.** Two apps flipping the wheel cancel each other out.
- **It doesn't change buttons, DPI or polling rate.**

**Everything else**

- **It has had very little testing:** one person, one Mac, one mouse, macOS 27. It's built to run on macOS 14 and later, but older versions haven't been tried and some things may not work there.
- **Apple hasn't checked it.** macOS will warn you the first time you open it. See [Install](#install).
- **It's only in English.**

If you try it, [tell me how it went](../../issues): which game or mouse, which Mac, and what changed. "Nothing changed" is useful too.

## What you need

- A Mac with Apple silicon (M1 or newer).
- macOS 14 or later. Only macOS 27 has been tested.
- A mouse with a wheel, for the scrolling features.
- [CrossOver](https://www.codeweavers.com/crossover), only for Game Mode. It's a separate, paid app. I tested with version 26.3.

## Install

1. Download the dmg from [Releases](../../releases) and open it.
2. Drag Sleight to Applications.
3. Open Sleight from Applications, not from the dmg.

macOS will refuse to open it the first time. Apple checks apps for known malware if the developer pays for a yearly membership and sends them in. I haven't done that: I built Sleight mainly for myself, so I didn't see a benefit in paying the fee. I might at some point, if people want it.

If you'd rather not trust an unchecked app, that's reasonable: the code is all here, and you can [build it yourself](#build-it-yourself).

To open it anyway:

1. In the warning, click Done.
2. Open System Settings > Privacy & Security and scroll down to Security.
3. Click Open Anyway next to Sleight, then enter your password. The button goes away about an hour after you tried to open the app. If it's gone, open Sleight again.

You do this once for each version you download yourself. Updates that Sleight installs don't need it. Sleight then asks for a permission, explained [below](#permissions-and-changes).

Sleight has no Dock icon and no main window. Look for the mouse in the menu bar.

## Set up Game Mode for a game

1. Start the game the way you normally do.
2. Click the mouse in the menu bar, choose Profiles… and click **+**. Pick the game from the list and add it. It may be listed by its file name, such as `PathOfExileSteam.exe`.
3. Switch on Game Mode in the profile. Sleight reads how the game was started and makes the launcher.
4. If you want to be told when something goes wrong, click Allow Notifications.
5. Quit the game. Click Show in Finder in the profile to find the launcher, and start the game from there. You can drag the launcher to the Dock.

The launcher opens Steam first if the game needs it. While Game Mode is on, the mouse in the menu bar is filled in.

## Permissions and changes

**Permissions it asks for**

- **Accessibility**, which macOS 27 calls Device Control and Data Access. macOS requires it for any app that changes scrolling. It's a broad permission that would let an app do much more, but scrolling is the only input Sleight listens to or changes.
- **Notifications**, only if you allow them while setting up Game Mode. They tell you when a launcher didn't work. Without them, you can still see it in Sleight's menu or in the game's profile.

**What it changes on your Mac**

- **Pointer acceleration** is the only system setting a profile changes, and only while that profile's app is in front. Sleight writes down your setting first and puts it back when you leave the app or quit Sleight. If Sleight crashes, a small helper puts it back. If the helper is gone too, Sleight does it the next time it opens.
- **Launchers** go in the `Applications/Sleight` folder inside your home folder. If you switch Game Mode off for a game or delete its profile, its launcher goes to the Trash.

**Privacy**

Sleight doesn't collect anything. Your settings stay in a file on your Mac.

It connects to the internet for one thing: updates. The second time you open it, it asks whether it may check for them. If you say yes, it asks GitHub once a day if there's a new version. If you say no, it only checks when you click Check Now in Settings. A check sends Sleight's version number, and GitHub sees your IP address, as any website does.

## Questions

**My aim feels off in a CrossOver game. Will this fix it?**

Maybe. If pointer acceleration is the cause, a profile with acceleration set to Off should help, and it's quick to try. I haven't measured how much of the Mac's acceleration reaches games through CrossOver, so I can't promise it.

If the picture itself stutters, Sleight can't fix that. One known cause was a [bug in Wine](https://bugs.winehq.org/show_bug.cgi?id=46976), the software CrossOver is built on, with mice that report their position 1000 times a second. It's marked as fixed in Wine 11, which CrossOver 26.3 uses. On an older CrossOver, try a lower polling rate in your mouse's own software.

**Why does Game Mode need a launcher? Can't Sleight just switch it on?**

Apple doesn't give apps a way to do that. A developer tool in Xcode can force Game Mode on, but it does it for the whole Mac, and the game itself still isn't treated as a game. With the launcher it is.

**How do I update it?**

When there's a new version, the mouse in the menu bar gets a red dot, and the menu gets a line that opens the update. You see what changed, then choose to install it, skip it or be reminded later. Nothing is installed until you click.

If you didn't let Sleight check, click Check Now in Settings, or look at the [Releases](../../releases) page.

**Will I have to give permission again after an update?**

You shouldn't have to. macOS ties the permission to the app's signature, and releases are signed with the same certificate.

**How do I remove it?**

1. If Launch at login is on, switch it off in Sleight's Settings.
2. Quit Sleight from its menu.
3. Delete Sleight from Applications.
4. In Finder, choose Go > Go to Folder… and delete what's at each of these, if it's there:
   - `~/Applications/Sleight` (the launchers)
   - `~/Library/Application Support/Sleight` (your settings)
   - `~/Library/Preferences/com.eyeofgrimm.sleight.plist` (window positions and other small things macOS remembers)
   - `~/Library/Caches/com.eyeofgrimm.sleight` and `~/Library/HTTPStorages/com.eyeofgrimm.sleight` (left by checking for updates)
5. In System Settings > Privacy & Security, remove Sleight from the Accessibility list (Device Control and Data Access on macOS 27).

## Build it yourself

You need Xcode. The first build downloads [Sparkle](https://sparkle-project.org), which Sleight uses for updates.

```bash
git clone https://github.com/eyeofgrimm/sleight.git
cd sleight
xcodebuild -scheme Sleight -configuration Release -derivedDataPath build build
open build/Build/Products/Release
```

The last line opens the folder with Sleight in it. Drag it to Applications.

macOS doesn't show the first-time warning for an app you built yourself. But each time you rebuild it, you have to remove Sleight from the Accessibility list and allow it again.

If you change the code, also empty `SLEIGHT_UPDATE_KEY` in `xcconfig/Base.xcconfig`. Otherwise your copy will offer to replace itself with my next release.

How it works and why it's built this way is written down in [PLAN.md](PLAN.md) and [docs/decisions.md](docs/decisions.md).

## License

Copyright © 2026 Grimm.

The code is [GPL-3.0](LICENSE). The eye mark and Sleight's icons are not: if you share a modified version, replace them with your own. Details and credits are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
