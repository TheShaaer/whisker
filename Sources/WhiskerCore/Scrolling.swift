import Foundation

/// Decides how far one wheel tick scrolls, based on how fast the wheel is turning.
public struct WheelAnalyzer {
    private var lastTime = -Double.infinity
    private var lastDirection = 0
    private var interval = Self.slowInterval
    private var ticksInSwipe = 0
    private var swipes = 0

    static let slowInterval = 0.16
    static let fastInterval = 0.018

    public init() {}

    /// Distance in points for a tick that happened at `time`. Always positive.
    public mutating func tick(time: Double, direction: Int, speed: ScrollSpeed, precise: Bool) -> Double {
        let gap = time - lastTime
        if direction != lastDirection || gap > 0.7 {
            swipes = 0
            ticksInSwipe = 0
            interval = Self.slowInterval
        } else if gap > Self.slowInterval {
            // The finger was repositioned: a new swipe in the same direction.
            swipes = ticksInSwipe >= 3 ? swipes + 1 : 0
            ticksInSwipe = 0
            interval = Self.slowInterval
        } else {
            interval = interval * 0.5 + max(gap, 0.001) * 0.5
        }
        lastTime = time
        lastDirection = direction
        ticksInSwipe += 1

        let (slow, fast) = Self.range(speed)
        let progress = min(max((Self.slowInterval - interval) / (Self.slowInterval - Self.fastInterval), 0), 1)
        let start = precise ? slow * 0.4 : slow
        // Repeated quick swipes mean "get me to the other end of this page".
        let boost = min(pow(1.4, Double(max(swipes - 2, 0))), 8)
        return (start + (fast - start) * pow(progress, 1.6)) * boost
    }

    private static func range(_ speed: ScrollSpeed) -> (Double, Double) {
        switch speed {
        case .low: return (30, 90)
        case .system, .medium: return (50, 150)
        case .high: return (75, 240)
        }
    }
}

/// Spreads added distance over time: a short ramp up, then an exponential glide to rest.
///
/// The total distance emitted always equals the total distance added.
public struct GlideAnimator {
    public var ramp: Double
    public var glide: Double
    private var waiting = 0.0
    private var moving = 0.0

    public init(ramp: Double = 0.012, glide: Double = 0.055) {
        self.ramp = ramp
        self.glide = glide
    }

    public init(_ smoothness: Smoothness) {
        self = smoothness == .high ? GlideAnimator(ramp: 0.016, glide: 0.17) : GlideAnimator()
    }

    public var remaining: Double { waiting + moving }
    public var isIdle: Bool { remaining == 0 }

    public mutating func add(_ distance: Double) {
        if distance * remaining < 0 { stop() } // turning around takes effect immediately
        waiting += distance
    }

    public mutating func stop() {
        waiting = 0
        moving = 0
    }

    public mutating func step(_ dt: Double) -> Double {
        let released = waiting * (1 - exp(-dt / ramp))
        waiting -= released
        moving += released
        let out = moving * (1 - exp(-dt / glide))
        moving -= out
        if abs(remaining) < 0.5 {
            defer { stop() }
            return out + remaining
        }
        return out
    }
}

/// Rounds to whole pixels without losing the fractions.
public struct PixelRounder {
    private var carry = 0.0
    public init() {}
    public mutating func round(_ value: Double) -> Int {
        let sum = value + carry
        let whole = sum.rounded(.toNearestOrAwayFromZero)
        carry = sum - whole
        return Int(whole)
    }
}

/// Pointer velocity over the last moments of a drag.
public struct VelocityTracker {
    private var samples: [(time: Double, dx: Double, dy: Double)] = []
    private let window = 0.08
    public init() {}
    public mutating func add(dx: Double, dy: Double, time: Double) {
        samples.append((time, dx, dy))
        samples.removeAll { time - $0.time > window }
    }
    /// Points per second; zero when the pointer rested before release.
    public func velocity(at time: Double) -> (dx: Double, dy: Double) {
        let recent = samples.filter { time - $0.time <= window }
        return (recent.reduce(0) { $0 + $1.dx } / window, recent.reduce(0) { $0 + $1.dy } / window)
    }
}
