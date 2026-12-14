// Phase 1 spike: what happens when we write scroll delta fields. Throwaway. Never imported by the app.
//
// Question (hard rule 8): a scroll event carries each axis three ways: line delta (integer),
// point delta (integer, pixels) and fixed-point delta (double). Phase 0 saw them stay consistent
// (one notch: line 1, point 1, fixed 0.10). When the Reverser negates them, does writing one field
// make CoreGraphics recompute the others? If so, the order of the writes matters.
//
// How: build a scroll event like a wheel notch, write each field alone and print all three,
// then try the two possible orders for a full negation.
//
// Build: swiftc -O main.swift -o scroll-fields
// Run:   ./scroll-fields   (no permission needed: nothing is posted)

import CoreGraphics

func show(_ label: String, _ e: CGEvent) {
    let i = { (f: CGEventField) in e.getIntegerValueField(f) }
    let d = { (f: CGEventField) in e.getDoubleValueField(f) }
    print(String(format: "%-34@ v: line=%3lld point=%4lld fixed=%6.2f | h: line=%3lld point=%4lld fixed=%6.2f | continuous=%lld",
                 label as NSString,
                 i(.scrollWheelEventDeltaAxis1), i(.scrollWheelEventPointDeltaAxis1), d(.scrollWheelEventFixedPtDeltaAxis1),
                 i(.scrollWheelEventDeltaAxis2), i(.scrollWheelEventPointDeltaAxis2), d(.scrollWheelEventFixedPtDeltaAxis2),
                 i(.scrollWheelEventIsContinuous)))
}

func fresh(_ v: Int32 = 3, _ h: Int32 = 2) -> CGEvent {
    CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: v, wheel2: h, wheel3: 0)!
}

import Foundation

show("fresh (line units, 3 / 2)", fresh())

var e = fresh(); e.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -3)
show("write line only", e)

e = fresh(); e.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: -30)
show("write point only", e)

e = fresh(); e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -3)
show("write fixed only", e)

// Order A: fixed, point, line (line last)
e = fresh()
let a = (e.getIntegerValueField(.scrollWheelEventDeltaAxis1), e.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), e.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1))
e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -a.2)
e.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: -a.1)
e.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -a.0)
show("negate, order fixed→point→line", e)

// Order B: line, point, fixed (line first)
e = fresh()
e.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -a.0)
e.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: -a.1)
e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -a.2)
show("negate, order line→point→fixed", e)

// Same check with a pixel-unit event (how a fast spin arrives: line 9, point 94)
let p = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 94, wheel2: 0, wheel3: 0)!
show("fresh (pixel units, 94)", p)
let b = (p.getIntegerValueField(.scrollWheelEventDeltaAxis1), p.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), p.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1))
p.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -b.0)
p.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: -b.1)
p.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -b.2)
show("pixel, negate line→point→fixed", p)
