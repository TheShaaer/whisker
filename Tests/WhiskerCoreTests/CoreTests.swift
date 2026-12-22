import Foundation
import Testing
@testable import WhiskerCore

private let click = Mapping(Trigger(4, .click), .action(.system(.forward)))
private let double = Mapping(Trigger(4, .click, count: 2), .action(.system(.back)))
private let hold = Mapping(Trigger(4, .hold), .action(.system(.showDesktop)))
private let drag = Mapping(Trigger(4, .drag), .drag(.spaces))
private let wheel = Mapping(Trigger(4, .scroll), .scroll(.zoom))

@Suite struct ButtonTests {
    @Test func unmappedButtonsReachTheApp() {
        let r = ButtonRecognizer(mappings: [click])
        #expect(!r.down(5, modifiers: [], time: 0).consume)
        #expect(!r.up(5, time: 0.1).consume)
        #expect(!r.down(4, modifiers: .shift, time: 1).consume)
        #expect(r.moved(dx: 50, dy: 0, time: 1.1).motion == .pass)
    }
    @Test func singleClickIsImmediateWithoutDouble() {
        let r = ButtonRecognizer(mappings: [click, drag])
        #expect(r.down(4, modifiers: [], time: 0).consume)
        #expect(r.up(4, time: 0.1).outputs == [.perform(click)])
        #expect(r.nextDeadline == nil)
    }
    @Test func singleWaitsForDouble() {
        let r = ButtonRecognizer(mappings: [click, double])
        _ = r.down(4, modifiers: [], time: 0)
        #expect(r.up(4, time: 0.1).outputs.isEmpty)
        #expect(r.poll(time: 0.2).isEmpty)
        #expect(r.poll(time: 0.36) == [.perform(click)])
    }
    @Test func doubleClick() {
        let r = ButtonRecognizer(mappings: [click, double])
        _ = r.down(4, modifiers: [], time: 0); _ = r.up(4, time: 0.05)
        _ = r.down(4, modifiers: [], time: 0.15)
        #expect(r.up(4, time: 0.2).outputs == [.perform(double)])
        #expect(r.poll(time: 1).isEmpty)
    }
    @Test func holdFiresOnceAndEatsTheClick() {
        let r = ButtonRecognizer(mappings: [click, hold])
        _ = r.down(4, modifiers: [], time: 0)
        #expect(r.nextDeadline == ButtonRecognizer.holdDelay)
        #expect(r.poll(time: 0.4) == [.perform(hold)])
        #expect(r.up(4, time: 0.5).outputs.isEmpty)
    }
    @Test func dragNeedsThresholdAndKeepsFullDistance() {
        let r = ButtonRecognizer(mappings: [click, drag])
        _ = r.down(4, modifiers: [], time: 0)
        #expect(r.moved(dx: 4, dy: 0, time: 0.01).motion == .asMove)
        #expect(r.moved(dx: 4, dy: 0, time: 0.02).outputs == [.beginDrag(drag, dx: 8, dy: 0)])
        #expect(r.moved(dx: 3, dy: 1, time: 0.03).outputs == [.drag(dx: 3, dy: 1)])
        #expect(r.up(4, time: 0.1).outputs == [.endDrag])
    }
    @Test func scrollWhileHeldEatsTheClick() {
        let r = ButtonRecognizer(mappings: [click, wheel])
        _ = r.down(4, modifiers: [], time: 0)
        #expect(r.scrolled(time: 0.05).mapping == wheel)
        #expect(r.up(4, time: 0.1).outputs == [.endScroll])
        #expect(r.scrolled(time: 0.2).mapping == nil)
    }
    @Test func buttonWithOnlyADragStillClicks() {
        let r = ButtonRecognizer(mappings: [drag])
        _ = r.down(4, modifiers: [], time: 0)
        #expect(r.up(4, time: 0.1).outputs == [.nativeClick(button: 4)])
    }
    @Test func onlyDoubleMappedLetsSingleThrough() {
        let r = ButtonRecognizer(mappings: [double])
        _ = r.down(4, modifiers: [], time: 0); _ = r.up(4, time: 0.05)
        #expect(r.poll(time: 0.4) == [.nativeClick(button: 4)])
    }
    @Test func chord() {
        let both = Mapping(Trigger(5, .click, chord: 4), .action(.nothing))
        let r = ButtonRecognizer(mappings: [click, both])
        _ = r.down(4, modifiers: [], time: 0)
        #expect(r.down(5, modifiers: [], time: 0.1).consume)
        #expect(r.up(5, time: 0.15).outputs == [.perform(both)])
        #expect(r.up(4, time: 0.2).outputs.isEmpty)
        // On its own, button 5 isn't mapped.
        #expect(!r.down(5, modifiers: [], time: 1).consume)
    }
    @Test func resetClosesOpenGestures() {
        let r = ButtonRecognizer(mappings: [drag])
        _ = r.down(4, modifiers: [], time: 0)
        _ = r.moved(dx: 20, dy: 0, time: 0.01)
        #expect(r.reset() == [.endDrag])
        #expect(r.up(4, time: 0.1).consume == false)
    }
    @Test func recordingSeesEveryGesture() {
        func record(_ body: (ButtonRecognizer) -> [ButtonRecognizer.Output]) -> Trigger? {
            let r = ButtonRecognizer()
            r.recordsEverything = true
            for case let output in body(r) {
                switch output {
                case .perform(let m), .beginDrag(let m, _, _): return m.trigger
                default: continue
                }
            }
            return nil
        }
        #expect(record { r in _ = r.down(3, modifiers: .command, time: 0); _ = r.up(3, time: 0.1); return r.poll(time: 1) }
            == Trigger(3, .click, modifiers: .command))
        #expect(record { r in _ = r.down(7, modifiers: [], time: 0); return r.poll(time: 1) } == Trigger(7, .hold))
        #expect(record { r in _ = r.down(4, modifiers: [], time: 0); return r.moved(dx: 0, dy: 9, time: 0.1).outputs } == Trigger(4, .drag))
    }
}

