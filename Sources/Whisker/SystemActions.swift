import AppKit
import WhiskerCore

/// Private WindowServer and Dock calls, looked up at run time so a missing one is a no-op, not a crash.
enum PrivateAPI {
    /// Re-exports both HIServices (Dock) and SkyLight (`CGS…`).
    private static let handle = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY)
    private static func load<T>(_ name: String, as type: T.Type) -> T? {
        dlsym(handle, name).map { unsafeBitCast($0, to: type) }
    }
    private typealias GetHotKey = @convention(c) (Int32, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt32>) -> Int32
    private typealias HotKeyEnabled = @convention(c) (Int32) -> Bool
    private typealias SetHotKeyEnabled = @convention(c) (Int32, Bool) -> Int32
    private typealias DockNotification = @convention(c) (CFString, Int32) -> Void
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias ActiveSpace = @convention(c) (Int32) -> UInt64

    private static let getHotKey = load("CGSGetSymbolicHotKeyValue", as: GetHotKey.self)
    private static let isEnabled = load("CGSIsSymbolicHotKeyEnabled", as: HotKeyEnabled.self)
    private static let setEnabled = load("CGSSetSymbolicHotKeyEnabled", as: SetHotKeyEnabled.self)
    private static let dockNotification = load("CoreDockSendNotification", as: DockNotification.self)
    private static let mainConnection = load("CGSMainConnectionID", as: MainConnection.self)
    private static let activeSpace = load("CGSGetActiveSpace", as: ActiveSpace.self)

    static func notifyDock(_ name: String) { dockNotification?(name as CFString, 0) }

    /// Presses whatever keys the user assigned to a system shortcut, even if it is switched off.
    @discardableResult
    static func pressSystemShortcut(_ id: Int32) -> Bool {
        guard let getHotKey, let isEnabled, let setEnabled else { return false }
        var character: UInt16 = 0, key: UInt16 = 0, flags: UInt32 = 0
        guard getHotKey(id, &character, &key, &flags) == 0, key != .max else { return false }
        let wasEnabled = isEnabled(id)
        if !wasEnabled { _ = setEnabled(id, true) }
        SystemActions.press(key: key, flags: CGEventFlags(rawValue: UInt64(flags)))
        if !wasEnabled {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { _ = setEnabled(id, false) }
        }
        return true
    }

    static var currentSpace: UInt64? {
        guard let mainConnection, let activeSpace else { return nil }
        return activeSpace(mainConnection())
    }

    /// Mission Control, App Exposé and Show Desktop put windows on these layers while they are active.
    /// They belong to WindowManager since macOS 27 and to the Dock before that.
    static func overlays() -> [String] {
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        let found = windows.compactMap { window -> String? in
            guard let owner = window[kCGWindowOwnerName as String] as? String, ["Dock", "WindowManager"].contains(owner),
                  let layer = window[kCGWindowLayer as String] as? Int, [14, 18, 19].contains(layer) else { return nil }
            return "\(owner) \(layer)"
        }
        return Set(found).sorted()
    }

    /// Mission Control also covers layer 14.
    static let exposeOverlay = ["WindowManager 19"]

    /// The App Exposé swipe is off by default in System Settings › Trackpad, and the Dock ignores it then.
    static var exposeSwipeEnabled: Bool {
        UserDefaults(suiteName: "com.apple.dock")?.bool(forKey: "showAppExposeGestureEnabled") ?? false
    }
}

enum SystemActions {
    private static let source = CGEventSource(stateID: .hidSystemState)

    static func perform(_ action: Action) {
        switch action {
        case .nothing: break
        case .system(let action): perform(action)
        case .media(let key): press(media: key)
        case .shortcut(let combo): press(key: combo.keyCode, flags: combo.modifiers.cgFlags)
        case .open(let target): open(target)
        }
    }

    private static func perform(_ action: SystemAction) {
        switch action {
        case .missionControl: PrivateAPI.notifyDock("com.apple.expose.awake")
        case .appExpose: PrivateAPI.notifyDock("com.apple.expose.front.awake")
        case .showDesktop: PrivateAPI.notifyDock("com.apple.showdesktop.awake")
        case .launchpad: openLaunchpad()
        case .spaceLeft: PrivateAPI.pressSystemShortcut(79)
        case .spaceRight: PrivateAPI.pressSystemShortcut(81)
        case .lookUp:
            if !PrivateAPI.pressSystemShortcut(70) { press(key: 2, flags: [.maskControl, .maskCommand]) }
        case .smartZoom: GestureEvents.smartZoom().map { GestureEvents.post($0) }
        case .back: GestureEvents.navigation(forward: false).forEach { GestureEvents.post($0) }
        case .forward: GestureEvents.navigation(forward: true).forEach { GestureEvents.post($0) }
        case .middleClick: click(button: 3)
        case .autoScroll: break // the engine does this itself
        }
    }

    /// macOS 26 replaced Launchpad with the Apps app.
    private static func openLaunchpad() {
        for path in ["/System/Applications/Apps.app", "/System/Applications/Launchpad.app"]
        where FileManager.default.fileExists(atPath: path) {
            return open(path)
        }
    }

    private static func open(_ target: String) {
        DispatchQueue.main.async {
            if target.hasPrefix("/") {
                NSWorkspace.shared.open(URL(fileURLWithPath: target))
            } else if let url = URL(string: target), url.scheme != nil {
                NSWorkspace.shared.open(url)
            }
        }
    }

    static func press(key: UInt16, flags: CGEventFlags) {
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else { continue }
            event.flags = flags
            GestureEvents.post(event)
        }
    }

    static func click(button: Int, flags: CGEventFlags = []) {
        guard let location = CGEvent(source: nil)?.location else { return }
        let number = Int64(button - 1)
        for type in [CGEventType.otherMouseDown, .otherMouseUp] {
            guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: location,
                                      mouseButton: CGMouseButton(rawValue: UInt32(number)) ?? .center) else { continue }
            event.setIntegerValueField(.mouseEventButtonNumber, value: number)
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.flags = flags
            GestureEvents.post(event)
        }
    }

    private static func press(media key: MediaKey) {
        let code: Int
        switch key { // NX_KEYTYPE_* from IOKit/hidsystem/ev_keymap.h
        case .volumeUp: code = 0
        case .volumeDown: code = 1
        case .brightnessUp: code = 2
        case .brightnessDown: code = 3
        case .mute: code = 7
        case .playPause: code = 16
        case .next: code = 17
        case .previous: code = 18
        }
        DispatchQueue.main.async {
            for state in [0xA, 0xB] {
                NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(state << 8)),
                                   timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                                   data1: code << 16 | state << 8, data2: -1)?
                    .cgEvent.map { GestureEvents.post($0) }
            }
        }
    }
}

extension Modifiers {
    var cgFlags: CGEventFlags {
        var flags: CGEventFlags = []
        if contains(.shift) { flags.insert(.maskShift) }
        if contains(.control) { flags.insert(.maskControl) }
        if contains(.option) { flags.insert(.maskAlternate) }
        if contains(.command) { flags.insert(.maskCommand) }
        return flags
    }
    init(_ flags: CGEventFlags) {
        self = []
        if flags.contains(.maskShift) { insert(.shift) }
        if flags.contains(.maskControl) { insert(.control) }
        if flags.contains(.maskAlternate) { insert(.option) }
        if flags.contains(.maskCommand) { insert(.command) }
    }
}
