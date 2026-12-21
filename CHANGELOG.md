# Changelog

All notable changes to Sleight are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.2.1] - 2026-12-21

### Changed

- Sleight's GitHub page has a new address, github.com/eyeofgrimm/sleight. Checking for updates and the Source code link in About now use it.

## [0.2.0] - 2026-12-21

### Added

- Sleight can update itself. It asks once whether it may check for new versions, once a day. When there's one, the menu bar icon gets a red dot and the menu a line. Nothing is installed until you click.
- Settings has a switch for the daily check, and Check Now.

## [0.1.0] - 2026-12-21

The first release.

### Added

- Reverses the mouse wheel and leaves the trackpad and Magic Mouse alone.
- Smooth scrolling for wheel mice, with three presets (Soft, Standard, Far) or your own step and speed, and a preview to try them in.
- Profiles for apps and games. While one is in front, a profile can turn pointer acceleration off and keep it off, and set reversing and smoothing for that app.
- Game Mode for Windows games in CrossOver, through a small launcher app Sleight makes for each game. Sleight checks that Game Mode came on and tells you when a launcher stops working.
- Puts pointer acceleration back when you leave the app, when you quit, and after a crash or force quit.

### Known limits

- Tested on macOS 27 only. It's built to run on macOS 14 and later, but older versions haven't been tried.
- Apple silicon only.
- Not notarized, so macOS asks you to confirm the first launch. The [README](README.md#install) has the steps.
- Game Mode has only been properly tested in one game, Path of Exile 2, where the fps stayed the same. Perhaps in other games the difference will be visible.

[0.2.1]: https://github.com/eyeofgrimm/sleight/releases/tag/v0.2.1
[0.2.0]: https://github.com/eyeofgrimm/sleight/releases/tag/v0.2.0
[0.1.0]: https://github.com/eyeofgrimm/sleight/releases/tag/v0.1.0
