// Phase 3a spike: how apps take smoothed synthetic scrolls. Throwaway. Never imported by the app.
//
// Questions (hard rule 8, docs/decisions.md 3A–3F):
//  1. Sleight's Smoother will post pixel scroll events. Which phase scheme do apps handle well?
//       none     – no phases at all (scroll phase 0, momentum phase 0)
//       scroll   – one "gesture": began (1), changed (2)…, ended (4); no momentum
//       momentum – began/changed while notches arrive, ended, then the tail as momentum (1, 2…, 3)
//     "Well" = scrolls the right distance, no double scroll, no stuck rubber band, stops cleanly.
//     Test apps (PLAN Phase 3): Safari, Chrome, Finder, Xcode, Preview, Ableton.
//  2. Can a display link (NSScreen.displayLink, macOS 14+) drive the animation on a background
//     thread's run loop (the tap's thread in Sleight)? At what rate does it fire?
//
// The model is decision 3A-a/3B-a: each notch adds a fixed distance (the step) to what's left to
// scroll; each frame posts a share of what's left, so the glide finishes in about `duration`.
//
// Build: swiftc -O main.swift -o smooth-post
// Run:   ./smooth-post play  [--phases none|scroll|momentum] [--notches 3] [--gap 120] [--up] [--delay 3] [--at x,y]
//        ./smooth-post wheel [--phases …] [--reverse]   (quit Sleight first: this swallows wheel events itself)
//        common: [--step 120] [--duration 200]
//        test delivery: [--pid N --window W --at x,y]  posts to one app's window, not under the pointer
// Needs Accessibility permission for whatever runs it (posting events, and the tap in wheel mode).

import AppKit
import CoreGraphics
import QuartzCore

// MARK: - Options

enum Phases: String { case none, scroll, momentum }

struct Options {
    var mode = "play"
    var phases = Phases.scroll
    var step = 120.0          // px per notch
    var duration = 200.0      // ms for a glide to (nearly) finish
    var notches = 3
    var gapMs = 120.0
    var up = false
    var delay = 3.0
    var at: CGPoint?
    var pid: pid_t?           // post straight to this app (not through the pointer), for tests
    var window: Int64?        // …and this window of it
    var reverse = false       // wheel mode: flip the notch, as Sleight's Reverser would
}

func parse() -> Options {
    var o = Options()
    var args = Array(CommandLine.arguments.dropFirst())
    if let first = args.first, !first.hasPrefix("--") { o.mode = first; args.removeFirst() }
    var i = 0
    func next() -> String { i += 1; return i < args.count ? args[i] : "" }
    while i < args.count {
        switch args[i] {
        case "--phases": o.phases = Phases(rawValue: next()) ?? .scroll
        case "--step": o.step = Double(next()) ?? o.step
        case "--duration": o.duration = Double(next()) ?? o.duration
        case "--notches": o.notches = Int(next()) ?? o.notches
        case "--gap": o.gapMs = Double(next()) ?? o.gapMs
        case "--up": o.up = true
        case "--delay": o.delay = Double(next()) ?? o.delay
        case "--at":
            let p = next().split(separator: ",").compactMap { Double($0) }
            if p.count == 2 { o.at = CGPoint(x: p[0], y: p[1]) }
        case "--reverse": o.reverse = true
        case "--pid": o.pid = pid_t(next())
        case "--window": o.window = Int64(next())
        default: print("unknown option \(args[i])"); exit(2)
        }
        i += 1
    }
    return o
}

let opts = parse()
let tagValue: Int64 = 0x534C_4549_4748_54   // same tag as Sleight ("SLEIGHT")

// MARK: - Glide (one axis, vertical only in this spike)

/// What's left to scroll, and how a frame takes its share of it.
final class Glide {
    var remaining = 0.0
    var carry = 0.0           // sub-pixel left over, so integer events add up exactly
    var lastNotch = 0.0       // time of the last notch (seconds, CACurrentMediaTime)
    var inGesture = false     // a "began" has been posted and no "ended" yet
    var inMomentum = false
    var posted = 0            // total px posted, for the log
    var frames = 0

