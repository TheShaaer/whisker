import CoreGraphics
import Foundation
import WhiskerCore

/// Builds the events a trackpad would send.
///
/// macOS has no public API for this. The field numbers below are undocumented CGEvent fields known from
/// public reverse engineering; the self test (`SelfTest.swift`) checks that AppKit and the Dock understand them.
enum GestureEvents {
    enum Phase: Int64 { case none = 0, began = 1, changed = 2, ended = 4, cancelled = 8 }
    enum Momentum: Int64 { case none = 0, began = 1, changed = 2, ended = 3 }
    enum SwipeAxis: Int64 { case horizontal = 1, vertical = 2, pinch = 3 }

    /// Marks our own events so the tap never processes them twice.
    static let tag: Int64 = 0x57_48_53_4B // "WHSK"

    private enum Field {
        static let type = CGEventField(rawValue: 55)!
        static let magic = CGEventField(rawValue: 41)!
        static let hidType = CGEventField(rawValue: 110)!
        static let magnification = CGEventField(rawValue: 113)!
        static let swipeDirection = CGEventField(rawValue: 115)!
        static let scrollX = CGEventField(rawValue: 116)!
        static let scrollY = CGEventField(rawValue: 119)!
        static let swipeMotion = CGEventField(rawValue: 123)!
        static let swipeProgress = CGEventField(rawValue: 124)!
        static let velocityX = CGEventField(rawValue: 129)!
        static let velocityY = CGEventField(rawValue: 130)!
        static let phase = CGEventField(rawValue: 132)!
        static let phaseCopy = CGEventField(rawValue: 134)!
        static let progressBits = CGEventField(rawValue: 135)!
        static let motionFloat = CGEventField(rawValue: 139)!
        static let motionCopy = CGEventField(rawValue: 165)!
        static let scrollPhase = CGEventField(rawValue: 99)!
        static let momentumPhase = CGEventField(rawValue: 123)!
    }
    private enum HIDType { static let scroll = 6.0, zoom = 8.0, swipe = 16.0, smartZoom = 22.0, dockSwipe = 23.0 }

    private static let source = CGEventSource(stateID: .hidSystemState)

    static func post(_ event: CGEvent, at location: CGPoint? = nil) {
        event.setIntegerValueField(.eventSourceUserData, value: tag)
        if let location { event.location = location }
        event.post(tap: .cgSessionEventTap)
    }

    private static func gesture(type: Int64 = 29) -> CGEvent? {
        guard let event = CGEvent(source: source) else { return nil }
        event.setIntegerValueField(Field.type, value: type)
        event.flags = []
        return event
    }

    // MARK: Scrolling

    static func scroll(dx: Int, dy: Int, phase: Phase = .none, momentum: Momentum = .none, flags: CGEventFlags = []) -> CGEvent? {
        guard let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                                  wheel1: Int32(clamping: dy), wheel2: Int32(clamping: dx), wheel3: 0) else { return nil }
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(Field.scrollPhase, value: phase.rawValue)
        event.setIntegerValueField(Field.momentumPhase, value: momentum.rawValue)
        event.flags = flags
        return event
    }

    /// Sent next to each scroll event of a two-finger swipe. Apps need it to swipe between pages.
    static func scrollGesture(dx: Int, dy: Int, phase: Phase) -> CGEvent? {
        guard let event = gesture() else { return nil }
        event.setDoubleValueField(Field.hidType, value: HIDType.scroll)
        event.setDoubleValueField(Field.scrollX, value: Double(dx))
        event.setDoubleValueField(Field.scrollY, value: Double(dy))
        event.setIntegerValueField(Field.phase, value: phase.rawValue)
        event.setIntegerValueField(Field.progressBits, value: 1)
        return event
    }

    // MARK: Zoom and navigation

    static func magnify(_ amount: Double, phase: Phase) -> CGEvent? {
        guard let event = gesture() else { return nil }
        event.setDoubleValueField(Field.hidType, value: HIDType.zoom)
        event.setDoubleValueField(Field.magnification, value: amount)
        event.setIntegerValueField(Field.phase, value: phase.rawValue)
        return event
    }

    static func smartZoom() -> CGEvent? {
        guard let event = gesture() else { return nil }
        event.setDoubleValueField(Field.hidType, value: HIDType.smartZoom)
        return event
    }

    /// The began/ended pair that apps read as "go back" or "go forward".
    static func navigation(forward: Bool) -> [CGEvent] {
        [Phase.began, .ended].compactMap { phase in
            guard let event = gesture() else { return nil }
            event.setDoubleValueField(Field.hidType, value: HIDType.swipe)
            event.setIntegerValueField(Field.phase, value: phase.rawValue)
            if phase == .began { event.setIntegerValueField(Field.swipeDirection, value: forward ? 8 : 4) }
            return event
        }
    }

    // MARK: Dock swipes (Spaces, Mission Control, App Exposé, desktop, Launchpad)

    /// `progress` is the distance since the gesture began; 1 is one full Space.
    static func dockSwipe(_ axis: SwipeAxis, progress: Double, velocity: Double = 0, phase: Phase) -> [CGEvent] {
        guard let companion = gesture(), let event = gesture(type: 30) else { return [] }
        companion.setIntegerValueField(Field.magic, value: 33231)
        event.setIntegerValueField(Field.magic, value: 33231)
        event.setDoubleValueField(Field.hidType, value: HIDType.dockSwipe)
        event.setIntegerValueField(Field.phase, value: phase.rawValue)
        event.setIntegerValueField(Field.phaseCopy, value: phase.rawValue)
        event.setDoubleValueField(Field.swipeProgress, value: progress)
        event.setIntegerValueField(Field.progressBits, value: Int64(Float32(progress).bitPattern))
        // The axis is also stored as a tiny float whose bit pattern is the axis number.
        let tiny = Double(Float32(bitPattern: UInt32(axis.rawValue)))
        event.setDoubleValueField(Field.scrollY, value: tiny)
        event.setDoubleValueField(Field.motionFloat, value: tiny)
        event.setIntegerValueField(Field.swipeMotion, value: axis.rawValue)
        event.setIntegerValueField(Field.motionCopy, value: axis.rawValue)
        if phase == .ended || phase == .cancelled {
            event.setDoubleValueField(Field.velocityX, value: velocity)
            event.setDoubleValueField(Field.velocityY, value: velocity)
        }
        DockSwipePayload.attach(to: event, axis: axis, progress: progress, velocity: velocity, phase: phase)
        return [event, companion]
    }
}

