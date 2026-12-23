import Foundation

/// Scrolling that goes on by itself, faster the farther the pointer is from where it started.
public struct AutoScroll {
    public static let deadZone = 12.0
    private var roundX = PixelRounder()
    private var roundY = PixelRounder()
    public init() {}

    /// Points per second for a distance on one axis.
    public static func speed(_ distance: Double) -> Double {
        let beyond = abs(distance) - deadZone
        guard beyond > 0 else { return 0 }
        return min(4 * pow(beyond, 1.25), 6000) * (distance < 0 ? -1 : 1)
    }

    /// The scroll event for one step. Moving the pointer down shows what is further down.
    public mutating func step(dx: Double, dy: Double, seconds: Double) -> (dx: Int, dy: Int) {
        (roundX.round(-Self.speed(dx) * seconds), roundY.round(-Self.speed(dy) * seconds))
    }
}
