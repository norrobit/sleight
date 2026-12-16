import AppKit
import CoreGraphics
import QuartzCore

/// Where the scroll router hands a wheel notch when smoothing is on. A protocol so the router
/// can be unit-tested with a stand-in.
protocol NotchSink: AnyObject {
    /// Takes the notch(es) in `event`. Returns false if it can't smooth right now (then the
    /// event goes on unsmoothed). Called on the tap thread, from the tap callback.
    func take(_ event: CGEvent, reverse: Bool, settings: SmoothSettings) -> Bool
}

/// Plays the Smoother's glides: ticks with the display and posts the scroll events.
///
/// Lives on the tap's thread (decision 3F architecture, spike 3a). The tap callback and the
/// display link both run there, one after the other, so the engine needs no lock. And a stall on
/// the main thread (SwiftUI, a slow menu) can't make a glide hitch.
///
/// The one exception: display links are made on the main thread (they come from `NSScreen`,
/// which is AppKit) and handed over with `CFRunLoopPerformBlock`, which runs the hand-over
/// block on the tap thread.
final class SmoothAnimator: NSObject, NotchSink, @unchecked Sendable {
    // @unchecked Sendable: everything below is touched only on the tap thread, except
    // `runLoop` (set once in init) and what `screensChanged()` builds before handing it over.

    private let runLoop: CFRunLoop
    private var engine = Smoother()
    /// One display link per screen, all paused but the one playing a glide.
    private var links: [CGDirectDisplayID: CADisplayLink] = [:]
    private var playing: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    /// Modifier keys of the last real notch, copied onto every posted event, so ⌘/⌥+scroll
    /// (zoom) and shift+scroll keep meaning what they mean in each app.
    private var flags: CGEventFlags = []

    /// Call on the tap thread; `runLoop` is that thread's.
    init(runLoop: CFRunLoop) {
        self.runLoop = runLoop
    }

    // MARK: - Tap thread, from the tap callback (hard rule 5: no allocation, no I/O)

    func take(_ event: CGEvent, reverse: Bool, settings: SmoothSettings) -> Bool {
        guard !links.isEmpty else { return false }   // no display link yet: pass it through
        let notches = Self.notches(
            vertical: Self.notches(in: AxisDelta(reading: event, axis: .vertical)),
            horizontal: Self.notches(in: AxisDelta(reading: event, axis: .horizontal)),
            shift: event.flags.contains(.maskShift))
        guard notches.vertical != 0 || notches.horizontal != 0 else { return false }

        let now = CACurrentMediaTime()
        let sign: Double = reverse ? -1 : 1
        if notches.vertical != 0 {
            engine.notch(vertical: true, notches: sign * notches.vertical, at: now, settings: settings)
        }
        if notches.horizontal != 0 {
            engine.notch(vertical: false, notches: sign * notches.horizontal, at: now, settings: settings)
        }
        flags = event.flags
        if playing == nil { start(at: event.location) }
        return true
    }

    /// Which axes a wheel event's notches go on.
    ///
    /// Shift + wheel: macOS leaves the event vertical, with Shift held; each app's framework
    /// (AppKit) turns it sideways, but only for wheel events, not for the trackpad-like events the
    /// Smoother posts. So the Smoother turns it sideways itself, same sign, as AppKit does.
    /// Found in Grimm's 3b test (2026-12-15): shift+scroll stayed vertical.
    static func notches(vertical: Double, horizontal: Double, shift: Bool) -> (vertical: Double, horizontal: Double) {
        if shift && horizontal == 0 { return (0, vertical) }
        return (vertical, horizontal)
    }

