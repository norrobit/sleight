# Third-party notices

Sleight is GPL-3.0 (see [LICENSE](LICENSE)). It contains no third-party code, libraries or fonts. This file credits the work it learned from, and will hold the licence notice of any code adapted later.

## Studied, not copied

- **[LinearMouse](https://github.com/linearmouse/linearmouse)** (MIT), by its contributors. Read for how it sets pointer acceleration through IOKit's HID system, and for its smoothed scrolling (`SmoothedScrollingEngine.swift`, `SmoothedScrollingTransformer.swift`). Sleight's smoothing works differently: each notch moves a fixed step, and trackpads are never touched. No LinearMouse code is in Sleight.
- **[Mos](https://github.com/Caldis/Mos)** (CC BY-NC 4.0). Read for ideas only, and used as the benchmark for how smooth scrolling should feel. Its licence isn't compatible with GPL-3.0, so none of its code was copied or ported.

## Research

- **[Wine bug 46976](https://bugs.winehq.org/show_bug.cgi?id=46976)**: high-polling-rate mice cause frametime spikes in games under Wine. Behind the README's polling-rate advice.
- **SteelSeries ExactMouse Tool**: the idea of holding pointer acceleration off and putting it back if something changes it (a profile's Enforce switch).

## Grimm's marks

Sleight's code is GPL-3.0. Grimm's marks are not: they're reserved, all rights kept, under section 7(e) of the GPL-3.0, which lets a licence decline to grant rights to trademarks.

- **The eye mark**, Grimm's sigil, in the About window (`App/GrimmEye.pdf`).
- **Sleight's app icon** (`App/Assets.xcassets/AppIcon.appiconset`) and **its menu bar icon**, the same mouse with the red axis. Both are drawn by code (`tools/make_icon.swift`, `App/MenuBarIcon.swift`). The code is GPL-3.0 like the rest; the designs it draws are reserved.

If you distribute a modified version of Sleight, replace these with your own. No fonts are bundled: Sleight uses the system's.
