// Phase 0 spike: delta logger. Throwaway. Never imported by the app.
//
// Question it answers: is macOS applying pointer acceleration to the mouse right now?
//
// How: we read the same mouse movement twice.
//   1. Raw device counts straight from the mouse, via IOHIDManager (before macOS processes them).
//   2. The processed pointer delta macOS hands to apps, via a listen-only CGEventTap.
// Every 100 ms we print the speed (raw counts/s) and the ratio processed / raw.
//   - Ratio stays flat whatever the speed  -> no acceleration (linear).
//   - Ratio climbs as you move faster      -> acceleration is on.
//
// It also logs scroll events with the fields Sleight will use to tell a wheel from a trackpad
// (isContinuous, scroll phase, momentum phase) and the three delta representations.
//
// Build: swiftc -O main.swift -o delta-logger
// Run:   ./delta-logger            (moves + scrolls)
//        ./delta-logger --scroll   (scroll events only, one line each)
// Ctrl-C to stop.

import Foundation
import CoreGraphics
import IOKit.hid

setvbuf(stdout, nil, _IOLBF, 0)   // flush per line, so piping to a file (tee) works live
let scrollOnly = CommandLine.arguments.contains("--scroll")

// MARK: - Accumulators (main thread only: both callbacks run on the main run loop)

var rawDX = 0, rawDY = 0       // device counts from HID
var cgDX = 0.0, cgDY = 0.0     // processed deltas from the event tap

// MARK: - 1. Raw HID input

let hid = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
// Generic Desktop / Mouse. Trackpads also match; keep the trackpad still during tests.
IOHIDManagerSetDeviceMatching(hid, [
    kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
    kIOHIDDeviceUsageKey: kHIDUsage_GD_Mouse,
] as CFDictionary)

IOHIDManagerRegisterInputValueCallback(hid, { _, _, _, value in
    let element = IOHIDValueGetElement(value)
    guard IOHIDElementGetUsagePage(element) == kHIDPage_GenericDesktop else { return }
    let v = IOHIDValueGetIntegerValue(value)
    switch Int(IOHIDElementGetUsage(element)) {
    case kHIDUsage_GD_X: rawDX += v
    case kHIDUsage_GD_Y: rawDY += v
    default: break
    }
}, nil)
IOHIDManagerScheduleWithRunLoop(hid, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
let openResult = IOHIDManagerOpen(hid, IOOptionBits(kIOHIDOptionsTypeNone))
if openResult != kIOReturnSuccess {
    print("HID open failed (\(openResult)). Probably needs Input Monitoring for this terminal app.")
}
if let devices = IOHIDManagerCopyDevices(hid) as? Set<IOHIDDevice> {
    for d in devices {
        let name = IOHIDDeviceGetProperty(d, kIOHIDProductKey as CFString) as? String ?? "?"
        let transport = IOHIDDeviceGetProperty(d, kIOHIDTransportKey as CFString) as? String ?? "?"
        print("HID device: \(name) [\(transport)]")
    }
}

// MARK: - 2. Processed events (listen-only tap: observes, never modifies)

let moveTypes: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
var mask: CGEventMask = 1 << CGEventType.scrollWheel.rawValue
if !scrollOnly { for t in moveTypes { mask |= 1 << t.rawValue } }

func describeScroll(_ e: CGEvent) -> String {
    let f = { (field: CGEventField) in e.getIntegerValueField(field) }
    let d = { (field: CGEventField) in e.getDoubleValueField(field) }
    return String(format: "SCROLL continuous=%lld phase=%lld momentum=%lld | line=%lld,%lld point=%lld,%lld fixed=%.2f,%.2f",
                  f(.scrollWheelEventIsContinuous), f(.scrollWheelEventScrollPhase),
                  f(.scrollWheelEventMomentumPhase),
                  f(.scrollWheelEventDeltaAxis1), f(.scrollWheelEventDeltaAxis2),
                  f(.scrollWheelEventPointDeltaAxis1), f(.scrollWheelEventPointDeltaAxis2),
                  d(.scrollWheelEventFixedPtDeltaAxis1), d(.scrollWheelEventFixedPtDeltaAxis2))
}

var tapRef: CFMachPort?
let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                            options: .listenOnly, eventsOfInterest: mask,
                            callback: { _, type, event, _ in
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
        if let t = tapRef { CGEvent.tapEnable(tap: t, enable: true) }
    case .scrollWheel:
        print(describeScroll(event))
    default:
        cgDX += event.getDoubleValueField(.mouseEventDeltaX)
        cgDY += event.getDoubleValueField(.mouseEventDeltaY)
    }
    return Unmanaged.passUnretained(event)
}, userInfo: nil)

guard let tap else {
    print("Event tap failed. Grant this terminal app Accessibility / Input Monitoring and retry.")
    exit(1)
}
tapRef = tap
CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
CGEvent.tapEnable(tap: tap, enable: true)

// MARK: - Report every 100 ms

let window = 0.1
if !scrollOnly {
    print("speed(raw counts/s)  raw(dx,dy)   processed(dx,dy)   ratio")
    Timer.scheduledTimer(withTimeInterval: window, repeats: true) { _ in
        defer { rawDX = 0; rawDY = 0; cgDX = 0; cgDY = 0 }
        let raw = hypot(Double(rawDX), Double(rawDY))
        guard raw >= 2 else { return }   // ignore idle / jitter
        let processed = hypot(cgDX, cgDY)
        print(String(format: "%8.0f            %5d,%-5d   %7.1f,%-7.1f   %.3f",
                     raw / window, rawDX, rawDY, cgDX, cgDY, processed / raw))
    }
}

print(scrollOnly ? "Logging scroll events. Ctrl-C to stop." : "Move the mouse slow, then fast. Ctrl-C to stop.")
CFRunLoopRun()
