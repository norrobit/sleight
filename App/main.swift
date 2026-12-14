import AppKit

// Sleight has no storyboard and no Dock icon (LSUIElement = YES in the generated Info.plist),
// so the app is started by hand: create the delegate, hand it to NSApplication, run.
// `delegate` is a top-level constant, so it lives as long as the app (NSApplication only
// keeps a weak reference to its delegate).
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
