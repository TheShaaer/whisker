/// The part of Logitech's HID++ 2.0 protocol that makes extra buttons report to us instead of doing their built-in job.
///
/// Pure logic: reports go in, reports to send come out. One value per device, or per slot of a wireless receiver.
/// The change lives in the mouse's memory only and is gone once the mouse is switched off.
public struct LogitechDevice {
    /// Numbers for buttons macOS has none for. High enough to stay clear of mice with many ordinary buttons.
    public static let buttons: [UInt16: Int] = [0x00C3: 101, 0x00C4: 102, 0x00FD: 103, 0x00ED: 103, 0x01A0: 104]
    public static let numbers = Set(buttons.values)

    public static let longReport: UInt8 = 0x11
    static let length = 20
    /// Marks answers to our own questions; the mouse uses 0 for events.
    static let software: UInt8 = 0x0A
    private static let reprogrammableControls: UInt16 = 0x1B04

    public let index: UInt8
    /// Buttons to take over.
    private var wanted: Set<Int> = []
    private var feature: UInt8?
    private var controls: [UInt16] = []
    private var diverted: Set<UInt16> = []
    private var pressed: Set<UInt16> = []

    public init(index: UInt8) { self.index = index }

    /// The extra buttons this mouse has.
    public var available: Set<Int> { Set(controls.compactMap { Self.buttons[$0] }) }

    /// First report to send, also after the mouse woke up and forgot everything.
    public mutating func start() -> [[UInt8]] {
        feature = nil
        controls = []
        diverted = []
        pressed = []
        return [report(0, 0, [UInt8(Self.reprogrammableControls >> 8), UInt8(Self.reprogrammableControls & 0xFF)])]
    }

    public mutating func want(_ buttons: Set<Int>) -> [[UInt8]] {
        wanted = buttons
        return update()
    }

    public struct Result {
        public var send: [[UInt8]] = []
        public var buttons: [(number: Int, down: Bool)] = []
    }

    public mutating func receive(_ data: [UInt8]) -> Result {
        guard data.count >= 7, data[1] == index else { return Result() }
        // A receiver announces that this mouse is back.
        if data[0] == 0x10, data[2] == 0x41 { return Result(send: data[4] & 0x40 == 0 ? start() : []) }
        guard data[0] == Self.longReport, data.count >= Self.length else { return Result() }
        let function = data[3] >> 4, parameters = Array(data[4...])

        if data[3] & 0x0F == Self.software {
            if data[2] == 0, function == 0, feature == nil, parameters[0] != 0 {
                feature = parameters[0]
                return Result(send: [report(parameters[0], 0, [])]) // how many controls?
            }
            guard let known = feature, data[2] == known else { return Result() }
            switch function {
            case 0: return Result(send: (0..<min(parameters[0], 32)).map { (control: UInt8) -> [UInt8] in report(known, 1, [control]) })
            case 1:
                let control = UInt16(parameters[0]) << 8 | UInt16(parameters[1])
                let canDivert = parameters[4] & 0x20 != 0
                guard canDivert, Self.buttons[control] != nil, !controls.contains(control) else { return Result() }
                controls.append(control)
                return Result(send: update())
            default: return Result()
            }
        }
        // An event lists up to four diverted controls that are down right now.
        guard data[2] == feature, function == 0, data[3] & 0x0F == 0 else { return Result() }
        let down: [UInt16] = (0..<4).map { UInt16(parameters[$0 * 2]) << 8 | UInt16(parameters[$0 * 2 + 1]) }
        let now = diverted.intersection(down)
        let released = pressed.subtracting(now).compactMap { Self.buttons[$0] }, added = now.subtracting(pressed).compactMap { Self.buttons[$0] }
        pressed = now
        return Result(buttons: released.map { (number: $0, down: false) } + added.map { (number: $0, down: true) })
    }

    private mutating func update() -> [[UInt8]] {
        guard let feature else { return [] }
        return controls.compactMap { control in
            let want = wanted.contains(Self.buttons[control]!)
            guard want != diverted.contains(control) else { return nil }
            if want { diverted.insert(control) } else { diverted.remove(control); pressed.remove(control) }
            // Bit 0 diverts, bit 1 says that bit 0 is meant.
            return report(feature, 3, [UInt8(control >> 8), UInt8(control & 0xFF), want ? 3 : 2])
        }
    }

    private func report(_ feature: UInt8, _ function: UInt8, _ parameters: [UInt8]) -> [UInt8] {
        let head = [Self.longReport, index, feature, function << 4 | Self.software] + parameters
        return head + Array(repeating: 0, count: Self.length - head.count)
    }
}
