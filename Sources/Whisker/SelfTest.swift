import AppKit
import WhiskerCore

/// End-to-end check: injects raw mouse input the way a mouse would and records what an app and the Dock receive.
///
///     open Whisker.app --args --self-test /tmp/report.txt
///
/// Needs Accessibility access. Takes over the pointer for about 20 seconds.
final class SelfTest: NSObject {
    private let report: URL
    private let engine = Engine()
    private let mice = Mice()
    private let view = ProbeView()
    private var window: NSWindow!
    private var lines: [String] = []
    private var failures = 0
    private var interrupted = false
    private let source = CGEventSource(stateID: .hidSystemState)

    init(report: URL) { self.report = report }

    func run() {
        guard AXIsProcessTrusted() else {
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
            return finish("SKIPPED: no Accessibility access")
        }
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Whisker self test"
        window.contentView = view
        window.center()
        window.level = .floating
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        Thread.detachNewThread { [self] in
            Thread.sleep(forTimeInterval: 0.6)
            let ready = DispatchSemaphore(value: 0)
            engine.start { [self] ok in check("event tap", ok, ""); ready.signal() }
            ready.wait()
            steps()
            engine.stop()
            Thread.sleep(forTimeInterval: 0.2)
            finish(failures == 0 ? "PASSED" : interrupted ? "INTERRUPTED: leave the mouse alone and run it again" : "FAILED: \(failures)")
        }
    }

