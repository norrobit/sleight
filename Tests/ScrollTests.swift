import CoreGraphics
import Testing

@Suite("Wheel vs trackpad")
struct DeviceClassifierTests {
    @Test func zeroMeansWheel() {
        #expect(DeviceClassifier.source(isContinuousField: 0) == .wheel)
    }

    @Test func nonZeroMeansContinuous() {
        #expect(DeviceClassifier.source(isContinuousField: 1) == .continuous)
    }

    @Test func realEvents() {
        #expect(DeviceClassifier.source(of: ScrollEventFactory.wheel(vertical: .oneNotch)) == .wheel)
        #expect(DeviceClassifier.source(of: ScrollEventFactory.continuous(verticalPixels: 40)) == .continuous)
    }
}

// The fixed-point field stores 16.16 fixed point, so 0.1 is held as 0.0999908…
// Tests therefore compare an event with its own values read before the change,
// never with the literal it was built from.

@Suite("Reverser")
struct ReverserTests {
    @Test func negatedFlipsAllThree() {
        #expect(AxisDelta.fastSpin.negated() == AxisDelta(line: -9, point: -94, fixed: -9.4))
    }

    @Test func reversesVerticalExactly() {
        let event = ScrollEventFactory.wheel(vertical: .fastSpin)
        let before = ScrollEventFactory.deltas(event, .vertical)
        Reverser.reverse(event)
        #expect(ScrollEventFactory.deltas(event, .vertical) == before.negated())
    }

    @Test func reversesBothAxes() {
        let event = ScrollEventFactory.wheel(vertical: .oneNotch, horizontal: .fastSpin)
        let v = ScrollEventFactory.deltas(event, .vertical)
        let h = ScrollEventFactory.deltas(event, .horizontal)
        Reverser.reverse(event)
        #expect(ScrollEventFactory.deltas(event, .vertical) == v.negated())
        #expect(ScrollEventFactory.deltas(event, .horizontal) == h.negated())
    }

    @Test func idleAxisStaysZero() {
        let event = ScrollEventFactory.wheel(vertical: .oneNotch)
        Reverser.reverse(event)
        #expect(ScrollEventFactory.deltas(event, .horizontal) == .zero)
    }

    @Test func reversingTwiceRestoresTheEvent() {
        let event = ScrollEventFactory.wheel(vertical: .oneNotch, horizontal: .fastSpin)
        let v = ScrollEventFactory.deltas(event, .vertical)
        let h = ScrollEventFactory.deltas(event, .horizontal)
        Reverser.reverse(event)
        Reverser.reverse(event)
        #expect(ScrollEventFactory.deltas(event, .vertical) == v)
        #expect(ScrollEventFactory.deltas(event, .horizontal) == h)
    }

    /// Pins the spike finding: writing the line field recomputes point. If CoreGraphics ever stops
    /// doing that, this test tells us the write order no longer matters (and nothing breaks).
    /// If it starts recomputing from point or fixed instead, `reversesVerticalExactly` fails.
    @Test func lineWriteRecomputesPoint() {
        let event = ScrollEventFactory.wheel(vertical: AxisDelta(line: 3, point: 30, fixed: 3))
        event.setIntegerValueField(ScrollAxis.vertical.lineField, value: -3)
        #expect(event.getIntegerValueField(ScrollAxis.vertical.pointField) != -30)
    }
}

@Suite("Routing one scroll event")
struct ScrollRouterTests {
    let on = ScrollSettings(reverse: true)

    @Test func wheelIsReversed() {
        let event = ScrollEventFactory.wheel(vertical: .oneNotch)
        let before = ScrollEventFactory.deltas(event, .vertical)
        #expect(ScrollRouter.route(event, settings: on) == .reversed)
        #expect(ScrollEventFactory.deltas(event, .vertical) == before.negated())
    }

    @Test func trackpadIsNeverTouched() {
        let event = ScrollEventFactory.continuous(verticalPixels: 40)
        let before = ScrollEventFactory.deltas(event, .vertical)
        #expect(ScrollRouter.route(event, settings: on) == .ignoredContinuous)
        #expect(ScrollEventFactory.deltas(event, .vertical) == before)
    }

    @Test func ownEventsAreNeverTouched() {
        let event = ScrollEventFactory.wheel(vertical: .oneNotch)
        SyntheticEvent.tag(event)
        let before = ScrollEventFactory.deltas(event, .vertical)
        #expect(ScrollRouter.route(event, settings: on) == .ignoredSynthetic)
        #expect(ScrollEventFactory.deltas(event, .vertical) == before)
    }

    @Test func nothingHappensWhenSwitchedOff() {
        let event = ScrollEventFactory.wheel(vertical: .oneNotch)
        let before = ScrollEventFactory.deltas(event, .vertical)
        #expect(ScrollRouter.route(event, settings: ScrollSettings(reverse: false)) == .ignoredInactive)
        #expect(ScrollEventFactory.deltas(event, .vertical) == before)
    }

    @Test func untaggedEventsAreNotOurs() {
        #expect(!SyntheticEvent.isTagged(ScrollEventFactory.wheel(vertical: .oneNotch)))
    }
}

@Suite("Settings hand-off to the tap thread")
struct ScrollSettingsBoxTests {
    @Test func updateIsSeen() {
        let box = ScrollSettingsBox(ScrollSettings(reverse: true))
        box.update(ScrollSettings(reverse: false))
        #expect(box.current == ScrollSettings(reverse: false))
    }
}
