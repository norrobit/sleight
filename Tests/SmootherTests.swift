import CoreGraphics
import Foundation
import Testing

/// Drives a Smoother the way the display link does: frames every 1/60 s.
private struct Run {
    var smoother = Smoother()
    var time = 100.0
    var outputs: [Smoother.Output] = []
    let settings = SmoothSettings(step: 120, duration: 0.2)
    static let frame = 1.0 / 60

    mutating func notch(_ notches: Double, vertical: Bool = true) {
        smoother.notch(vertical: vertical, notches: notches, at: time, settings: settings)
    }

    /// Runs `count` frames (or until idle, when nil; at most 10 s).
    mutating func frames(_ count: Int? = nil) {
        var n = 0
        while count.map({ n < $0 }) ?? !smoother.isIdle, n < 600 {
            time += Self.frame
            smoother.frame(dt: Self.frame, at: time) { outputs.append($0) }
            n += 1
        }
    }

    /// Waits without frames (as if notches were spaced out), then a notch.
    mutating func wait(_ seconds: Double) { time += seconds }

    var verticalTotal: Int { outputs.reduce(0) { $0 + Int($1.vertical) } }
    var horizontalTotal: Int { outputs.reduce(0) { $0 + Int($1.horizontal) } }
    var scrollPhases: [Smoother.ScrollPhase] { outputs.map(\.scroll).filter { $0 != .none } }
    var momentumPhases: [Smoother.MomentumPhase] { outputs.map(\.momentum).filter { $0 != .none } }
}

@Suite("Smoother: distance")
struct SmootherDistanceTests {
    @Test func oneNotchScrollsExactlyOneStep() {
        var run = Run()
        run.notch(1)
        run.frames()
        #expect(run.verticalTotal == 120)
        #expect(run.smoother.isIdle)
    }

    @Test func slowNotchesAddUpExactly() {
        var run = Run()
        for _ in 0..<5 {
            run.notch(-1)
            run.frames(6)
        }
        run.frames()
        #expect(run.verticalTotal == -600)
    }

    @Test func glideFinishesInAboutTheDuration() {
        var run = Run()
        run.notch(1)
        run.frames()
        // 98 % by 200 ms, the last half pixel a little later: well under half a second.
        let seconds = Double(run.outputs.count) * Run.frame
        #expect(seconds < 0.45)
        // Eases out: the fastest frame moves more than the last moving frame.
        let moving = run.outputs.map(\.vertical).filter { $0 != 0 }
        #expect(moving.max()! > moving.last!)
    }

    @Test func softStartBuildsUpInsteadOfJumping() {
        var run = Run()
        run.notch(1)
        run.frames()
        let moving = run.outputs.map(\.vertical).filter { $0 != 0 }
        #expect(moving[0] < moving[1])          // speeds up over the first frames
        #expect(moving[0] < 120 / 5)            // 3b's ease-out moved 28 % (34 px) in frame one
        #expect(moving.allSatisfy { $0 > 0 })   // never goes backwards
    }

    @Test func notchesInARowDoNotRestartFromRest() {
        var run = Run()
        run.notch(1)
        run.frames(3)
        let lastBefore = run.outputs.last!.vertical
        run.notch(1)
        run.frames(1)
        #expect(run.outputs.last!.vertical >= lastBefore)   // carries its speed into the next notch
        run.frames()
        #expect(run.verticalTotal == 240)
    }


    @Test func turningBackCancelsWhatIsLeft() {
        var run = Run()
        run.notch(1)
        run.frames(3)
        let before = run.verticalTotal
        run.notch(-1)
        run.frames()
        #expect(before > 0 && before < 120)
        #expect(run.verticalTotal == before - 120)   // the rest of the first notch was dropped
    }

    @Test func horizontalIsItsOwnAxis() {
        var run = Run()
        run.notch(1, vertical: false)
        run.frames()
        #expect(run.horizontalTotal == 120)
        #expect(run.verticalTotal == 0)
    }

    @Test func bothAxesAtOnce() {
        var run = Run()
        run.notch(1)
        run.notch(-1, vertical: false)
        run.frames()
        #expect(run.verticalTotal == 120)
        #expect(run.horizontalTotal == -120)
    }

    @Test func stepAndDurationComeFromTheLatestNotch() {
        var run = Run()
        run.smoother.notch(vertical: true, notches: 1, at: run.time,
                           settings: SmoothSettings(step: 40, duration: 0.5))
        run.frames()
        #expect(run.verticalTotal == 40)
    }
}

@Suite("Smoother: fast spins (3C-d, macOS's curve)")
struct SmootherFastSpinTests {
    @Test func notchesWorthMoreScrollFurther() {
        var run = Run()
        run.notch(7.5)
        run.frames()
        #expect(run.verticalTotal == 900)   // 7.5 × 120
    }

    @Test func aSpinAddsUpExactly() {
        var run = Run()
        for worth in [1.0, 2.25, 7.4, 11.0, 13.0] {   // a measured spin's shape
            run.notch(-worth)
            run.frames(1)
        }
        run.frames()
        #expect(run.verticalTotal == -4158)   // 34.65 × 120, rounded
    }

