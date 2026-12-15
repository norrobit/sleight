import Testing

@Suite("Smooth-scrolling sliders and presets (3D-d)")
struct SmoothScaleTests {
    @Test func tenMarksEach() {
        #expect(SmoothScale.steps.count == 10)
        #expect(SmoothScale.durationsMs.count == 10)
    }

    @Test func stepGrowsAndSpeedGetsFaster() {
        #expect(SmoothScale.steps == SmoothScale.steps.sorted())
        #expect(SmoothScale.durationsMs == SmoothScale.durationsMs.sorted(by: >))   // fast = short glide
    }

    @Test func defaultsAreStandard() {
        let smooth = SleightConfig.Smooth()
        #expect(SmoothScale.preset(step: smooth.step, durationMs: smooth.durationMs) == .standard)
    }

    @Test func everyPresetIsFoundFromItsValues() {
        for preset in SmoothScale.Preset.allCases {
            #expect(SmoothScale.preset(step: preset.step, durationMs: preset.durationMs) == preset)
        }
    }

    @Test func otherValuesAreCustom() {
        #expect(SmoothScale.preset(step: 120, durationMs: 140) == nil)
        #expect(SmoothScale.preset(step: 125, durationMs: 200) == nil)   // a hand edit between marks
    }

    @Test func presetsDiffer() {
        let pairs = SmoothScale.Preset.allCases.map { "\($0.step)/\($0.durationMs)" }
        #expect(Set(pairs).count == pairs.count)
    }

    @Test func positionIsTheNearestMark() {
        #expect(SmoothScale.position(of: 120, in: SmoothScale.steps) == 4)
        #expect(SmoothScale.position(of: 125, in: SmoothScale.steps) == 4)
        #expect(SmoothScale.position(of: 1000, in: SmoothScale.steps) == 9)
        #expect(SmoothScale.position(of: 0, in: SmoothScale.steps) == 0)
        #expect(SmoothScale.position(of: 90, in: SmoothScale.durationsMs) == 9)
    }

    @Test func everyMarkIsInsideTheGuardRails() {
        #expect(SmoothScale.steps.allSatisfy(SleightConfig.Smooth.stepRange.contains))
        #expect(SmoothScale.durationsMs.allSatisfy(SleightConfig.Smooth.durationRange.contains))
    }
}
