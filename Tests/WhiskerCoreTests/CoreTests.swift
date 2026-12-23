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
        #expect(c.behavior(for: "off").behavior(for: nil) == nil)
        #expect(c.behavior(for: "own").shared == custom)
        #expect(c.behavior(for: "other").shared == c.base)
        c.enabled = false
        #expect(c.behavior(for: "own").shared == nil)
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

@Suite struct MiceTests {
    @Test func whoseSettingsCount() {
        var c = Config(), app = Behavior(), own = Behavior()
        app.scroll.speed = .low
        own.scroll.speed = .medium
        c.apps = [AppProfile(bundleID: "app", name: "", behavior: app), AppProfile(bundleID: "off", name: "", behavior: nil)]
        var a = MouseProfile(id: "a", name: "A"), b = MouseProfile(id: "b", name: "B")
        a.mode = .own; a.behavior = own
        b.mode = .off
        c.mice = [a, b]
        #expect(c.behavior(for: "x").behavior(for: "a") == own && c.behavior(for: "x").behavior(for: "c") == c.base)
        #expect(c.behavior(for: "app").behavior(for: "a") == app && c.behavior(for: "off").behavior(for: "a") == nil)
        #expect(c.behavior(for: "x").behavior(for: "b") == nil && c.behavior(for: "app").behavior(for: "b") == nil)
        c.enabled = false
        #expect(c.behavior(for: "x").behavior(for: "a") == nil)
    }
    @Test func oldReverseSettingCoversBothDirections() throws {
        let old = try JSONDecoder().decode(ScrollSettings.self, from: Data(#"{"reversed":false}"#.utf8))
        #expect(!old.reversed && !old.reversedSideways)
        let new = try JSONDecoder().decode(ScrollSettings.self, from: Data(#"{"reversed":true,"reversedSideways":false}"#.utf8))
        #expect(new.reversed && !new.reversedSideways)
    }
    @Test func pointerResolution() {
        var pointer = PointerSettings()
        #expect(pointer.resolution(from: 400 << 16) == 400 << 16)
        pointer.speed = 2
        #expect(pointer.resolution(from: 400 << 16) == 200 << 16)
        pointer.speed = 0
        #expect(pointer.resolution(from: 400 << 16) == 2000 << 16)
    }
}

@Suite struct AutoScrollTests {
    @Test func fasterFartherAway() {
        #expect(AutoScroll.speed(5) == 0 && AutoScroll.speed(-12) == 0)
        #expect(AutoScroll.speed(50) > 0 && AutoScroll.speed(100) > 2 * AutoScroll.speed(50) && AutoScroll.speed(-50) == -AutoScroll.speed(50))
        #expect(AutoScroll.speed(100_000) == 6000)
    }
    @Test func slowSpeedsStillAddUp() {
        var scroll = AutoScroll(), total = 0
        for _ in 0..<90 { total += scroll.step(dx: 0, dy: 20, seconds: 1 / 90).dy }
        #expect(abs(Double(total) + AutoScroll.speed(20)) <= 1)
    }
}

/// Plays the part of a mouse, following the public description of the protocol.
@Suite struct LogitechTests {
    private func answer(_ index: UInt8, _ feature: UInt8, _ function: UInt8, _ parameters: [UInt8], software: UInt8 = 0x0A) -> [UInt8] {
        let head = [0x11, index, feature, function << 4 | software] + parameters
        return head + Array(repeating: 0, count: 20 - head.count)
    }
    /// A mouse with a left button, a thumb button and a wheel mode button that can't be taken over.
    private func ready(_ index: UInt8 = 0xFF, want: Set<Int>) -> (LogitechDevice, [[UInt8]]) {
        var device = LogitechDevice(index: index)
        _ = device.want(want)
        #expect(device.start().map { Array($0.prefix(6)) } == [[0x11, index, 0x00, 0x0A, 0x1B, 0x04]])
        #expect(device.receive(answer(index, 0, 0, [9])).send.map { Array($0.prefix(4)) } == [[0x11, index, 9, 0x0A]])
        #expect(device.receive(answer(index, 9, 0, [3])).send.map { Array($0.prefix(5)) } == (0..<3).map { [0x11, index, 9, 0x1A, $0] })
        var sent = device.receive(answer(index, 9, 1, [0, 0x50, 0, 0x38, 0x21])).send
        sent += device.receive(answer(index, 9, 1, [0, 0xC3, 0, 0xA9, 0x31])).send
        sent += device.receive(answer(index, 9, 1, [0, 0xC4, 0, 0x9D, 0x11])).send
        return (device, sent)
    }
    private func pressed(_ controls: [UInt8]) -> [UInt8] { answer(0xFF, 9, 0, controls.flatMap { [0, $0] }, software: 0) }

    @Test func takesOverOnlyWhatIsUsed() {
        let (device, sent) = ready(want: [101])
        #expect(device.available == [101] && sent.map { Array($0.prefix(7)) } == [[0x11, 0xFF, 9, 0x3A, 0, 0xC3, 3]])
        #expect(ready(want: []).1.isEmpty)
    }
    @Test func reportsPressesAndReleases() {
        var (device, _) = ready(want: [101])
        let down = device.receive(pressed([0xC3])).buttons, again = device.receive(pressed([0xC3])).buttons, up = device.receive(pressed([])).buttons
        #expect(down.map(\.number) == [101] && down.first?.down == true && again.isEmpty && up.map(\.number) == [101] && up.first?.down == false)
        #expect(device.receive(pressed([0x50])).buttons.isEmpty)
    }
    @Test func givesButtonsBack() {
        var (device, _) = ready(want: [101])
        #expect(device.want([]).map { Array($0.prefix(7)) } == [[0x11, 0xFF, 9, 0x3A, 0, 0xC3, 2]])
        #expect(device.want([]).isEmpty && device.receive(pressed([0xC3])).buttons.isEmpty)
    }
    @Test func startsAgainWhenTheMouseReturns() {
        var (device, _) = ready(2, want: [101])
        #expect(device.receive([0x10, 2, 0x41, 4, 0x00, 0, 0]).send.count == 1)
        #expect(device.receive([0x10, 3, 0x41, 4, 0x00, 0, 0]).send.isEmpty)
    }
    @Test func ignoresNonsense() {
        var device = LogitechDevice(index: 0xFF)
        #expect(device.receive([]).send.isEmpty && device.receive([0x11, 0xFF]).send.isEmpty)
        #expect(device.receive(answer(0xFF, 0, 0, [0])).send.isEmpty) // no such feature
        #expect(device.receive([0x11, 0xFF, 0x8F, 0, 0x1A, 2, 0]).send.isEmpty)
    }
}
