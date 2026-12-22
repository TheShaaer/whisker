import Foundation

/// Turns raw button, motion and wheel input into mapped gestures.
///
/// Time is always passed in, so the whole state machine runs in tests without waiting.
public final class ButtonRecognizer {
    public enum Output: Equatable {
        case perform(Mapping)
        /// The press had no mapping of its own: give the app the click it would have received.
        case nativeClick(button: Int)
        case beginDrag(Mapping, dx: Double, dy: Double)
        case drag(dx: Double, dy: Double)
        case endDrag
        case endScroll
    }
    public enum Motion: Equatable {
        case pass
        /// The button-down was swallowed, so the app should see plain pointer movement.
        case asMove
        case consume
    }

    public static let doubleClickInterval = 0.25
    public static let holdDelay = 0.35
    public static let dragThreshold = 7.0

    private enum State { case undecided, used, dragging, scrolling }
    private struct Held {
        let button: Int, modifiers: Modifiers, chord: Int?, count: Int, downTime: Double
        let candidates: [Mapping]
        var state = State.undecided
        var dx = 0.0, dy = 0.0

        func mapping(_ gesture: Gesture) -> Mapping? {
            candidates.first { $0.trigger.gesture == gesture && $0.trigger.count == count }
        }
        var maxCount: Int { candidates.map(\.trigger.count).max() ?? 1 }
        var holdDeadline: Double? {
            state == .undecided && mapping(.hold) != nil ? downTime + ButtonRecognizer.holdDelay : nil
        }
    }

    public var mappings: [Mapping]
    /// Recognise every possible trigger instead of the configured ones. Used to record new triggers.
    public var recordsEverything = false

    private var held: [Held] = []
    private var pending: (press: Held, deadline: Double)?

    public init(mappings: [Mapping] = []) { self.mappings = mappings }

    public var isHoldingButton: Bool { !held.isEmpty }

    public var nextDeadline: Double? {
        (held.compactMap(\.holdDeadline) + [pending?.deadline].compactMap { $0 }).min()
    }

    // MARK: Input

    /// Returns `consume: false` when the press isn't ours and must reach the app.
    public func down(_ button: Int, modifiers: Modifiers, time: Double) -> (consume: Bool, outputs: [Output]) {
        var outputs = poll(time: time)
        held.removeAll { $0.button == button } // a lost button-up must not wedge us

        var chord = held.last?.button
        var candidates = candidates(button, modifiers, chord: chord)
        if candidates.isEmpty, chord != nil {
            chord = nil
            candidates = self.candidates(button, modifiers, chord: nil)
        }
        let isChordBase = mappings.contains { $0.trigger.chord == button && $0.trigger.modifiers == modifiers }
        guard !candidates.isEmpty || isChordBase else {
            return (false, outputs + flushPending())
        }
        if chord != nil {
            outputs += finish(&held[held.count - 1])
            held[held.count - 1].state = .used
        }

        var count = 1
        if let press = pending?.press {
            if press.button == button, press.modifiers == modifiers, press.chord == chord {
                count = press.count + 1
                pending = nil
            } else {
                outputs += flushPending()
            }
        }
        held.append(Held(button: button, modifiers: modifiers, chord: chord, count: count,
                         downTime: time, candidates: candidates))
        return (true, outputs)
    }

    public func up(_ button: Int, time: Double) -> (consume: Bool, outputs: [Output]) {
        var outputs = poll(time: time)
        guard let index = held.firstIndex(where: { $0.button == button }) else { return (false, outputs) }
        var press = held.remove(at: index)
        if press.state != .undecided {
            outputs += finish(&press)
        } else if press.count < press.maxCount {
            pending = (press, time + Self.doubleClickInterval)
        } else {
            outputs += resolve(press)
        }
        return (true, outputs)
    }

    public func moved(dx: Double, dy: Double, time: Double) -> (motion: Motion, outputs: [Output]) {
        let outputs = poll(time: time)
        guard var press = held.last else { return (.pass, outputs) }
        defer { held[held.count - 1] = press }
        switch press.state {
        case .dragging:
            return (.consume, outputs + [.drag(dx: dx, dy: dy)])
        case .used, .scrolling:
            return (.asMove, outputs)
        case .undecided:
            press.dx += dx
            press.dy += dy
            guard hypot(press.dx, press.dy) >= Self.dragThreshold, let mapping = press.mapping(.drag) else {
                return (.asMove, outputs)
            }
            press.state = .dragging
            return (.consume, outputs + [.beginDrag(mapping, dx: press.dx, dy: press.dy)])
        }
    }

    /// The mapping a wheel tick should trigger because of a held button, if any.
    public func scrolled(time: Double) -> (mapping: Mapping?, outputs: [Output]) {
        let outputs = poll(time: time)
        guard var press = held.last, press.state == .undecided || press.state == .scrolling,
              let mapping = press.mapping(.scroll) else { return (nil, outputs) }
        press.state = .scrolling
        held[held.count - 1] = press
        return (mapping, outputs)
    }

    /// Fires holds and single clicks whose waiting time is over.
    public func poll(time: Double) -> [Output] {
        var outputs: [Output] = []
        if let pending, time >= pending.deadline { outputs += flushPending() }
        for index in held.indices {
            if let deadline = held[index].holdDeadline, time >= deadline, let mapping = held[index].mapping(.hold) {
                held[index].state = .used
                outputs.append(.perform(mapping))
            }
        }
        return outputs
    }

    /// Forgets everything, closing any gesture that is still open.
    public func reset() -> [Output] {
        var outputs: [Output] = []
        for index in held.indices { outputs += finish(&held[index]) }
        held = []
        pending = nil
        return outputs
    }

    // MARK: Internals

    private func finish(_ press: inout Held) -> [Output] {
        defer { press.state = .used }
        switch press.state {
        case .dragging: return [.endDrag]
        case .scrolling: return [.endScroll]
        case .undecided, .used: return []
        }
    }

    private func flushPending() -> [Output] {
        guard let press = pending?.press else { return [] }
        pending = nil
        return resolve(press)
    }

    private func resolve(_ press: Held) -> [Output] {
        if let mapping = press.mapping(.click) { return [.perform(mapping)] }
        let single = press.candidates.first { $0.trigger.gesture == .click && $0.trigger.count == 1 }
        return Array(repeating: single.map(Output.perform) ?? .nativeClick(button: press.button), count: press.count)
    }

    private func candidates(_ button: Int, _ modifiers: Modifiers, chord: Int?) -> [Mapping] {
        if recordsEverything {
            return Gesture.allCases.flatMap { gesture in
                (1...2).map { count in
                    .suggested(for: Trigger(button, gesture, count: count, modifiers: modifiers, chord: chord))
                }
            }
        }
        return mappings.filter {
            $0.trigger.button == button && $0.trigger.modifiers == modifiers && $0.trigger.chord == chord
        }
    }
}