@Suite struct ScrollTests {
    @Test(arguments: [Smoothness.regular, .high], [60.0, 120.0])
    func animatorConservesDistance(_ smoothness: Smoothness, _ fps: Double) {
        var a = GlideAnimator(smoothness)
        var rounder = PixelRounder()
        var total = 0
        for frame in 0..<600 {
            if frame % 7 == 0, frame < 70 { a.add(33.3) }
            total += rounder.round(a.step(1 / fps))
        }
        #expect(a.isIdle)
        #expect(abs(total - 333) <= 1)
    }
    @Test func turningAroundIsImmediate() {
        var a = GlideAnimator(.high)
        a.add(500); _ = a.step(0.008)
        a.add(-30)
        #expect(a.step(0.008) < 0)
    }
    @Test func fasterWheelScrollsFurther() {
        func last(_ gap: Double, precise: Bool = false) -> Double {
            var w = WheelAnalyzer()
            return (0..<8).map { w.tick(time: Double($0) * gap, direction: 1, speed: .medium, precise: precise) }.last!
        }
        #expect(last(0.02) > last(0.06))
        #expect(last(0.06) > last(0.15))
        #expect(last(0.3, precise: true) < last(0.3))
    }
    @Test func repeatedSwipesAccelerateAndReversingResets() {
        var w = WheelAnalyzer()
        var firstSwipe = 0.0, lastSwipe = 0.0, t = 0.0
        for swipe in 0..<8 {
            for _ in 0..<5 { t += 0.02; lastSwipe = w.tick(time: t, direction: 1, speed: .low, precise: false) }
            if swipe == 0 { firstSwipe = lastSwipe }
            t += 0.3
        }
        #expect(lastSwipe > firstSwipe * 3)
        #expect(w.tick(time: t, direction: -1, speed: .low, precise: false) == 30)
    }
    @Test func velocityIsZeroAfterResting() {
        var v = VelocityTracker()
        for i in 0..<10 { v.add(dx: 5, dy: 0, time: Double(i) * 0.01) }
        #expect(v.velocity(at: 0.09).dx > 300)
        #expect(v.velocity(at: 0.5).dx == 0)
    }
}

@Suite struct ConfigTests {
    @Test func roundTrip() throws {
        var c = Config()
        c.base.mappings.append(Mapping(Trigger(3, .hold), .action(.shortcut(KeyCombo(keyCode: 8, modifiers: .command)))))
        c.apps = [AppProfile(bundleID: "a.b", name: "A", behavior: nil)]
        #expect(try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(c)) == c)
    }
    @Test func missingKeysFallBackToDefaults() throws {
        #expect(try JSONDecoder().decode(Config.self, from: Data("{}".utf8)) == Config())
    }
    @Test func profiles() {
        var c = Config()
        var custom = Behavior(); custom.scroll.smoothness = .high
        c.apps = [AppProfile(bundleID: "off", name: "", behavior: nil), AppProfile(bundleID: "own", name: "", behavior: custom)]
        #expect(c.behavior(for: "off") == nil)
        #expect(c.behavior(for: "own") == custom)
        #expect(c.behavior(for: "other") == c.base)
        c.enabled = false
        #expect(c.behavior(for: "own") == nil)
    }
    @Test func scrollKeysMatchExactly() {
        let s = ScrollSettings()
        #expect(s.effect(for: .shift) == .horizontal)
        #expect(s.effect(for: [.shift, .command]) == nil)
        #expect(s.effect(for: []) == nil)
    }
    @Test func presetsHaveUniqueTriggers() {
        for preset in [Defaults.standard, Defaults.fullGestures, Defaults.threeButtons] {
            #expect(Set(preset.map(\.id)).count == preset.count)
        }
    }
}