    /// Exponential ease: after `duration`, ~98% is done (4 time constants).
    func share(dt: Double) -> Double {
        let tau = max(opts.duration / 1000 / 4, 0.001)
        return remaining * (1 - exp(-dt / tau))
    }
}

let glide = Glide()

func post(dy: Int32, phase: Int64, momentum: Int64) {
    guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                          wheel1: dy, wheel2: 0, wheel3: 0) else { return }
    e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
    e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
    e.setIntegerValueField(.eventSourceUserData, value: tagValue)
    if let at = opts.at { e.location = at }
    if let pid = opts.pid {
        // Test delivery: straight to one app, so the scroll can't land in whatever window is
        // under the pointer. Window fields 91/92 tell AppKit which window it's for.
        // FINDING (15 Dec 2026): a background Finder window didn't scroll this way, with or
        // without phases. Scrolls only land through the normal path (the window under the pointer).
        if let w = opts.window {
            e.setIntegerValueField(CGEventField(rawValue: 91)!, value: w)
            e.setIntegerValueField(CGEventField(rawValue: 92)!, value: w)
        }
        e.postToPid(pid)
    } else {
        e.post(tap: .cgSessionEventTap)
    }
}

/// One display-link frame.
func frame(dt: Double, now: Double) {
    glide.frames += 1
    let notchesStillComing = now - glide.lastNotch < 0.06   // within ~a notch gap: "fingers down"

    if abs(glide.remaining) < 0.5 {
        // Done: flush the carry, close the gesture, stop the link.
        finish()
        return
    }

    // Take this frame's share from what's left; post it in whole pixels and carry the fraction.
    let share = glide.share(dt: dt)
    glide.remaining -= share
    let amount = share + glide.carry
    let whole = amount.rounded(.towardZero)
    glide.carry = amount - whole
    glide.posted += Int(whole)

    switch opts.phases {
    case .none:
        if whole != 0 { post(dy: Int32(whole), phase: 0, momentum: 0) }
    case .scroll:
        let phase: Int64 = glide.inGesture ? 2 : 1
        glide.inGesture = true
        post(dy: Int32(whole), phase: phase, momentum: 0)
    case .momentum:
        if notchesStillComing || !glide.inGesture && !glide.inMomentum {
            if glide.inMomentum { post(dy: 0, phase: 0, momentum: 3); glide.inMomentum = false }
            let phase: Int64 = glide.inGesture ? 2 : 1
            glide.inGesture = true
            post(dy: Int32(whole), phase: phase, momentum: 0)
        } else {
            if glide.inGesture { post(dy: 0, phase: 4, momentum: 0); glide.inGesture = false }
            let m: Int64 = glide.inMomentum ? 2 : 1
            glide.inMomentum = true
            post(dy: Int32(whole), phase: 0, momentum: m)
        }
    }
}

func finish() {
    // Whatever is left (under a pixel of glide plus the carried fraction) goes out in one last event.
    let rest = (glide.remaining + glide.carry).rounded()
    if rest != 0 {
        let p: Int64 = opts.phases == .scroll || (opts.phases == .momentum && glide.inGesture) ? 2 : 0
        let m: Int64 = opts.phases == .momentum && glide.inMomentum ? 2 : 0
        post(dy: Int32(rest), phase: p, momentum: m)
        glide.posted += Int(rest)
    }
    switch opts.phases {
    case .none: break
    case .scroll:
        if glide.inGesture { post(dy: 0, phase: 4, momentum: 0) }
    case .momentum:
        if glide.inGesture { post(dy: 0, phase: 4, momentum: 0) }
        if glide.inMomentum { post(dy: 0, phase: 0, momentum: 3) }
    }
    glide.inGesture = false
    glide.inMomentum = false
    glide.remaining = 0
    glide.carry = 0
    print(String(format: "glide done: posted %d px in %d frames", glide.posted, glide.frames))
    glide.posted = 0
    glide.frames = 0
    driver.pause()
}

func notch(direction: Double) {
    // A notch against the glide's direction cancels what's left (no tug of war), then adds its step.
    if glide.remaining != 0 && (glide.remaining > 0) != (direction > 0) { glide.remaining = 0; glide.carry = 0 }
    glide.remaining += direction * opts.step
    glide.lastNotch = CACurrentMediaTime()
    driver.resume()
}

