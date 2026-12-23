import AppKit
import Carbon.HIToolbox
import WhiskerCore

extension Trigger {
    var title: String {
        let name = String(format: tr(count > 1 ? "Double-click %@" : "Click %@"), Self.name(of: button))
        let main: String
        switch gesture {
        case .click: main = name
        case .hold: main = String(format: tr(count > 1 ? "Double-click and hold %@" : "Hold %@"), Self.name(of: button))
        case .drag: main = String(format: tr(count > 1 ? "Double-click and drag %@" : "Click and drag %@"), Self.name(of: button))
        case .scroll: main = String(format: tr(count > 1 ? "Double-click and scroll %@" : "Click and scroll %@"), Self.name(of: button))
        }
        let prefix = modifiers.isEmpty ? "" : modifiers.symbols + " "
        guard let chord else { return prefix + main }
        return prefix + String(format: tr("%@ while holding %@"), main, Self.name(of: chord))
    }
    static func name(of button: Int) -> String {
        switch button {
        case 3: return tr("Middle Button")
        case 101: return tr("Thumb Button")
        case 102: return tr("Wheel Mode Button")
        case 103: return tr("DPI Button")
        case 104: return tr("Haptic Panel")
        default: return String(format: tr("Button %@"), "\(button)")
        }
    }
    var symbol: String {
        switch gesture {
        case .click: return "cursorarrow.click"
        case .hold: return "hand.tap"
        case .drag: return "arrow.up.and.down.and.arrow.left.and.right"
        case .scroll: return "scroll"
        }
    }
}

extension SystemAction {
    var title: String {
        switch self {
        case .missionControl: return tr("Mission Control")
        case .appExpose: return tr("App Exposé")
        case .showDesktop: return tr("Show Desktop")
        case .launchpad: return tr("Apps (Launchpad)")
        case .spaceLeft: return tr("Move Left a Space")
        case .spaceRight: return tr("Move Right a Space")
        case .lookUp: return tr("Look Up & Quick Look")
        case .smartZoom: return tr("Smart Zoom")
        case .back: return tr("Back")
        case .forward: return tr("Forward")
        case .middleClick: return tr("Middle Click")
        case .autoScroll: return tr("Auto Scroll")
        }
    }
}

extension MediaKey {
    var title: String {
        switch self {
        case .playPause: return tr("Play or Pause")
        case .next: return tr("Next Track")
        case .previous: return tr("Previous Track")
        case .volumeUp: return tr("Volume Up")
        case .volumeDown: return tr("Volume Down")
        case .mute: return tr("Mute")
        case .brightnessUp: return tr("Brightness Up")
        case .brightnessDown: return tr("Brightness Down")
        }
    }
}

extension Effect {
    var title: String {
        switch self {
        case .action(.system(let action)): return action.title
        case .action(.media(let key)): return key.title
        case .action(.shortcut(let combo)): return combo.title
        case .action(.open(let target)):
            let name = target.hasPrefix("/") ? FileManager.default.displayName(atPath: target) : target
            return String(format: tr("Open %@"), name)
        case .action(.nothing): return tr("Do Nothing")
        case .drag(.spaces): return tr("Mission Control & Spaces")
        case .drag(.scroll): return tr("Scroll & Navigate")
        case .scroll(let effect): return effect.title
        }
    }
}

extension ScrollEffect {
    var title: String {
        switch self {
        case .zoom: return tr("Zoom In or Out")
        case .desktop: return tr("Desktop & Launchpad")
        case .horizontal: return tr("Scroll Sideways")
        case .precise: return tr("Scroll Precisely")
        case .fast: return tr("Scroll Quickly")
        }
    }
}

extension KeyCombo {
    var title: String { modifiers.symbols + Self.keyName(keyCode) }

    private static let named: [Int: String] = [
        kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "Space", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "⎋",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
        kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14",
        kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    /// The Latin name of a key, also while a non-Latin keyboard layout is active.
    private static func keyName(_ code: UInt16) -> String {
        if let name = named[Int(code)] { return name }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "#\(code)" }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var dead: UInt32 = 0, length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes in
            UCKeyTranslate(bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress, code, UInt16(kUCKeyActionDisplay), 0,
                           UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &length, &characters)
        }
        guard status == noErr, length > 0 else { return "#\(code)" }
        return String(utf16CodeUnits: characters, count: length).uppercased()
    }
}