    @Test func turningBackMidSpinStillCancels() {
        var run = Run()
        run.notch(13)
        run.frames(2)
        let before = run.verticalTotal
        run.notch(-1)
        run.frames()
        #expect(run.verticalTotal == before - 120)
    }
}

@Suite("Smoother: phase labels (3a)")
struct SmootherPhaseTests {
    @Test func oneNotchIsAGestureThenMomentum() {
        var run = Run()
        run.notch(1)
        run.frames()
        #expect(run.scrollPhases.first == .began)
        #expect(run.scrollPhases.last == .ended)
        #expect(run.scrollPhases.filter { $0 == .began }.count == 1)
        #expect(run.scrollPhases.filter { $0 == .ended }.count == 1)
        #expect(run.momentumPhases.first == .begin)
        #expect(run.momentumPhases.last == .end)
        #expect(run.momentumPhases.dropFirst().dropLast().allSatisfy { $0 == .continue })
    }

    @Test func gestureEndsBeforeMomentumBegins() {
        var run = Run()
        run.notch(1)
        run.frames()
        let ended = run.outputs.firstIndex { $0.scroll == .ended }!
        let begin = run.outputs.firstIndex { $0.momentum == .begin }!
        #expect(ended < begin)
        // Labels never mix: an event is either part of the gesture or of the momentum.
        #expect(run.outputs.allSatisfy { $0.scroll == .none || $0.momentum == .none })
    }

    @Test func aNotchDuringMomentumEndsItAndStartsAGesture() {
        var run = Run()
        run.notch(1)
        run.frames(8)   // past the gesture window: coasting
        #expect(run.momentumPhases.contains(.begin))
        let mark = run.outputs.count
        run.notch(1)
        run.frames()
        let after = Array(run.outputs[mark...])
        #expect(after.first?.momentum == .end)
        #expect(after.dropFirst().first?.scroll == .began)
    }

    @Test func notchesThatKeepComingStayOneGesture() {
        var run = Run()
        for _ in 0..<5 { run.notch(1); run.frames(2) }   // 33 ms apart, inside the window
        run.frames()
        #expect(run.scrollPhases.filter { $0 == .began }.count == 1)
    }

    @Test func endsIdleWithEverythingClosed() {
        var run = Run()
        run.notch(1)
        run.frames()
        #expect(run.smoother.isIdle)
        let mark = run.outputs.count
        run.frames(5)
        #expect(run.outputs.count == mark)   // nothing posted once idle
    }

    @Test func stopClosesTheGestureAndDropsTheRest() {
        var run = Run()
        run.notch(1)
        run.frames(2)
        run.smoother.stop { run.outputs.append($0) }
        #expect(run.outputs.last == Smoother.Output(scroll: .ended))
        #expect(run.smoother.isIdle)
        #expect(run.verticalTotal < 120)
    }

    @Test func stopClosesMomentum() {
        var run = Run()
        run.notch(1)
        run.frames(8)
        run.smoother.stop { run.outputs.append($0) }
        #expect(run.outputs.last == Smoother.Output(momentum: .end))
    }

    @Test func stopWhenIdlePostsNothing() {
        var run = Run()
        run.smoother.stop { run.outputs.append($0) }
        #expect(run.outputs.isEmpty)
    }
}

/// Stands in for the SmoothAnimator: records what the router hands it.
private final class FakeSink: NotchSink {
    var accepts = true
    var taken: [(reverse: Bool, settings: SmoothSettings)] = []
    func take(_ event: CGEvent, reverse: Bool, settings: SmoothSettings) -> Bool {
        taken.append((reverse, settings))
        return accepts
    }
}

@Suite("Routing with smoothing on")
struct SmoothRoutingTests {
    let smoothOn = ScrollSettings(reverse: true, smooth: .standard)

    @Test func wheelGoesToTheSmootherUntouched() {
        let sink = FakeSink()
        let event = ScrollEventFactory.wheel(vertical: .oneNotch)
        let before = ScrollEventFactory.deltas(event, .vertical)
        #expect(ScrollRouter.route(event, settings: smoothOn, smoother: sink) == .smoothed)
        #expect(sink.taken.count == 1 && sink.taken[0].reverse && sink.taken[0].settings == .standard)
        #expect(ScrollEventFactory.deltas(event, .vertical) == before)   // the Smoother reverses, not the router
    }

    @Test func trackpadNeverReachesTheSmoother() {
        let sink = FakeSink()
        #expect(ScrollRouter.route(ScrollEventFactory.continuous(verticalPixels: 40), settings: smoothOn, smoother: sink) == .ignoredContinuous)
        #expect(sink.taken.isEmpty)
    }

    @Test func ownEventsNeverReachTheSmoother() {
        let sink = FakeSink()
        let event = ScrollEventFactory.wheel(vertical: .oneNotch)
        SyntheticEvent.tag(event)
        #expect(ScrollRouter.route(event, settings: smoothOn, smoother: sink) == .ignoredSynthetic)
        #expect(sink.taken.isEmpty)
    }