    private func steps() {
        var behavior = Behavior(mappings: Defaults.fullGestures)
        center()

        for smoothness in Smoothness.allCases {
            behavior.scroll.smoothness = smoothness
            use(behavior)
            let up = events { wheel(1, times: 6) }.filter { $0.type == .scrollWheel }
            let total = up.reduce(0) { $0 + $1.scrollingDeltaY }
            check("scroll \(smoothness.rawValue)", total != 0 && (smoothness == .off ? up.count == 6 : up.count > 10),
                  "\(up.count) events, \(total) pt, momentum \(up.contains { $0.momentumPhase != [] })")
            behavior.scroll.reversed.toggle()
            use(behavior)
            let flipped = events { wheel(1, times: 6) }.reduce(0) { $0 + ($1.type == .scrollWheel ? $1.scrollingDeltaY : 0) }
            check("reverse \(smoothness.rawValue)", flipped * total < 0, "\(flipped) pt")
            behavior.scroll.reversed.toggle()
        }
        use(behavior)

        let sideways = events { wheel(1, times: 4, flags: .maskShift) }
        check("⇧ scrolls sideways", sideways.contains { $0.type == .scrollWheel && $0.scrollingDeltaX != 0 }
            && !sideways.contains { $0.modifierFlags.contains(.shift) }, "")
        let keyZoom = events { wheel(1, times: 4, flags: .maskCommand) }
        check("⌘ zooms", keyZoom.contains { $0.type == .magnify }, "\(keyZoom.reduce(0) { $0 + ($1.type == .magnify ? $1.magnification : 0) })")

        let zoom = events { button(5, true); wheel(1, times: 5); button(5, false) }.filter { $0.type == .magnify }
        check("button 5 + scroll zooms", zoom.first?.phase == .began && zoom.last?.phase == .ended, "\(zoom.count) events")

        check("button 5 click is smart zoom", events { press(5) }.contains { $0.type == .smartMagnify }, "")

        let pan = events { dragButton(5, dx: 120, dy: 40) }.filter { $0.type == .scrollWheel }
        check("button 5 drag scrolls", pan.contains { $0.phase == .began } && pan.contains { $0.phase == .ended }
            && pan.contains { $0.scrollingDeltaX != 0 } && pan.contains { $0.scrollingDeltaY != 0 },
              "\(pan.count) events, inertia \(pan.contains { $0.momentumPhase == .changed })")

        behavior.mappings = [Mapping(Trigger(4, .click), .action(.system(.forward))),
                             Mapping(Trigger(4, .click, count: 2), .action(.system(.back))),
                             Mapping(Trigger(3, .drag), .drag(.scroll)),
                             Mapping(Trigger(3, .hold), .action(.shortcut(KeyCombo(keyCode: 105, modifiers: .command))))]
        use(behavior)
        let forward = events { press(4); pause(0.4) }.filter { $0.type == .swipe }
        let back = events { press(4); press(4) }.filter { $0.type == .swipe }
        let f = forward.map(\.deltaX).reduce(0, +), b = back.map(\.deltaX).reduce(0, +)
        check("forward and back", f < 0 && b > 0, "deltaX \(f) and \(b)")
        check("hold presses keys", events { button(3, true); pause(0.5); button(3, false) }
            .contains { $0.type == .keyDown && $0.keyCode == 105 && $0.modifierFlags.contains(.command) }, "")
        check("unused click still arrives", events { press(3); pause(0.4) }.contains { $0.type == .otherMouseDown }, "")

        var recorded: [Trigger] = []
        engine.record { recorded.append($0) }
        let leaked = events { press(4); press(4); button(5, true); wheel(1, times: 1); button(5, false) }
        engine.record(nil)
        check("recording", DispatchQueue.main.sync { recorded } == [Trigger(4, .click, count: 2), Trigger(5, .scroll)]
            && leaked.isEmpty, "\(leaked.count) events leaked")

        behavior.mappings = [Mapping(Trigger(3, .click), .action(.system(.autoScroll)))]
        use(behavior)
        let auto = events {
            press(3); pause(0.4)
            let start = pointer
            mouse(.mouseMoved, 1, at: CGPoint(x: start.x, y: start.y + 60))
            pause(0.4)
        }.filter { $0.type == .scrollWheel }
        check("Auto Scroll follows the pointer", auto.count > 10 && auto.allSatisfy { $0.scrollingDeltaY <= 0 && $0.scrollingDeltaX == 0 }, "\(auto.count) events")
        let clicks = events { left(true); left(false) }
        check("a click ends it", !clicks.contains { $0.type == .leftMouseDown || $0.type == .leftMouseUp }, "")
        let normal = events { left(true); left(false) }
        check("and the next click works", normal.contains { $0.type == .leftMouseDown } && normal.contains { $0.type == .leftMouseUp }
            && !normal.contains { $0.type == .scrollWheel }, "")

        behavior.mappings = [Mapping(Trigger(101, .drag), .drag(.scroll)), Mapping(Trigger(101, .click), .action(.system(.smartZoom)))]
        use(behavior)
        let thumb = events { engine.extra(101, down: true); pause(0.04); engine.extra(101, down: false) }
        check("extra button click", thumb.contains { $0.type == .smartMagnify }, "simulated")
        let thumbDrag = events {
            engine.extra(101, down: true)
            pause(0.1)
            let start = pointer
            for step in 1...20 { mouse(.mouseMoved, 1, at: CGPoint(x: start.x, y: start.y + Double(step) * 5), dy: 5); pause(0.01) }
            engine.extra(101, down: false)
        }
        check("extra button drag", thumbDrag.contains { $0.type == .scrollWheel && $0.scrollingDeltaY != 0 }, "simulated")

        // Changes the pointer for a moment and puts it back. Names of devices stay out of the report.
        for (number, device) in mice.devices().enumerated() {
            guard let before = mice.state(of: device.id) else { continue }
            var profile = MouseProfile(id: device.id, name: device.name), pointer = PointerSettings()
            pointer.speed = 2
            pointer.linear = true
            profile.pointer = pointer
            mice.apply([profile])
            let during = mice.state(of: device.id)
            mice.apply([])
            let after = mice.state(of: device.id)
            check("pointer of mouse \(number + 1)", during?.resolution == pointer.resolution(from: before.resolution) && during?.linear == 1
                && after.map { $0 == before } == true, "\(before) → \(during.map { "\($0)" } ?? "?") → \(after.map { "\($0)" } ?? "?")")
        }

        behavior.mappings = Defaults.fullGestures
        engine.apply(ActiveBehavior(shared: behavior), lockPointer: true)
        center()
        let origin = pointer
        dragButton(5, dx: 150, dy: 0)
        // The lock starts once the drag is recognised, two of our 6 pt steps in.
        check("pointer stays locked", abs(pointer.x - origin.x) < 15, "moved \(Int(pointer.x - origin.x)) pt")
        pause(1)

        use(behavior)
        dock("drag up opens Mission Control") { dragButton(4, dx: 0, dy: -260) } undo: { dragButton(4, dx: 0, dy: 260) }
        dock("drag down opens App Exposé") { dragButton(4, dx: 0, dy: 260) } undo: { dragButton(4, dx: 0, dy: -260) }
        dock("button 4 + scroll shows the desktop") { pinch(1) } undo: { pinch(-1) }

        center()
        let start = PrivateAPI.currentSpace
        dragButton(4, dx: -350, dy: 0)
        pause(1)
        let moved = PrivateAPI.currentSpace
        dragButton(4, dx: 350, dy: 0)
        pause(1)
        let returned = PrivateAPI.currentSpace
        let note = "\(start ?? 0) → \(moved ?? 0) → \(returned ?? 0)"
        if start == moved { lines.append("SKIP drag moves between Spaces (\(note)); needs a Space to the right") } else {
            check("drag moves between Spaces", start == returned, note)
        }
    }

