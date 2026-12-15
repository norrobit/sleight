import CoreGraphics
import Foundation

/// The event tap on scroll events, and the thread it runs on.
///
/// Why its own thread: if the tap ran on the main thread, any stall there (SwiftUI layout,
/// a slow menu) would delay every scroll and could make macOS switch the tap off for being slow.
/// On a dedicated thread the callback only competes with itself.
///
/// What the callback does is in `handle(_:_:)` and `ScrollRouter`. Hard rule 5: it stays minimal,
/// with no I/O and no allocation on the scroll path. The Smoother's glides play on this thread
/// too (`SmoothAnimator`), between scroll events.
final class ScrollTap: @unchecked Sendable {
    // @unchecked Sendable: `port` and `thread` are only touched while holding `lock`.

    enum EnsureResult: Equatable {
        case alreadyRunning
        /// The tap existed but was switched off (by macOS, or the debug menu); switched back on.
        case reenabled
        /// The tap was gone or its port had died (e.g. after sleep); built a new one.
        case created
        /// macOS refused to create the tap. Almost always: no Accessibility permission.
        case failed
    }

    private let settings: ScrollSettingsBox
    private let lock = NSLock()
    private var port: CFMachPort?
    private var thread: TapThread?

    #if DEBUG
    private let stallNextScroll = ScrollTapDebugFlag()
    #endif

    init(settings: ScrollSettingsBox) {
        self.settings = settings
    }

    // MARK: - Lifecycle (called from the main thread)

    /// Makes sure the tap exists and is switched on, repairing it if needed.
    func ensureRunning() -> EnsureResult {
        lock.withLock {
            if let port, CFMachPortIsValid(port) {
                if CGEvent.tapIsEnabled(tap: port) { return .alreadyRunning }
                CGEvent.tapEnable(tap: port, enable: true)
                return .reenabled
            }
            tearDownLocked()
            return createLocked() ? .created : .failed
        }
    }

    /// Removes the tap and ends its thread. Scrolls pass through untouched afterwards.
    func stop() {
        lock.withLock { tearDownLocked() }
    }

    /// Main thread: screens were added, removed or changed; the Smoother follows them.
    @MainActor
    func screensChanged() {
        lock.withLock { thread?.animator?.screensChanged() }
    }

    /// Any thread: ends a glide in progress (before sleep), closing its scroll labels.
    func endGlide() {
        lock.withLock { thread?.animator?.stopSoon() }
    }

    var isInstalled: Bool {
        lock.withLock { port.map(CFMachPortIsValid) ?? false }
    }

    // MARK: - Private: building and removing the tap (lock held)

    private func createLocked() -> Bool {
        let mask = CGEventMask(1) << CGEventType.scrollWheel.rawValue
        // Session level, head insert, modifying tap (PLAN §5.1).
        // The callback can't capture anything (it's a C function pointer), so it finds this
        // object through `userInfo`. Unretained is safe: the tap is always removed in
        // `tearDownLocked()` before this object could go away.
        guard let newPort = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let tap = Unmanaged<ScrollTap>.fromOpaque(userInfo).takeUnretainedValue()
                return tap.handle(type, event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(nil, newPort, 0)!
        let newThread = TapThread(source: source)
        newThread.name = "Sleight scroll tap"
        newThread.qualityOfService = .userInteractive
        newThread.start()
        newThread.waitUntilRunning()
        // Display links come from NSScreen, so they're made here on the main thread
        // (ensureRunning's caller, TapSupervisor, is main-actor) and handed to the tap thread.
        let animator = newThread.animator
        MainActor.assumeIsolated { animator?.screensChanged() }

        CGEvent.tapEnable(tap: newPort, enable: true)
        port = newPort
        thread = newThread
        return true
    }

    private func tearDownLocked() {
        if let port, CFMachPortIsValid(port) {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        thread?.stopRunLoop()
        port = nil
        thread = nil
    }

    // MARK: - The callback (tap thread)

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .scrollWheel:
            #if DEBUG
            if stallNextScroll.take() {
                // Debug menu only: block long enough that macOS disables the tap for timing out,
                // so the recovery below can be tested. Never in release builds.
                Thread.sleep(forTimeInterval: 3)
            }
            #endif
            // The Smoother belongs to this thread (see TapThread), so it's found through it.
            let smoother = (Thread.current as? TapThread)?.animator
            if ScrollRouter.route(event, settings: settings.current, smoother: smoother) == .smoothed {
                return nil   // swallowed: the Smoother posts it as a glide
            }

        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS switched the tap off. Switch it straight back on (hard rule 5).
            // This path is rare, so a log line here is fine.
            Log.tap.notice("Tap disabled by the system (\(type == .tapDisabledByTimeout ? "timeout" : "user input", privacy: .public)); re-enabling")
            lock.withLock {
                if let port { CGEvent.tapEnable(tap: port, enable: true) }
            }

        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }

    // MARK: - Debug helpers (Debug builds only, from the menu)

    #if DEBUG
    /// Destroys the tap's connection without telling anyone, as if it had died (e.g. during sleep).
    /// No "disabled" notice reaches the callback, so only the supervisor's periodic check can
    /// notice; it should rebuild the tap within 5 seconds.
    ///
    /// (A plain switch-off isn't a useful test: macOS answers it at once with a "disabled by user
    /// input" notice and the callback switches the tap straight back on. Seen 2026-12-15.)
    func debugKill() {
        lock.withLock {
            if let port { CFMachPortInvalidate(port) }
        }
    }

    /// The next scroll event blocks the tap for 3 s, so macOS times the tap out.
    func debugStallNextScroll() {
        stallNextScroll.set()
    }
    #endif
}

/// The thread that runs the tap's run loop, and the Smoother's display links (Phase 3).
/// Started once per tap, stopped when the tap is removed.
private final class TapThread: Thread, @unchecked Sendable {
    // @unchecked Sendable: `runLoop` and `animator` are written once, before `running` is
    // signalled, and only read after waiting on it (or on this thread).
    private let source: CFRunLoopSource
    private var runLoop: CFRunLoop?
    /// The Smoother's driver. Made on this thread, used on this thread.
    private(set) var animator: SmoothAnimator?
    private let running = DispatchSemaphore(value: 0)
    private let closed = DispatchSemaphore(value: 0)

    init(source: CFRunLoopSource) {
        self.source = source
    }

    override func main() {
        let loop = CFRunLoopGetCurrent()!
        CFRunLoopAddSource(loop, source, .commonModes)
        runLoop = loop
        animator = SmoothAnimator(runLoop: loop)
        running.signal()
        CFRunLoopRun()   // returns after stopRunLoop()
        // Still on this thread: close any glide so no app is left mid-scroll, drop the links.
        animator?.detach()
        closed.signal()
    }

    func waitUntilRunning() {
        running.wait()
    }

    /// Stops the run loop and waits (briefly) for the thread to close any glide, so quitting
    /// Sleight mid-glide still sends the closing scroll labels.
    func stopRunLoop() {
        guard let runLoop else { return }
        CFRunLoopStop(runLoop)
        _ = closed.wait(timeout: .now() + 0.5)
    }
}

#if DEBUG
/// A one-shot flag the debug menu sets and the tap thread takes.
private final class ScrollTapDebugFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    func take() -> Bool { lock.withLock { defer { value = false }; return value } }
}
#endif