    /// How many notches a wheel event is worth, signed: macOS's own wheel acceleration (3C-d,
    /// Grimm 2026-12-16), with a slow notch counted as exactly one, so the step stays a distance.
    ///
    /// Measured on Grimm's wheel (docs/decisions.md, 3d): a slow notch arrives as fixed-point 0.1;
    /// in a fast spin the first notches are 1.2, 2.3, 7.4, then about 11–15. Fixed-point is the
    /// finest field (line is the same, rounded), so that's the multiplier, never below one notch.
    /// Toned down by a fixed share: macOS's full curve went a little too far (3C-e, Grimm
    /// 2026-12-16). Capped, so a strange value from some device can't fling the page.
    static func notches(in delta: AxisDelta) -> Double {
        let value = delta.fixed != 0 ? delta.fixed : Double(delta.line)
        guard value != 0 else { return 0 }
        let macOS = max(abs(value), 1)
        let worth = min(1 + (macOS - 1) * fastSpinShare, maxNotchesPerEvent)
        return value > 0 ? worth : -worth
    }

    /// How much of macOS's extra on a fast notch Sleight keeps: 1 = macOS's full curve.
    /// A fixed value, not a setting (3C-e). A slow notch is one step whatever this is.
    static let fastSpinShare = 0.75

    /// Grimm's fastest spin reached about 15; this leaves room for a faster System Settings scroll
    /// speed while still catching nonsense.
    static let maxNotchesPerEvent = 40.0

    /// Plays the glide on the display the pointer is on, so the events come at that screen's rate.
    private func start(at location: CGPoint) {
        var display: CGDirectDisplayID = 0
        var count: UInt32 = 0
        CGGetDisplaysWithPoint(location, 1, &display, &count)
        guard let link = (count > 0 ? links[display] : nil) ?? links.values.first else { return }
        lastTick = 0
        link.isPaused = false
        playing = link
    }

    // MARK: - Tap thread, the display link

    @objc private func tick(_ link: CADisplayLink) {
        // The first frame of a glide has no previous tick: use one frame's length.
        let dt = lastTick == 0 ? link.targetTimestamp - link.timestamp : link.timestamp - lastTick
        lastTick = link.timestamp
        engine.frame(dt: min(max(dt, 1.0 / 240), 1.0 / 24), at: CACurrentMediaTime()) { post($0) }
        if engine.isIdle { pause() }
    }

    private func pause() {
        playing?.isPaused = true
        playing = nil
    }

    private func post(_ output: Smoother.Output) {
        // Pixel units make the event continuous (spike scroll-fields), so it scrolls like a
        // trackpad; tagged so Sleight's own tap leaves it alone (hard rule 4).
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                  wheel1: output.vertical, wheel2: output.horizontal, wheel3: 0) else { return }
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: output.scroll.rawValue)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: output.momentum.rawValue)
        event.flags = flags
        SyntheticEvent.tag(event)
        event.post(tap: .cgSessionEventTap)
    }

    // MARK: - Ending a glide early

    /// Tap thread: ends any glide at once and closes its labels, so no app is left mid-scroll.
    func stopNow() {
        engine.stop { post($0) }
        pause()
    }

    /// Any thread: ends any glide on the tap thread (before sleep).
    func stopSoon() {
        perform { $0.stopNow() }
    }

    /// Tap thread, as it ends: stops any glide and lets go of the display links.
    func detach() {
        stopNow()
        links.values.forEach { $0.invalidate() }
        links = [:]
    }

    // MARK: - Main thread: display links per screen

    /// Makes a display link for each screen and hands them to the tap thread, replacing the old
    /// ones. Called when the tap starts and whenever screens change.
    @MainActor
    func screensChanged() {
        let fresh = LinkSet()
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
            let link = screen.displayLink(target: self, selector: #selector(tick(_:)))
            link.isPaused = true
            fresh.links[number.uint32Value] = link
        }
        perform { animator in
            animator.stopNow()   // a glide mid-change would tick on a link about to go
            animator.links.values.forEach { $0.invalidate() }
            fresh.links.values.forEach { $0.add(to: .current, forMode: .common) }
            animator.links = fresh.links
        }
    }

    /// Runs `work` on the tap thread, between events.
    private func perform(_ work: @escaping @Sendable (SmoothAnimator) -> Void) {
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) { [self] in work(self) }
        CFRunLoopWakeUp(runLoop)
    }
}

/// Display links made on the main thread, on their way to the tap thread. Only the tap thread
/// touches them after the hand-over.
private final class LinkSet: @unchecked Sendable {
    var links: [CGDirectDisplayID: CADisplayLink] = [:]
}
