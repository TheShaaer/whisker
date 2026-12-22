import AppKit
import WhiskerCore

/// Plays wheel movement and drag inertia as a stream of per-frame events. Lives on the engine thread.
final class Scroller {
    enum Sink: Equatable {
        case scroll(horizontal: Bool)
        case zoom
        /// Pinch between the desktop and the app launcher.
        case desktop
        /// Inertia after a two-finger drag.
        case inertia
    }

    var requestFrames: ((Bool) -> Void)?

    private var sink = Sink.scroll(horizontal: false)
    private var x = GlideAnimator()
    private var y = GlideAnimator()
    private var roundX = PixelRounder()
    private var roundY = PixelRounder()
    private var phased = false
    private var gestureOpen = false
    private var momentumOpen = false
    private var progress = 0.0
    private var lastInput = 0.0
    private var lastFrame: Double?
    private var flags: CGEventFlags = []
    private var location: CGPoint?

    /// Without new ticks for this long, the "fingers" count as lifted and momentum takes over.
    private let liftDelay = 0.09

    func add(_ distance: Double, to newSink: Sink, smoothness: Smoothness, flags: CGEventFlags, time: Double) {
        if newSink != sink || momentumOpen { finish() }
        if x.isIdle, y.isIdle, !gestureOpen {
            x = GlideAnimator(smoothness)
            y = GlideAnimator(smoothness)
            phased = smoothness == .high
        }
        sink = newSink
        self.flags = flags
        location = nil
        lastInput = time
        if sink == .scroll(horizontal: true) { x.add(distance) } else { y.add(distance) }
        requestFrames?(true)
    }

    /// Starts the glide after a two-finger drag was released.
    func glide(velocity: (dx: Double, dy: Double), at location: CGPoint, time: Double) {
        finish()
        let duration = 0.32
        guard hypot(velocity.dx, velocity.dy) > 60 else { return }
        sink = .inertia
        self.location = location
        flags = []
        x = GlideAnimator(ramp: 0.001, glide: duration)
        y = x
        x.add(velocity.dx * duration)
        y.add(velocity.dy * duration)
        requestFrames?(true)
    }

    /// One display refresh.
    func frame(time: Double) {
        let dt = min(max(time - (lastFrame ?? time - 1 / 60), 0.001), 0.05)
        lastFrame = time
        let dx = x.step(dt), dy = y.step(dt)
        let idle = x.isIdle && y.isIdle

        switch sink {
        case .scroll:
            postScroll(roundX.round(dx), roundY.round(dy), lifted: time - lastInput > liftDelay)
            if idle, !phased || time - lastInput > liftDelay { finish() }
        case .inertia:
            let px = roundX.round(dx), py = roundY.round(dy)
            if px != 0 || py != 0 {
                post(GestureEvents.scroll(dx: px, dy: py, momentum: momentumOpen ? .changed : .began))
                momentumOpen = true
            }
            if idle { finish() }
        case .zoom:
            if dy != 0 {
                post(GestureEvents.magnify(dy / 500, phase: gestureOpen ? .changed : .began))
                gestureOpen = true
            }
            // Keep the gesture open between ticks so apps don't snap back mid-zoom.
            if idle, time - lastInput > 0.25 { finish() }
        case .desktop:
            if dy != 0 {
                progress += dy / 400
                GestureEvents.dockSwipe(.pinch, progress: progress, phase: gestureOpen ? .changed : .began)
                    .forEach { GestureEvents.post($0) }
                gestureOpen = true
            }
            // Stays open until the button is released.
            if idle, !gestureOpen { finish() }
        }
    }