/// Since macOS 27 the Dock ignores the fields above and reads the `IOHIDEvent` attached to the event instead.
/// Constants are from Apple's open source IOHIDFamily (`IOHIDEventTypes.h`).
private enum DockSwipePayload {
    private typealias Create = @convention(c) (CFAllocator?, UInt32, UInt64, UInt32) -> Unmanaged<CFTypeRef>?
    private typealias SetInteger = @convention(c) (CFTypeRef, UInt32, CFIndex) -> Void
    private typealias SetFloat = @convention(c) (CFTypeRef, UInt32, Double) -> Void
    private typealias Append = @convention(c) (CFTypeRef, CFTypeRef, UInt32) -> Void
    private typealias Attach = @convention(c) (CGEvent, CFTypeRef) -> Void

    private static func load<T>(_ name: String, from library: String, as type: T.Type) -> T? {
        dlopen(library, RTLD_LAZY).flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: type) }
    }
    private static let ioKit = "/System/Library/Frameworks/IOKit.framework/IOKit"
    private static let skyLight = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
    private static let create = load("IOHIDEventCreate", from: ioKit, as: Create.self)
    private static let setInteger = load("IOHIDEventSetIntegerValue", from: ioKit, as: SetInteger.self)
    private static let setFloat = load("IOHIDEventSetFloatValue", from: ioKit, as: SetFloat.self)
    private static let append = load("IOHIDEventAppendEvent", from: ioKit, as: Append.self)
    private static let setPayload = load("SLEventSetIOHIDEvent", from: skyLight, as: Attach.self)

    static let isNeeded = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27

    static func attach(to event: CGEvent, axis: GestureEvents.SwipeAxis, progress: Double, velocity: Double,
                       phase: GestureEvents.Phase) {
        let dockSwipe: UInt32 = 23, velocityType: UInt32 = 9
        guard isNeeded, let create, let setInteger, let setFloat, let append, let setPayload,
              let payload = create(nil, dockSwipe, mach_absolute_time(), UInt32(phase.rawValue) << 24)?.takeRetainedValue()
        else { return }
        // Sideways, the Dock now applies the scroll direction setting itself.
        let natural = UserDefaults.standard.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true
        let sign = axis == .horizontal && natural ? -1.0 : 1.0
        setInteger(payload, dockSwipe << 16 | 1, CFIndex(axis.rawValue)) // motion
        setFloat(payload, dockSwipe << 16 | 2, progress * sign)
        setInteger(payload, dockSwipe << 16 | 5, 3) // flavor: Dock
        if velocity != 0, let speed = create(nil, velocityType, mach_absolute_time(), 0)?.takeRetainedValue() {
            setFloat(speed, velocityType << 16 | 0, velocity * sign)
            setFloat(speed, velocityType << 16 | 1, velocity * sign)
            append(payload, speed, 0)
        }
        setPayload(event, payload)
    }
}
