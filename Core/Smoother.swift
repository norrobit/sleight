import Foundation

/// The user's smooth-scrolling settings, as the tap thread needs them (decisions 3A-a, 3B-a).
struct SmoothSettings: Equatable, Sendable {
    /// How far one notch scrolls, in pixels (the "step").
    var step: Double
    /// How long one notch's glide takes to (nearly) finish, in seconds (the "speed").
    var duration: Double

    static let standard = SmoothSettings(step: 120, duration: 0.2)
}

/// The smooth-scrolling engine: notches in, pixels and phase labels out, one display frame at a time.
///
/// Pure: no clock, no events, no threads. The caller (SmoothAnimator) passes the time in and
/// posts what comes out, so every rule here is unit-tested.
///
/// The model (decided 2026-12-15, docs/decisions.md 3A–3C, 3a):
/// - Each notch adds one step to what's left to scroll on its axis. macOS's own wheel acceleration
///   is ignored (only the notch's direction counts), so a slow notch is always exactly one step.
/// - Each frame scrolls a share of what's left, so the glide eases out and finishes in about
///   `duration` (exponential ease, `duration` = 4 time constants ≈ 98 % done).
/// - Notches that come quickly count for a little more (fast-spin boost, 3C-b), capped.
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
        /// A notch within this long of the previous one counts as part of a fast spin.
        var fastGap: Double = 0.06
        /// Each further fast notch in a row adds this much to the multiplier…
        var boostPerNotch: Double = 0.15
        /// …up to this. A slow notch is always × 1.
        var maxBoost: Double = 4
        /// The gesture ends this long after the last notch; the rest of the glide is momentum.
        var gestureWindow: Double = 0.06
        /// Below this much left on every axis, the glide is finished.
        var finishBelow: Double = 0.5
    }

    private enum Stage { case idle, gesture, momentum }

    private struct Axis {
        var remaining = 0.0   // pixels still to scroll (signed)
        var carry = 0.0       // fraction of a pixel not yet posted
        // Fast-spin bookkeeping, per axis so a notch on the other axis doesn't count.
        var lastNotch = -Double.infinity
        var lastDirection = 0.0
        var fastRun = 0

        /// Takes this frame's share and returns the whole pixels to post now.
        mutating func take(_ fraction: Double) -> Int32 {
            let share = remaining * fraction
            remaining -= share
            return wholePixels(share)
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

        mutating func clear() { remaining = 0; carry = 0 }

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

    /// A wheel notch. `direction` is +1 or −1 (already reversed if reverse is on);
    /// `time` in seconds on any steady clock.
    mutating func notch(vertical isVertical: Bool, direction: Double, at time: Double, settings: SmoothSettings) {
        self.settings = settings

        lastNotch = time
        let step = settings.step
        let fast = tuning
        modify(isVertical) { axis in
            // Fast-spin boost: count notches that come quickly one after another, the same way.
            let turnedBack = axis.lastDirection != 0 && (axis.lastDirection > 0) != (direction > 0)
            axis.fastRun = !turnedBack && time - axis.lastNotch < fast.fastGap ? axis.fastRun + 1 : 0
            axis.lastNotch = time
            axis.lastDirection = direction
            let boost = min(1 + Double(axis.fastRun) * fast.boostPerNotch, fast.maxBoost)

            if axis.remaining != 0, (axis.remaining > 0) != (direction > 0) {
                axis.clear()   // turning back: drop what's left of the old direction
            }
            axis.remaining += direction * step * boost
        }
    }

    /// One display frame, `dt` seconds after the last one, at `time` (same clock as `notch`).
    /// Calls `emit` for each event to post, in order (0–3 per frame). Allocation-free.
    mutating func frame(dt: Double, at time: Double, emit: (Output) -> Void) {
        guard !isIdle else { return }

        let notchesComing = time - lastNotch < tuning.gestureWindow
        let tau = max(settings.duration / 4, 0.001)
        let fraction = 1 - exp(-dt / tau)

        var out = Output(vertical: vertical.take(fraction), horizontal: horizontal.take(fraction))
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