// MARK: - Display link on a background thread (question 2)

final class Driver: NSObject {
    var link: CADisplayLink?
    var last: CFTimeInterval = 0
    var rateStart: CFTimeInterval = 0
    var rateFrames = 0

    func install() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.screens[0]
        let l = screen.displayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .current, forMode: .common)
        l.isPaused = true
        link = l
        print("display link on \(screen.localizedName), thread \(Thread.isMainThread ? "main" : "background"), max \(screen.maximumFramesPerSecond) fps")
    }

    func resume() {
        guard let link, link.isPaused else { return }
        last = 0
        rateStart = 0
        rateFrames = 0
        link.isPaused = false
    }

    func pause() {
        if let link, rateFrames > 1 {
            let rate = Double(rateFrames - 1) / (link.timestamp - rateStart)
            print(String(format: "display link: %.1f Hz over %d frames (main thread: %@)",
                         rate, rateFrames, Thread.isMainThread ? "yes" : "no"))
        }
        link?.isPaused = true
    }

    @objc func tick(_ l: CADisplayLink) {
        let now = l.timestamp
        if rateStart == 0 { rateStart = now }
        rateFrames += 1
        let dt = last == 0 ? (l.targetTimestamp - l.timestamp) : now - last
        last = now
        frame(dt: min(max(dt, 1.0 / 240), 1.0 / 24), now: CACurrentMediaTime())
    }
}

let driver = Driver()

// MARK: - Wheel mode: swallow real wheel notches and smooth them

var tapPort: CFMachPort?

func installTap() {
    let mask = CGEventMask(1) << CGEventType.scrollWheel.rawValue
    tapPort = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                eventsOfInterest: mask, callback: { _, type, event, _ in
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tapPort { CGEvent.tapEnable(tap: tapPort, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type == .scrollWheel,
              event.getIntegerValueField(.eventSourceUserData) != tagValue,
              event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0 else {
            return Unmanaged.passUnretained(event)
        }
        let line = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        guard line != 0 else { return Unmanaged.passUnretained(event) }   // horizontal: left alone in the spike
        let sign: Double = line > 0 ? 1 : -1
        notch(direction: opts.reverse ? -sign : sign)   // sign only: macOS's own acceleration is ignored (3A-a)
        return nil                            // swallowed
    }, userInfo: nil)
    guard let tapPort else { print("tap failed: no Accessibility permission?"); exit(1) }
    CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, tapPort, 0), .commonModes)
    CGEvent.tapEnable(tap: tapPort, enable: true)
}

// MARK: - Main

_ = NSApplication.shared   // NSScreen needs AppKit set up
print("trusted for Accessibility: \(AXIsProcessTrusted())")
print("mode \(opts.mode), phases \(opts.phases.rawValue), step \(opts.step) px, duration \(opts.duration) ms")

let worker = Thread {
    driver.install()
    if opts.mode == "wheel" {
        installTap()
        print("wheel mode: scroll with the mouse wheel; Ctrl-C to stop")
    } else {
        let dir: Double = opts.up ? 1 : -1   // pixel dy > 0 scrolls content down (towards the top)
        print("play: \(opts.notches) notches every \(Int(opts.gapMs)) ms after \(opts.delay) s")
        for k in 0..<opts.notches {
            let when = opts.delay + Double(k) * opts.gapMs / 1000
            let t = Timer(timeInterval: when, repeats: false) { _ in notch(direction: dir) }
            RunLoop.current.add(t, forMode: .common)
        }
        let quit = Timer(timeInterval: opts.delay + Double(opts.notches) * opts.gapMs / 1000 + opts.duration / 1000 + 1.5,
                         repeats: false) { _ in exit(0) }
        RunLoop.current.add(quit, forMode: .common)
    }
    RunLoop.current.run()
}
worker.name = "smooth-post"
worker.qualityOfService = .userInteractive
worker.start()

signal(SIGINT) { _ in exit(0) }
dispatchMain()
