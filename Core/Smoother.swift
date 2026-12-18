import Foundation

/// The user's smooth-scrolling settings, as the tap thread needs them (decisions 3A-a, 3B-a).
struct SmoothSettings: Equatable, Sendable {
    /// How far one notch scrolls, in pixels (the "step").
    var step: Double
    /// How long one notch's glide takes to (nearly) finish, in seconds (the "speed").
    var duration: Double

    /// The Standard preset and the defaults: Grimm's own tuned settings (2026-12-16, speed 2026-12-18).
    static let standard = SmoothSettings(step: 60, duration: 0.17)
}

/// The smooth-scrolling engine: notches in, pixels and phase labels out, one display frame at a time.
///
/// Pure: no clock, no events, no threads. The caller (SmoothAnimator) passes the time in and
/// posts what comes out, so every rule here is unit-tested.
///
/// The model (decided 2026-12-15, docs/decisions.md 3A–3C, 3a):
/// - Each notch adds one step to what's left to scroll on its axis, times how many notches macOS
///   says it's worth: a slow notch is exactly one step; on a fast spin macOS's own wheel
///   acceleration makes it worth more (3C-d, 2026-12-16; SmoothAnimator reads that number).
/// - The glide finishes about `duration` after the last notch, with a soft start (3G-b): the
///   scroll speeds up over the first frames and eases out, and notches in a row flow into each
///   other. (3b's ease-out, whose first frame moved most, felt steppy.)
/// - A notch against the glide's direction cancels what's left first: no tug of war.
/// - Labels (3a): while notches keep coming it's a gesture (scroll phase began, changed…); once
///   they stop, the gesture ends and the rest is momentum (begin, continue…, end), like a trackpad
///   flick. A notch during momentum ends it and starts a new gesture.
struct Smoother {
    /// One scroll event to post. Pixels per axis (whole pixels; fractions are carried over).
    struct Output: Equatable {
        var vertical: Int32 = 0
        var horizontal: Int32 = 0
        var scroll: ScrollPhase = .none
        var momentum: MomentumPhase = .none
    }

    /// The values a trackpad puts in the scroll phase field (Phase 0, docs/decisions.md).
    enum ScrollPhase: Int64 { case none = 0, began = 1, changed = 2, ended = 4 }
    /// The values a trackpad puts in the momentum phase field.
    enum MomentumPhase: Int64 { case none = 0, begin = 1, `continue` = 2, end = 3 }

    /// Fixed tuning, not user settings. Tuned by feel in 3b.
    struct Tuning {
        /// The gesture ends this long after the last notch; the rest of the glide is momentum.
        var gestureWindow: Double = 0.06
        /// Below this much left on every axis, the glide is finished.
        var finishBelow: Double = 0.5
    }

    private enum Stage { case idle, gesture, momentum }

    private struct Axis {
        var remaining = 0.0   // pixels still to scroll (signed)
        var carry = 0.0       // fraction of a pixel not yet posted
        var velocity = 0.0    // pixels per second toward the target

        /// Soft start (3G-b, Grimm 2026-12-16): a critically damped spring pulls the scroll toward
        /// its target. From rest it speeds up over the first frames instead of jumping, and a new
        /// notch moves the target while the speed carries on, so notches in a row flow together.
        /// Solved exactly for the frame's `dt`, so an uneven frame can't make it wobble. Never
        /// overshoots: the speed stays below `omega × remaining`, and adding a notch keeps it so.
        mutating func spring(dt: Double, omega: Double) -> Int32 {
            let decay = exp(-omega * dt)
            let r0 = remaining, v0 = velocity
            var r = (r0 + (omega * r0 - v0) * dt) * decay
            velocity = (v0 - omega * dt * (v0 - omega * r0)) * decay
            if r0 != 0, (r > 0) != (r0 > 0) { r = 0; velocity = 0 }   // guard: never past the target
            remaining = r
            return wholePixels(r0 - r)
        }

