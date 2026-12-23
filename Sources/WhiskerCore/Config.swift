import Foundation

public struct Modifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let shift = Modifiers(rawValue: 1)
    public static let control = Modifiers(rawValue: 2)
    public static let option = Modifiers(rawValue: 4)
    public static let command = Modifiers(rawValue: 8)

    public var symbols: String {
        (contains(.control) ? "⌃" : "") + (contains(.option) ? "⌥" : "")
            + (contains(.shift) ? "⇧" : "") + (contains(.command) ? "⌘" : "")
    }
}

public struct KeyCombo: Codable, Hashable, Sendable {
    public var keyCode: UInt16
    public var modifiers: Modifiers
    public init(keyCode: UInt16, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

public enum SystemAction: String, Codable, CaseIterable, Sendable {
    case missionControl, appExpose, showDesktop, launchpad
    case spaceLeft, spaceRight
    case lookUp, smartZoom, back, forward, middleClick, autoScroll
}

public enum MediaKey: String, Codable, CaseIterable, Sendable {
    case playPause, next, previous, volumeUp, volumeDown, mute, brightnessUp, brightnessDown
}

public enum Action: Codable, Hashable, Sendable {
    case system(SystemAction)
    case media(MediaKey)
    case shortcut(KeyCombo)
    /// Opens an app, file, folder or `shortcuts://` style URL.
    case open(String)
    case nothing
}

public enum DragEffect: String, Codable, CaseIterable, Sendable {
    /// Left/right moves between Spaces, up opens Mission Control, down opens App Exposé.
    case spaces
    /// Free two-finger scrolling with inertia; also swipes between pages.
    case scroll
}

public enum ScrollEffect: String, Codable, CaseIterable, Sendable {
    case zoom, desktop, horizontal, precise, fast
}

public enum Effect: Codable, Hashable, Sendable {
    case action(Action)
    case drag(DragEffect)
    case scroll(ScrollEffect)
}

public enum Gesture: String, Codable, CaseIterable, Sendable { case click, hold, drag, scroll }

/// What the user does with the mouse. Buttons use human numbering: 3 is the wheel, 4 and 5 the side buttons.
public struct Trigger: Codable, Hashable, Sendable {
    public var button: Int
    public var gesture: Gesture
    /// 1 for a single press, 2 for a double press (also valid for hold, drag and scroll).
    public var count: Int
    public var modifiers: Modifiers
    /// Another button that has to be held down first.
    public var chord: Int?

    public init(_ button: Int, _ gesture: Gesture, count: Int = 1, modifiers: Modifiers = [], chord: Int? = nil) {
        self.button = button
        self.gesture = gesture
        self.count = count
        self.modifiers = modifiers
        self.chord = chord
    }
}

public struct Mapping: Codable, Hashable, Identifiable, Sendable {
    public var trigger: Trigger
    public var effect: Effect
    /// A trigger can only be mapped once, so it doubles as the identity.
    public var id: Trigger { trigger }
    public init(_ trigger: Trigger, _ effect: Effect) {
        self.trigger = trigger
        self.effect = effect
    }

    /// The effect a freshly recorded trigger starts with.
    public static func suggested(for trigger: Trigger) -> Mapping {
        switch trigger.gesture {
        case .click, .hold: return Mapping(trigger, .action(.system(.missionControl)))
        case .drag: return Mapping(trigger, .drag(.spaces))
        case .scroll: return Mapping(trigger, .scroll(.zoom))
        }
    }
}

public enum Smoothness: String, Codable, CaseIterable, Sendable { case off, regular, high }
public enum ScrollSpeed: String, Codable, CaseIterable, Sendable { case system, low, medium, high }

public struct ScrollSettings: Codable, Hashable, Sendable {
    public var smoothness: Smoothness = .off
    public var speed: ScrollSpeed = .low
    /// Slow wheel movement scrolls by smaller amounts.
    public var precise = true
    /// Flips the mouse wheel only; the trackpad keeps its own direction.
    public var reversed = true
    /// The same for wheels that turn or tilt sideways.
    public var reversedSideways = true
    public var horizontalKeys: Modifiers = .shift
    public var zoomKeys: Modifiers = .command
    public var preciseKeys: Modifiers = .option
    public var fastKeys: Modifiers = .control

    public init() {}

    public func effect(for held: Modifiers) -> ScrollEffect? {
        guard !held.isEmpty else { return nil }
        if held == horizontalKeys { return .horizontal }
        if held == zoomKeys { return .zoom }
        if held == preciseKeys { return .precise }
        if held == fastKeys { return .fast }
        return nil
    }

    /// True when wheel events can go through completely untouched.
    public var isNative: Bool { smoothness == .off && speed == .system && !precise && !reversed && !reversedSideways }

    enum CodingKeys: String, CodingKey {
        case smoothness, speed, precise, reversed, reversedSideways, horizontalKeys, zoomKeys, preciseKeys, fastKeys
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        smoothness = try c.decodeIfPresent(Smoothness.self, forKey: .smoothness) ?? smoothness
        speed = try c.decodeIfPresent(ScrollSpeed.self, forKey: .speed) ?? speed
        precise = try c.decodeIfPresent(Bool.self, forKey: .precise) ?? precise
        reversed = try c.decodeIfPresent(Bool.self, forKey: .reversed) ?? reversed
        // One setting used to cover both.
        reversedSideways = try c.decodeIfPresent(Bool.self, forKey: .reversedSideways) ?? reversed
        horizontalKeys = try c.decodeIfPresent(Modifiers.self, forKey: .horizontalKeys) ?? horizontalKeys
        zoomKeys = try c.decodeIfPresent(Modifiers.self, forKey: .zoomKeys) ?? zoomKeys
        preciseKeys = try c.decodeIfPresent(Modifiers.self, forKey: .preciseKeys) ?? preciseKeys
        fastKeys = try c.decodeIfPresent(Modifiers.self, forKey: .fastKeys) ?? fastKeys
    }
}

/// The part of the configuration that an app profile can override.
public struct Behavior: Codable, Hashable, Sendable {
    public var mappings: [Mapping]
    public var scroll: ScrollSettings
    public init(mappings: [Mapping] = Defaults.standard, scroll: ScrollSettings = .init()) {
        self.mappings = mappings
        self.scroll = scroll
    }
}

public struct AppProfile: Codable, Hashable, Identifiable, Sendable {
    public var bundleID: String
    public var name: String
    /// `nil` turns Whisker off while the app is in front.
    public var behavior: Behavior?
    public var id: String { bundleID }
    public init(bundleID: String, name: String, behavior: Behavior?) {
        self.bundleID = bundleID
        self.name = name
        self.behavior = behavior
    }
}

public struct PointerSettings: Codable, Hashable, Sendable {
    /// Compared to what macOS does on its own.
    public var speed = 1.0
    /// The same hand movement always covers the same distance.
    public var linear = false
    public init() {}

    /// macOS moves the pointer less the higher it believes the mouse's resolution to be (a 16.16 fixed point number).
    public func resolution(from original: Int) -> Int {
        Int((Double(original) / min(max(speed, 0.2), 5)).rounded()).clamped(to: 10 << 16 ... 2000 << 16)
    }
}

private extension Int {
    func clamped(to range: ClosedRange<Int>) -> Int { Swift.min(Swift.max(self, range.lowerBound), range.upperBound) }
}

public struct MouseProfile: Codable, Hashable, Identifiable, Sendable {
    public enum Mode: String, Codable, Sendable { case shared, own, off }
    public var id: String
    public var name: String
    /// `nil` leaves the pointer to macOS.
    public var pointer: PointerSettings?
    public var mode = Mode.shared
    /// Only used in `own` mode.
    public var behavior: Behavior?
    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
    public var isDefault: Bool { pointer == nil && mode == .shared }
}

/// What to do while a certain app is in front, for every mouse.
public struct ActiveBehavior: Equatable, Sendable {
    public var shared: Behavior?
    /// Mice that differ; `nil` inside means hands off.
    public var mice: [String: Behavior?] = [:]
    public init(shared: Behavior?, mice: [String: Behavior?] = [:]) {
        self.shared = shared
        self.mice = mice
    }
    public func behavior(for mouse: String?) -> Behavior? {
        if let mouse, let own = mice[mouse] { return own }
        return shared
    }
}

public struct Config: Codable, Hashable, Sendable {
    public var enabled = true
    public var base = Behavior()
    public var apps: [AppProfile] = []
    public var lockPointer = false
    public var showMenuBar = false
    public var mice: [MouseProfile] = []
    /// Take over buttons that only Logitech's own software can use otherwise.
    public var logitechButtons = false

    public init() {}

    /// The behaviour to use while `bundleID` is the frontmost app. An app's own settings count for every mouse,
    /// except the ones Whisker is off for.
    public func behavior(for bundleID: String?) -> ActiveBehavior {
        guard enabled else { return ActiveBehavior(shared: nil) }
        var active = ActiveBehavior(shared: base)
        let app = apps.first { $0.bundleID == bundleID }
        if let app { active.shared = app.behavior }
        for mouse in mice {
            switch mouse.mode {
            case .off: active.mice[mouse.id] = .some(nil)
            case .own where app == nil: active.mice[mouse.id] = mouse.behavior ?? base
            case .own, .shared: break
            }
        }
        return active
    }

    /// Every button that does something somewhere.
    public var usedButtons: Set<Int> {
        let all = [base] + apps.compactMap(\.behavior) + mice.filter { $0.mode == .own }.compactMap(\.behavior)
        return all.flatMap(\.mappings).reduce(into: []) { $0.insert($1.trigger.button); if let chord = $1.trigger.chord { $0.insert(chord) } }
    }

    enum CodingKeys: String, CodingKey { case enabled, base, apps, lockPointer, showMenuBar, mice, logitechButtons }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        base = try c.decodeIfPresent(Behavior.self, forKey: .base) ?? base
        apps = try c.decodeIfPresent([AppProfile].self, forKey: .apps) ?? apps
        lockPointer = try c.decodeIfPresent(Bool.self, forKey: .lockPointer) ?? lockPointer
        showMenuBar = try c.decodeIfPresent(Bool.self, forKey: .showMenuBar) ?? showMenuBar
        mice = try c.decodeIfPresent([MouseProfile].self, forKey: .mice) ?? mice
        logitechButtons = try c.decodeIfPresent(Bool.self, forKey: .logitechButtons) ?? logitechButtons
    }
}

public enum Defaults {
    /// What a fresh install starts with.
    public static let standard: [Mapping] = [
        Mapping(Trigger(4, .click), .action(.system(.forward))),
        Mapping(Trigger(4, .drag), .drag(.spaces)),
        Mapping(Trigger(5, .click), .action(.system(.smartZoom))),
        Mapping(Trigger(5, .drag), .drag(.scroll)),
    ]
    /// Every trackpad gesture on the two side buttons.
    public static let fullGestures: [Mapping] = [
        Mapping(Trigger(4, .click), .action(.system(.lookUp))),
        Mapping(Trigger(4, .drag), .drag(.spaces)),
        Mapping(Trigger(4, .scroll), .scroll(.desktop)),
        Mapping(Trigger(5, .click), .action(.system(.smartZoom))),
        Mapping(Trigger(5, .drag), .drag(.scroll)),
        Mapping(Trigger(5, .scroll), .scroll(.zoom)),
    ]
    /// For mice with nothing but a clickable wheel.
    public static let threeButtons: [Mapping] = [
        Mapping(Trigger(3, .hold), .action(.system(.showDesktop))),
        Mapping(Trigger(3, .click, count: 2), .action(.system(.missionControl))),
        Mapping(Trigger(3, .drag), .drag(.spaces)),
        Mapping(Trigger(3, .scroll), .scroll(.zoom)),
    ]
}