    /// Ends whatever is running and closes its gesture properly.
    func finish() {
        switch sink {
        case .scroll, .inertia:
            if gestureOpen { post(GestureEvents.scroll(dx: 0, dy: 0, phase: .ended, flags: flags)) }
            if momentumOpen { post(GestureEvents.scroll(dx: 0, dy: 0, momentum: .ended, flags: flags)) }
        case .zoom:
            if gestureOpen { post(GestureEvents.magnify(0, phase: .ended)) }
        case .desktop:
            if gestureOpen {
                progress += y.remaining / 400
                GestureEvents.dockSwipe(.pinch, progress: progress, velocity: progress * 4, phase: .ended)
                    .forEach { GestureEvents.post($0) }
            }
        }
        gestureOpen = false
        momentumOpen = false
        progress = 0
        x.stop()
        y.stop()
        roundX = PixelRounder()
        roundY = PixelRounder()
        lastFrame = nil
        requestFrames?(false)
    }

    private func postScroll(_ dx: Int, _ dy: Int, lifted: Bool) {
        guard phased else {
            if dx != 0 || dy != 0 { post(GestureEvents.scroll(dx: dx, dy: dy, flags: flags)) }
            return
        }
        if lifted, gestureOpen {
            post(GestureEvents.scroll(dx: 0, dy: 0, phase: .ended, flags: flags))
            gestureOpen = false
            post(GestureEvents.scroll(dx: dx, dy: dy, momentum: .began, flags: flags))
            momentumOpen = true
        } else if dx != 0 || dy != 0 {
            if momentumOpen {
                post(GestureEvents.scroll(dx: dx, dy: dy, momentum: .changed, flags: flags))
            } else {
                post(GestureEvents.scroll(dx: dx, dy: dy, phase: gestureOpen ? .changed : .began, flags: flags))
                gestureOpen = true
            }
        }
    }

    private func post(_ event: CGEvent?) { event.map { GestureEvents.post($0, at: location) } }
}

/// Display-synced callbacks on the engine thread, following the display the pointer is on.
final class FrameClock: NSObject {
    private var links: [CGDirectDisplayID: CADisplayLink] = [:]
    private weak var engine: EngineThread?
    private let onFrame: (Double) -> Void
    private var running = false

    init(engine: EngineThread, onFrame: @escaping (Double) -> Void) {
        self.engine = engine
        self.onFrame = onFrame
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(rebuild),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        rebuild()
    }

    @objc private func rebuild() { // main thread
        var fresh: [CGDirectDisplayID: CADisplayLink] = [:]
        for screen in NSScreen.screens {
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { continue }
            let link = screen.displayLink(target: self, selector: #selector(tick))
            link.isPaused = true
            fresh[id] = link
        }
        engine?.async { [self] in
            links.values.forEach { $0.invalidate() }
            links = fresh
            links.values.forEach { $0.add(to: .current, forMode: .common) }
            if running { setRunning(true) }
        }
    }

    func setRunning(_ run: Bool) {
        running = run
        var display: CGDirectDisplayID = 0, count: UInt32 = 0
        if run, let location = CGEvent(source: nil)?.location {
            CGGetDisplaysWithPoint(location, 1, &display, &count)
        }
        let active = links[display] ?? links.values.first
        for link in links.values { link.isPaused = !(run && link === active) }
    }

    @objc private func tick(_ link: CADisplayLink) { onFrame(ProcessInfo.processInfo.systemUptime) }
}

/// A run loop of its own, so a busy window never delays the mouse.
final class EngineThread: Thread {
    private var runLoop: CFRunLoop!
    private let ready = DispatchSemaphore(value: 0)

    override init() {
        super.init()
        name = "Whisker engine"
        qualityOfService = .userInteractive
        start()
        ready.wait()
    }
    override func main() {
        runLoop = CFRunLoopGetCurrent()
        // Keeps the run loop alive while there is no event tap.
        RunLoop.current.add(Port(), forMode: .common)
        ready.signal()
        while true { CFRunLoopRun() }
    }
    func async(_ work: @escaping () -> Void) {
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue, work)
        CFRunLoopWakeUp(runLoop)
    }
}