        /// Everything left, at once (the glide's last event).
        mutating func takeRest() -> Int32 {
            let rest = remaining
            remaining = 0
            let whole = wholePixels(rest)
            let rounded = carry.rounded()   // last fraction: round instead of dropping it
            carry = 0
            return whole + Int32(rounded)
        }

        mutating func clear() { remaining = 0; carry = 0; velocity = 0 }

        private mutating func wholePixels(_ amount: Double) -> Int32 {
            let total = amount + carry
            let whole = total.rounded(.towardZero)
            carry = total - whole
            return Int32(whole)
        }
    }

    var tuning = Tuning()
    private var vertical = Axis()
    private var horizontal = Axis()
    private var stage = Stage.idle
    private var settings = SmoothSettings.standard
    /// The last notch on either axis: the gesture stays open while notches keep coming.
    private var lastNotch = -Double.infinity

    /// Nothing left to scroll and no gesture open: the display link can sleep.
    var isIdle: Bool { stage == .idle && vertical.remaining == 0 && horizontal.remaining == 0 }

    /// A wheel event: `notches` is signed (already reversed if reverse is on), 1 for a slow notch,
    /// more on a fast spin (macOS's acceleration). `time` in seconds on any steady clock.
    mutating func notch(vertical isVertical: Bool, notches: Double, at time: Double, settings: SmoothSettings) {
        self.settings = settings
        lastNotch = time
        let step = settings.step
        modify(isVertical) { axis in
            if axis.remaining != 0, (axis.remaining > 0) != (notches > 0) {
                axis.clear()   // turning back: drop what's left of the old direction
            }
            axis.remaining += notches * step
        }
    }

    /// One display frame, `dt` seconds after the last one, at `time` (same clock as `notch`).
    /// Calls `emit` for each event to post, in order (0–3 per frame). Allocation-free.
    mutating func frame(dt: Double, at time: Double, emit: (Output) -> Void) {
        guard !isIdle else { return }

        let notchesComing = time - lastNotch < tuning.gestureWindow
        // 98 % of a notch from rest by `duration`: (1 + ωt)·e^(−ωt) = 0.02 at ωt ≈ 5.8.
        let omega = 5.8 / max(settings.duration, 0.001)
        var out = Output(vertical: vertical.spring(dt: dt, omega: omega),
                         horizontal: horizontal.spring(dt: dt, omega: omega))
        let finishing = abs(vertical.remaining) < tuning.finishBelow && abs(horizontal.remaining) < tuning.finishBelow
        if finishing {
            out.vertical += vertical.takeRest()
            out.horizontal += horizontal.takeRest()
        }

        // Label this frame's pixels.
        if notchesComing || stage == .idle {
            if stage == .momentum { emit(Output(momentum: .end)) }   // a notch caught the coast
            out.scroll = stage == .gesture ? .changed : .began
            stage = .gesture
        } else {
            if stage == .gesture { emit(Output(scroll: .ended)); stage = .momentum; out.momentum = .begin }
            else { out.momentum = .continue }
        }
        emit(out)

        if finishing { close(emit: emit) }
    }

    /// Ends the glide now, dropping what's left: closes the open gesture or momentum so no app is
    /// left mid-scroll (tap removed, sleep, quit).
    mutating func stop(emit: (Output) -> Void) {
        vertical.clear()
        horizontal.clear()
        close(emit: emit)
    }

    // MARK: - Private

    private mutating func close(emit: (Output) -> Void) {
        switch stage {
        case .gesture: emit(Output(scroll: .ended))
        case .momentum: emit(Output(momentum: .end))
        case .idle: break
        }
        stage = .idle
        vertical.clear()
        horizontal.clear()
    }

    private mutating func modify(_ isVertical: Bool, _ change: (inout Axis) -> Void) {
        if isVertical { change(&vertical) } else { change(&horizontal) }
    }
}