    // MARK: Checks

    private func check(_ name: String, _ ok: Bool, _ detail: String) {
        if !ok { failures += 1 }
        lines.append("\(ok ? "ok  " : "FAIL") \(name)\(detail.isEmpty ? "" : " (\(detail))")")
    }

    private func dock(_ name: String, _ action: () -> Void, undo: () -> Void) {
        center()
        let before = PrivateAPI.overlays()
        action()
        pause(0.9)
        let during = PrivateAPI.overlays()
        undo()
        pause(1)
        let after = PrivateAPI.overlays()
        check(name, before.isEmpty && !during.isEmpty && after.isEmpty, "\(before) → \(during) → \(after)")
    }

    private func finish(_ result: String) {
        let text = (lines + [result]).joined(separator: "\n") + "\n"
        try? text.write(to: report, atomically: true, encoding: .utf8)
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    // MARK: Input

    private func use(_ behavior: Behavior) { engine.apply(ActiveBehavior(shared: behavior), lockPointer: false); pause(0.05) }
    private func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
    private func events(_ body: () -> Void) -> [NSEvent] {
        center()
        DispatchQueue.main.sync { view.events = [] }
        body()
        pause(0.9)
        return DispatchQueue.main.sync {
            // Somebody is using the Mac: whatever we measured says nothing about Whisker.
            if !NSApp.isActive || !window.frame.contains(NSEvent.mouseLocation) { interrupted = true }
            return view.events
        }
    }
    private func center() {
        let point = DispatchQueue.main.sync {
            CGPoint(x: window.frame.midX, y: NSScreen.screens[0].frame.maxY - window.frame.midY)
        }
        CGWarpMouseCursorPosition(point)
        CGAssociateMouseAndMouseCursorPosition(1)
        pause(0.1)
    }
    private var pointer: CGPoint { CGEvent(source: nil)?.location ?? .zero }
    private func wheel(_ lines: Int32, times: Int, gap: Double = 0.05, flags: CGEventFlags = []) {
        for _ in 0..<times {
            let event = CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
            pause(gap)
        }
    }
    private func mouse(_ type: CGEventType, _ number: Int, at point: CGPoint, dx: Double = 0, dy: Double = 0) {
        let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .center)
        event?.setIntegerValueField(.mouseEventButtonNumber, value: Int64(number - 1))
        event?.setDoubleValueField(.mouseEventDeltaX, value: dx)
        event?.setDoubleValueField(.mouseEventDeltaY, value: dy)
        event?.flags = []
        event?.post(tap: .cghidEventTap)
    }
    private func button(_ number: Int, _ down: Bool) {
        mouse(down ? .otherMouseDown : .otherMouseUp, number, at: pointer)
        pause(0.04)
    }
    private func pinch(_ direction: Int32) {
        button(4, true)
        wheel(direction, times: 10, gap: 0.03)
        pause(0.2)
        button(4, false)
    }
    private func left(_ down: Bool) {
        CGEvent(mouseEventSource: source, mouseType: down ? .leftMouseDown : .leftMouseUp, mouseCursorPosition: pointer, mouseButton: .left)?.post(tap: .cghidEventTap)
        pause(0.04)
    }
    private func press(_ number: Int) { button(number, true); button(number, false) }
    private func dragButton(_ number: Int, dx: Double, dy: Double) {
        let steps = 24.0, origin = pointer
        button(number, true)
        for step in 1...Int(steps) {
            let part = Double(step) / steps
            mouse(.otherMouseDragged, number, at: CGPoint(x: origin.x + dx * part, y: origin.y + dy * part), dx: dx / steps, dy: dy / steps)
            pause(0.01)
        }
        button(number, false)
    }

    private final class ProbeView: NSView {
        var events: [NSEvent] = []
        override var acceptsFirstResponder: Bool { true }
        override func viewDidMoveToWindow() { window?.makeFirstResponder(self) }
        override func scrollWheel(with event: NSEvent) { events.append(event) }
        override func magnify(with event: NSEvent) { events.append(event) }
        override func smartMagnify(with event: NSEvent) { events.append(event) }
        override func swipe(with event: NSEvent) { events.append(event) }
        override func otherMouseDown(with event: NSEvent) { events.append(event) }
        override func mouseDown(with event: NSEvent) { events.append(event) }
        override func mouseUp(with event: NSEvent) { events.append(event) }
        override func keyDown(with event: NSEvent) { events.append(event) }
        override func performKeyEquivalent(with event: NSEvent) -> Bool { events.append(event); return true }
    }
}