    @Test func smoothingOffSkipsTheSmoother() {
        let sink = FakeSink()
        #expect(ScrollRouter.route(ScrollEventFactory.wheel(vertical: .oneNotch), settings: ScrollSettings(reverse: true), smoother: sink) == .reversed)
        #expect(sink.taken.isEmpty)
    }

    @Test func aSmootherThatCantTakeItLeavesItToTheReverser() {
        let sink = FakeSink()
        sink.accepts = false
        let event = ScrollEventFactory.wheel(vertical: .oneNotch)
        let before = ScrollEventFactory.deltas(event, .vertical)
        #expect(ScrollRouter.route(event, settings: smoothOn, smoother: sink) == .reversed)
        #expect(ScrollEventFactory.deltas(event, .vertical) == before.negated())
    }

    @Test func aSlowNotchIsExactlyOne() {
        #expect(SmoothAnimator.notches(in: .oneNotch) == 1)                  // fixed 0.1
        #expect(SmoothAnimator.notches(in: AxisDelta.oneNotch.negated()) == -1)
        #expect(SmoothAnimator.notches(in: .zero) == 0)
        #expect(SmoothAnimator.notches(in: AxisDelta(line: -1, point: 0, fixed: 0)) == -1)   // line fallback
    }

    @Test func aFastNotchKeepsPartOfMacOSsExtra() {
        let share = SmoothAnimator.fastSpinShare
        // macOS says 9.4 notches: Sleight keeps one, plus its share of the other 8.4.
        #expect(abs(SmoothAnimator.notches(in: .fastSpin) - (1 + 8.4 * share)) < 1e-9)
        #expect(abs(SmoothAnimator.notches(in: AxisDelta.fastSpin.negated()) + (1 + 8.4 * share)) < 1e-9)
        // Grimm's wheel, start of a spin: 1.195 (docs/decisions.md, 3d).
        #expect(abs(SmoothAnimator.notches(in: AxisDelta(line: 1, point: 12, fixed: 1.195)) - (1 + 0.195 * share)) < 1e-9)
    }

    @Test func fasterStillMeansFurther() {
        let worth = [1.195, 2.26, 7.4, 11.0, 14.7].map {
            SmoothAnimator.notches(in: AxisDelta(line: Int64($0.rounded()), point: Int64($0 * 10), fixed: $0))
        }
        #expect(worth == worth.sorted())
        #expect(worth.allSatisfy { $0 > 1 })
    }

    @Test func aStrangeValueIsCapped() {
        let huge = AxisDelta(line: 900, point: 9000, fixed: 900)
        #expect(SmoothAnimator.notches(in: huge) == SmoothAnimator.maxNotchesPerEvent)
        #expect(SmoothAnimator.notches(in: huge.negated()) == -SmoothAnimator.maxNotchesPerEvent)
    }
}

@Suite("Smooth settings in the config")
struct SmoothConfigTests {
    @Test func defaults() {
        let smooth = SleightConfig().global.scroll.smooth
        #expect(!smooth.enabled)
        #expect(smooth.settings == .standard)
        #expect(SleightConfig().scrollSettings.smooth == nil)
    }

    @Test func readsStepAndDuration() throws {
        let config = try decodeSmooth(#"{"enabled":true,"step":80,"durationMs":300}"#)
        #expect(config.scrollSettings.smooth == SmoothSettings(step: 80, duration: 0.3))
    }

    @Test func handEditsOutOfRangeAreKeptInBounds() throws {
        let config = try decodeSmooth(#"{"enabled":true,"step":0,"durationMs":99999}"#)
        #expect(config.scrollSettings.smooth == SmoothSettings(step: 10, duration: 1))
    }

    @Test func aBadValueTakesTheDefault() throws {
        let config = try decodeSmooth(#"{"enabled":true,"step":"far"}"#)
        #expect(config.global.scroll.smooth.step == SmoothSettings.standard.step)
        #expect(config.global.scroll.smooth.enabled)
    }

    private func decodeSmooth(_ smooth: String) throws -> SleightConfig {
        try JSONDecoder().decode(SleightConfig.self, from: Data(#"{"global":{"scroll":{"smooth":\#(smooth)}}}"#.utf8))
    }
}

@Suite("Shift + wheel goes sideways")
struct ShiftSidewaysTests {
    @Test func shiftTurnsAVerticalNotchSideways() {
        #expect(SmoothAnimator.notches(vertical: -1, horizontal: 0, shift: true) == (0, -1))
        #expect(SmoothAnimator.notches(vertical: 1, horizontal: 0, shift: true) == (0, 1))
    }

    @Test func withoutShiftNothingMoves() {
        #expect(SmoothAnimator.notches(vertical: 1, horizontal: 0, shift: false) == (1, 0))
        #expect(SmoothAnimator.notches(vertical: 0, horizontal: -1, shift: false) == (0, -1))
    }

    @Test func aRealSidewaysNotchStaysSideways() {
        // A tilt wheel already sends horizontal: Shift doesn't move anything.
        #expect(SmoothAnimator.notches(vertical: 0, horizontal: 1, shift: true) == (0, 1))
        #expect(SmoothAnimator.notches(vertical: 1, horizontal: 1, shift: true) == (1, 1))
    }
}
