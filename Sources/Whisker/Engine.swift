import AppKit
import WhiskerCore

/// Listens to the mouse and turns its input into gestures and actions.
///
/// Everything except `init` and the public setters runs on `thread`.
final class Engine {
    private let thread = EngineThread()
    private let recognizer = ButtonRecognizer()
    private let recorder = ButtonRecognizer()
    private let scroller = Scroller()
    private var clock: FrameClock!
    private var analyzer = WheelAnalyzer()
    private var drag: Drag?
    private var tap: CFMachPort?
    private var timer: CFRunLoopTimer?

    private var active = ActiveBehavior(shared: nil)
    private var senders = SenderLookup()
    private var mouse: String?
    private var scroll: ScrollSettings?
    private var autoScroll: (origin: CGPoint, state: AutoScroll, timer: CFRunLoopTimer, last: Double)?
    /// Listens to more events for as long as something needs them: clicks that end Auto Scroll, or movement with an extra button held.
    private var extraTap: CFMachPort?
    private var swallowedButtons: Set<Int64> = []
    private var extraButtons: Set<Int> = []
    private var lockPointer = false
    private var onRecord: ((Trigger) -> Void)?

    private struct Drag {
        let effect: DragEffect
        let origin: CGPoint
        var axis: GestureEvents.SwipeAxis = .horizontal
        var progress = 0.0
        var velocity = VelocityTracker()
    }

    /// Called on the main queue.
    var onMouse: ((String) -> Void)?
    var onAutoScroll: ((CGPoint?) -> Void)?

    init() {
        recorder.recordsEverything = true
        clock = FrameClock(engine: thread) { [weak self] in self?.scroller.frame(time: $0) }
        scroller.requestFrames = { [weak self] in self?.clock.setRunning($0) }
    }

    // MARK: Control (any thread)

    func apply(_ active: ActiveBehavior, lockPointer: Bool) {
        thread.async { [self] in
            if active != self.active { endAutoScroll() }
            self.active = active
            self.lockPointer = lockPointer
            use(active.behavior(for: mouse))
        }
    }

    /// A button macOS doesn't know about went down or up.
    func extra(_ button: Int, down: Bool) {
        thread.async { [self] in
            guard tap != nil else { return }
            if down { extraButtons.insert(button) } else { extraButtons.remove(button) }
            updateExtraTap()
            _ = press(button, down: down, modifiers: Modifiers(CGEventSource.flagsState(.combinedSessionState)), time: ProcessInfo.processInfo.systemUptime)
        }
    }

    /// `nil` means every event passes through untouched.
    private func use(_ behavior: Behavior?) {
        if recognizer.mappings != behavior?.mappings ?? [] {
            handle(recognizer.reset())
            recognizer.mappings = behavior?.mappings ?? []
        }
        if scroll != behavior?.scroll {
            scroller.finish()
            scroll = behavior?.scroll
        }
    }

    /// While set, button gestures are reported here instead of being performed.
    func record(_ handler: ((Trigger) -> Void)?) {
        thread.async { [self] in
            if onRecord == nil, handler != nil { handle(recognizer.reset()) }
            if handler == nil { _ = recorder.reset() }
            onRecord = handler
        }
    }

    /// Starts listening. Reports whether macOS allowed it.
    func start(_ completion: @escaping (Bool) -> Void) {
        thread.async { [self] in
            // Enabling a tap that macOS has invalidated crashes on macOS 27.3, so look before touching it.
            if let tap, !CFMachPortIsValid(tap) { self.tap = nil }
            if let tap, !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) }
            let ok = tap != nil || installTap()
            DispatchQueue.main.async { completion(ok) }
        }
    }

    /// An active tap without permission can block input, so it has to go as soon as access is revoked.
    func stop() {
        thread.async { [self] in
            handle(recognizer.reset())
            scroller.finish()
            endAutoScroll()
            extraButtons = []
            swallowedButtons = []
            updateExtraTap()
            remove(tap)
            tap = nil
        }
    }

    private func installTap() -> Bool {
        tap = makeTap([.otherMouseDown, .otherMouseUp, .otherMouseDragged, .scrollWheel])
        return tap != nil
    }

    private func remove(_ tap: CFMachPort?) {
        guard let tap, CFMachPortIsValid(tap) else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFMachPortInvalidate(tap)
    }

    private func updateExtraTap() {
        let needed = autoScroll != nil || !swallowedButtons.isEmpty || !extraButtons.isEmpty
        if needed, extraTap == nil {
            extraTap = makeTap([.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .mouseMoved, .leftMouseDragged, .rightMouseDragged])
        } else if !needed {
            remove(extraTap)
            extraTap = nil
        }
    }

    private func makeTap(_ types: [CGEventType]) -> CFMachPort? {
        let mask = types.reduce(CGEventMask(0)) { $0 | 1 << $1.rawValue }
        guard let port = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: { _, type, event, context in
            Unmanaged<Engine>.fromOpaque(context!).takeUnretainedValue().process(type, event)
                ? Unmanaged.passUnretained(event) : nil
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return nil }
        CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return port
    }

    // MARK: Events

    /// Returns whether the event should continue to the app.
    private func process(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let time = ProcessInfo.processInfo.systemUptime
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            handle(recognizer.reset())
            endAutoScroll()
            for port in [tap, extraTap] { if let port, CFMachPortIsValid(port) { CGEvent.tapEnable(tap: port, enable: true) } }
            return true
        case _ where event.getIntegerValueField(.eventSourceUserData) == GestureEvents.tag:
            return true
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .rightMouseUp, .otherMouseUp:
            let number = event.getIntegerValueField(.mouseEventButtonNumber)
            let down = [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(type)
            if down, autoScroll != nil { // any click ends it, and does nothing else
                swallowedButtons.insert(number)
                endAutoScroll()
                return false
            }
            if !down, swallowedButtons.remove(number) != nil { updateExtraTap(); return false }
            guard number > 1 else { return true }
            follow(event)
            return !press(Int(number) + 1, down: down, modifiers: Modifiers(event.flags), time: time)
        case .otherMouseDragged, .mouseMoved, .leftMouseDragged, .rightMouseDragged:
            guard type == .otherMouseDragged || !extraButtons.isEmpty else { return true }
            let active = onRecord == nil ? recognizer : recorder
            let result = active.moved(dx: event.getDoubleValueField(.mouseEventDeltaX),
                                      dy: event.getDoubleValueField(.mouseEventDeltaY), time: time)
            handle(result.outputs)
            schedulePoll()
            if result.motion == .asMove, type == .otherMouseDragged { event.type = .mouseMoved }
            return result.motion != .consume
        case .scrollWheel:
            return processWheel(event, time: time)
        default:
            return true
        }
    }

    /// Returns whether the button is ours.
    private func press(_ button: Int, down: Bool, modifiers: Modifiers, time: Double) -> Bool {
        let active = onRecord == nil ? recognizer : recorder
        let result = down ? active.down(button, modifiers: modifiers, time: time) : active.up(button, time: time)
        handle(result.outputs)
        schedulePoll()
        // A button that was pressed before recording started still belongs to the normal recognizer.
        if !result.consume, onRecord != nil, !down {
            let late = recognizer.up(button, time: time)
            handle(late.outputs)
            return late.consume
        }
        return result.consume
    }

    /// Switches to the settings of the mouse in use.
    private func follow(_ event: CGEvent) {
        guard let sender = senders.mouse(for: event), sender != mouse else { return }
        mouse = sender
        use(active.behavior(for: sender))
        DispatchQueue.main.async { self.onMouse?(sender) }
    }

    // MARK: Auto Scroll

    private func toggleAutoScroll() {
        guard autoScroll == nil else { return endAutoScroll() }
        scroller.finish()
        let origin = CGEvent(source: nil)?.location ?? .zero
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent(), 1 / 90, 0, 0) { [weak self] _ in self?.stepAutoScroll() }!
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, .commonModes)
        autoScroll = (origin, AutoScroll(), timer, ProcessInfo.processInfo.systemUptime)
        updateExtraTap()
        DispatchQueue.main.async { self.onAutoScroll?(origin) }
    }

    private func stepAutoScroll() {
        guard var current = autoScroll, let pointer = CGEvent(source: nil)?.location else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let step = current.state.step(dx: pointer.x - current.origin.x, dy: pointer.y - current.origin.y, seconds: min(now - current.last, 0.05))
        current.last = now
        autoScroll = current
        if step.dx != 0 || step.dy != 0 { GestureEvents.scroll(dx: step.dx, dy: step.dy).map { GestureEvents.post($0) } } // giving it a location would move the pointer there
    }

    private func endAutoScroll() {
        guard let current = autoScroll else { return }
        CFRunLoopTimerInvalidate(current.timer)
        autoScroll = nil
        updateExtraTap()
        DispatchQueue.main.async { self.onAutoScroll?(nil) }
    }

    private func processWheel(_ event: CGEvent, time: Double) -> Bool {
        // Trackpads and the Magic Mouse send continuous events; those are already good.
        guard event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0 else { return true }
        if autoScroll != nil { endAutoScroll(); return false }
        follow(event)

        if onRecord != nil {
            guard let trigger = recorder.scrolled(time: time).mapping?.trigger else { return true }
            report(trigger)
            return false
        }
        guard let settings = scroll else { return true }

        let result = recognizer.scrolled(time: time)
        handle(result.outputs)
        schedulePoll()
        var effect: ScrollEffect?
        if case .scroll(let mapped)? = result.mapping?.effect { effect = mapped }
        let keyEffect = effect == nil ? settings.effect(for: Modifiers(event.flags)) : nil
        effect = effect ?? keyEffect
        if effect == nil, settings.isNative { return true }

        let vertical = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
        let sideways = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2)
        let isSideways = vertical == 0
        let native = isSideways ? sideways : vertical
        guard native != 0 else { return true }

        if effect == nil, settings.smoothness == .off, settings.speed == .system, !settings.precise {
            flip(event, vertical: settings.reversed, sideways: settings.reversedSideways)
            return true
        }

        let direction = native > 0 ? 1 : -1
        let analyzed = analyzer.tick(time: time, direction: direction, speed: settings.speed, precise: settings.precise)
        var distance = settings.speed == .system && !settings.precise ? abs(native) : analyzed
        if effect == .precise { distance = min(distance, 30) * 0.3 }
        if effect == .fast { distance *= 5 }

        switch effect {
        case .zoom, .desktop:
            // Turning the wheel away from you zooms in, whatever the scroll direction is.
            let inverted = event.getIntegerValueField(CGEventField(rawValue: 137)!) != 0
            let physical = Double(inverted ? -direction : direction)
            scroller.add(distance * physical, to: effect == .zoom ? .zoom : .desktop,
                         smoothness: .regular, flags: [], time: time)
        default:
            let signed = distance * Double((isSideways ? settings.reversedSideways : settings.reversed) ? -direction : direction)
            let horizontal = isSideways || effect == .horizontal
            // The app must not see the key that only selected the effect.
            var flags = event.flags
            if keyEffect != nil { flags.subtract([.maskShift, .maskControl, .maskAlternate, .maskCommand]) }
            if settings.smoothness == .off {
                let pixels = Int(signed.rounded())
                GestureEvents.scroll(dx: horizontal ? pixels : 0, dy: horizontal ? 0 : pixels, flags: flags)
                    .map { GestureEvents.post($0) }
            } else {
                scroller.add(signed, to: .scroll(horizontal: horizontal), smoothness: settings.smoothness,
                             flags: flags, time: time)
            }
        }
        return false
    }

    /// Reverses a native wheel event in place.
    private func flip(_ event: CGEvent, vertical: Bool, sideways: Bool) {
        let line: [CGEventField] = [.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2]
        let point: [CGEventField] = [.scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2]
        let fixed: [CGEventField] = [.scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2]
        // Writing the line delta overwrites the others, so read everything first.
        let lines = line.map(event.getIntegerValueField)
        let points = point.map(event.getDoubleValueField)
        let fixeds = fixed.map(event.getDoubleValueField)
        for (i, sign) in [vertical ? -1.0 : 1, sideways ? -1.0 : 1].enumerated() {
            event.setIntegerValueField(line[i], value: lines[i] * Int64(sign))
            event.setDoubleValueField(point[i], value: points[i] * sign)
            event.setDoubleValueField(fixed[i], value: fixeds[i] * sign)
        }
    }

    // MARK: Results

    private func handle(_ outputs: [ButtonRecognizer.Output]) {
        for output in outputs {
            if onRecord != nil {
                switch output {
                case .perform(let mapping), .beginDrag(let mapping, _, _): report(mapping.trigger)
                default: break
                }
                continue
            }
            switch output {
            case .perform(let mapping):
                if mapping.effect == .action(.system(.autoScroll)) { toggleAutoScroll() } else if case .action(let action) = mapping.effect { SystemActions.perform(action) }
            case .nativeClick(let button): SystemActions.click(button: button)
            case .beginDrag(let mapping, let dx, let dy):
                if case .drag(let effect) = mapping.effect { beginDrag(effect, dx: dx, dy: dy) }
            case .drag(let dx, let dy): continueDrag(dx: dx, dy: dy)
            case .endDrag: endDrag()
            case .endScroll: scroller.finish()
            }
        }
    }

    private func report(_ trigger: Trigger) {
        guard let handler = onRecord else { return }
        DispatchQueue.main.async { handler(trigger) }
    }

    private func schedulePoll() {
        let active = onRecord == nil ? recognizer : recorder
        if let timer { CFRunLoopTimerInvalidate(timer) }
        timer = nil
        guard let deadline = active.nextDeadline else { return }
        let wait = max(deadline - ProcessInfo.processInfo.systemUptime, 0) + 0.001
        timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + wait, 0, 0, 0) { [weak self] _ in
            guard let self else { return }
            handle((onRecord == nil ? recognizer : recorder).poll(time: ProcessInfo.processInfo.systemUptime))
            schedulePoll()
        }
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, .commonModes)
    }

    // MARK: Drag gestures

    private func beginDrag(_ effect: DragEffect, dx: Double, dy: Double) {
        scroller.finish()
        var drag = Drag(effect: effect, origin: CGEvent(source: nil)?.location ?? .zero)
        if effect == .spaces {
            drag.axis = abs(dx) > abs(dy) ? .horizontal : .vertical
            if drag.axis == .vertical, !PrivateAPI.exposeSwipeEnabled {
                // The Dock ignores swipes to and from App Exposé, so toggle it ourselves.
                let open = PrivateAPI.overlays()
                if open == PrivateAPI.exposeOverlay || (dy > 0 && open.isEmpty) {
                    return SystemActions.perform(.system(.appExpose))
                }
            }
        }
        self.drag = drag
        move(dx: dx, dy: dy, first: true)
    }

    private func continueDrag(dx: Double, dy: Double) { move(dx: dx, dy: dy, first: false) }

    private func move(dx: Double, dy: Double, first: Bool) {
        guard var drag else { return }
        drag.velocity.add(dx: dx, dy: dy, time: ProcessInfo.processInfo.systemUptime)
        switch drag.effect {
        case .scroll:
            postScroll(dx: Int(dx), dy: Int(dy), phase: first ? .began : .changed, at: drag.origin)
        case .spaces:
            drag.progress += Self.progress(dx: dx, dy: dy, axis: drag.axis)
            GestureEvents.dockSwipe(drag.axis, progress: drag.progress, phase: first ? .began : .changed)
                .forEach { GestureEvents.post($0) }
        }
        self.drag = drag
        if lockPointer {
            CGWarpMouseCursorPosition(drag.origin)
            CGAssociateMouseAndMouseCursorPosition(1) // skips the pause that follows a warp
        }
    }

    private func endDrag() {
        guard let drag else { return }
        self.drag = nil
        let time = ProcessInfo.processInfo.systemUptime
        let velocity = drag.velocity.velocity(at: time)
        switch drag.effect {
        case .scroll:
            postScroll(dx: 0, dy: 0, phase: .ended, at: drag.origin)
            scroller.glide(velocity: velocity, at: drag.origin, time: time)
        case .spaces:
            let speed = Self.progress(dx: velocity.dx, dy: velocity.dy, axis: drag.axis)
            GestureEvents.dockSwipe(drag.axis, progress: drag.progress, velocity: speed, phase: .ended)
                .forEach { GestureEvents.post($0) }
        }
    }

    private func postScroll(dx: Int, dy: Int, phase: GestureEvents.Phase, at location: CGPoint) {
        GestureEvents.scroll(dx: dx, dy: dy, phase: phase).map { GestureEvents.post($0, at: location) }
        GestureEvents.scrollGesture(dx: dx, dy: dy, phase: phase).map { GestureEvents.post($0, at: location) }
    }

    /// Dragging right pulls the Space on the left into view; dragging up opens Mission Control.
    private static func progress(dx: Double, dy: Double, axis: GestureEvents.SwipeAxis) -> Double {
        axis == .horizontal ? -dx / 700 : -dy / 500
    }
}
