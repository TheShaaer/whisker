import AppKit
import ServiceManagement
import WhiskerCore

func tr(_ key: String) -> String { Bundle.main.localizedString(forKey: key, value: key, table: nil) }

/// The language of the interface. macOS reads the choice at launch, from the app's own `AppleLanguages` default.
enum AppLanguage: String, CaseIterable {
    case system, en, ar, es, fr

    var name: String {
        switch self {
        case .system: return tr("System")
        case .en: return "English"
        case .ar: return "العربية"
        case .es: return "Español"
        case .fr: return "Français"
        }
    }

    static var current: AppLanguage {
        let own = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")
        return (own?["AppleLanguages"] as? [String])?.first.flatMap(AppLanguage.init) ?? .system
    }

    func select() {
        if self == .system {
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        } else {
            UserDefaults.standard.set([rawValue], forKey: "AppleLanguages")
        }
    }
}

/// Which settings tab is open.
enum SettingsTab { case buttons, scrolling, mice, apps, general }

/// Loads and saves the configuration as readable JSON.
struct ConfigStore {
    var url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appending(path: "Whisker/config.json")

    func load() -> Config {
        guard let data = try? Data(contentsOf: url) else { return Config() }
        do {
            return try JSONDecoder().decode(Config.self, from: data)
        } catch {
            // Keep the unreadable file instead of silently replacing the user's settings.
            let backup = url.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: backup)
            return Config()
        }
    }

    func save(_ config: Config) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encode(config).write(to: url, options: .atomic)
    }

    static func encode(_ config: Config) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(config)
    }
}

final class AppModel: ObservableObject {
    let engine = Engine()
    private let store: ConfigStore
    private let mice = Mice()
    private let logitech = LogitechLink()
    private let marker = AutoScrollMarker()

    @Published var config: Config {
        didSet {
            guard config != oldValue else { return }
            do { try store.save(config) } catch { alert = error.localizedDescription }
            applyBehavior()
        }
    }
    @Published private(set) var trusted = false { didSet { if trusted != oldValue { applyLogitech() } } }
    @Published var connectedMice: [Mice.Device] = []
    /// The mouse that was used last.
    @Published private(set) var currentMouse: String?
    /// Extra Logitech buttons that answered.
    @Published private(set) var logitechFound: Set<Int> = []
    @Published private(set) var conflictingApp: String?
    /// Bundle ID of the app profile being edited, or `mouseScope` and the ID of a mouse; `nil` edits the settings for everything else.
    @Published var scope: String?
    @Published var tab = SettingsTab.buttons
    @Published var highlighted: Trigger?
    @Published var isRecording = false {
        didSet {
            guard isRecording != oldValue else { return }
            engine.record(isRecording ? { [weak self] in self?.recorded($0) } : nil)
            applyLogitech()
        }
    }
    /// The mapping waiting for a keyboard shortcut to be pressed.
    @Published var shortcutTarget: Trigger?
    @Published var alert: String?
    @Published private(set) var launchesAtLogin = SMAppService.mainApp.status == .enabled

    private var permissionTimer: Timer?

    init(store: ConfigStore = ConfigStore()) {
        self.store = store
        config = store.load()
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.applyBehavior()
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            // Settings kept in a mouse's memory may be gone.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.refreshMice(); self?.logitech.restart() }
        }
        engine.onMouse = { [weak self] in self?.currentMouse = $0 }
        engine.onAutoScroll = { [weak self] in self?.marker.show(at: $0) }
        logitech.onButton = { [engine] in engine.extra($0, down: $1) }
        logitech.onFound = { [weak self] in self?.logitechFound = $0 }
        mice.observe { [weak self] in self?.refreshMice() }
        connectedMice = mice.devices()
        applyBehavior()
        checkPermission()
        permissionTimer = .scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.checkPermission() }
        permissionTimer?.tolerance = 0.5
    }

    // MARK: Permission

    func requestPermission() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        if Self.hasProtectionOverride, let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(pane) }
    }
    /// macOS 27.3 renamed the permission and has the user add the app by hand.
    static let hasProtectionOverride = ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 27, minorVersion: 3, patchVersion: 0))

    private func checkPermission() {
        let conflict = Self.otherMouseApp()
        if conflict != conflictingApp { conflictingApp = conflict }

        let now = AXIsProcessTrusted()
        if now {
            // Also brings the event tap back if macOS dropped it.
            engine.start { [weak self] ok in if self?.trusted != ok { self?.trusted = ok } }
        } else if trusted {
            engine.stop()
            trusted = false
        }
    }

    /// Another app that changes wheel or extra button events right now, whichever it is.
    private static func otherMouseApp() -> String? {
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success, count > 0 else { return nil }
        var taps = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(count))
        guard CGGetEventTapList(count, &taps, &count) == .success else { return nil }
        let wheel: CGEventMask = 1 << CGEventType.scrollWheel.rawValue
        // Changing a button takes both its press and its release. Apps that only watch for presses, such as keyboard tools, don't conflict.
        let button: CGEventMask = 1 << CGEventType.otherMouseDown.rawValue | 1 << CGEventType.otherMouseUp.rawValue
        return taps.prefix(Int(count)).lazy
            .filter { $0.enabled && $0.options == .defaultTap && $0.tappingProcess != getpid()
                && ($0.eventsOfInterest & wheel != 0 || $0.eventsOfInterest & button == button) }
            .compactMap { NSRunningApplication(processIdentifier: $0.tappingProcess)?.localizedName }
            .first
    }

    // MARK: Behaviour

    private func applyBehavior() {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        engine.apply(config.behavior(for: front), lockPointer: config.lockPointer)
        mice.apply(config.enabled ? config.mice : [])
        applyLogitech()
    }

    private func applyLogitech() {
        guard config.enabled, config.logitechButtons, trusted else { return logitech.use(nil) }
        // Only buttons with an action are taken over; the others keep doing what the mouse does with them.
        logitech.use(isRecording ? LogitechDevice.numbers : config.usedButtons.intersection(LogitechDevice.numbers))
    }

    private func refreshMice() {
        let devices = mice.devices()
        if devices != connectedMice { connectedMice = devices }
        mice.apply(config.enabled ? config.mice : [])
    }

    /// Puts the mice back the way they were.
    func finish() {
        mice.apply([])
        logitech.finish()
    }

    // MARK: Mice

    static let mouseScope = "mouse:"

    /// Connected mice, then the ones that only have settings.
    var allMice: [Mice.Device] {
        connectedMice + config.mice.filter { mouse in !connectedMice.contains { $0.id == mouse.id } }.map { Mice.Device(id: $0.id, name: $0.name) }
    }
    subscript(mouse device: Mice.Device) -> MouseProfile {
        get { config.mice.first { $0.id == device.id } ?? MouseProfile(id: device.id, name: device.name) }
        set {
            var new = newValue
            if new.mode == .own, new.behavior == nil { new.behavior = config.base }
            if new.mode != .own, scope == Self.mouseScope + device.id { scope = nil }
            if let index = config.mice.firstIndex(where: { $0.id == device.id }) {
                if new.isDefault { config.mice.remove(at: index) } else { config.mice[index] = new }
            } else if !new.isDefault { config.mice.append(new) }
        }
    }
    private var editedMouse: Int? { config.mice.firstIndex { Self.mouseScope + $0.id == scope } }

    /// The behaviour shown in the settings window.
    var edited: Behavior {
        get { config.apps.first { $0.bundleID == scope }?.behavior ?? editedMouse.flatMap { config.mice[$0].behavior } ?? config.base }
        set {
            if let index = editedMouse {
                config.mice[index].behavior = newValue
            } else if let index = config.apps.firstIndex(where: { $0.bundleID == scope }) {
                config.apps[index].behavior = newValue
            } else {
                config.base = newValue
            }
        }
    }

    private func recorded(_ trigger: Trigger) {
        if !edited.mappings.contains(where: { $0.trigger == trigger }) {
            edited.mappings.append(.suggested(for: trigger))
            sortMappings()
        }
        highlighted = trigger
    }

    private func sortMappings() {
        func rank(_ t: Trigger) -> [Int] {
            [t.button, t.chord ?? 0, t.modifiers.rawValue, Gesture.allCases.firstIndex(of: t.gesture)!, t.count]
        }
        edited.mappings.sort { rank($0.trigger).lexicographicallyPrecedes(rank($1.trigger)) }
    }

    func set(_ effect: Effect, for trigger: Trigger) {
        guard let index = edited.mappings.firstIndex(where: { $0.trigger == trigger }) else { return }
        edited.mappings[index].effect = effect
    }

    func remove(_ trigger: Trigger) { edited.mappings.removeAll { $0.trigger == trigger } }

    func chooseItem(for trigger: Trigger) {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = true
        panel.prompt = tr("Choose")
        if panel.runModal() == .OK, let url = panel.url { set(.action(.open(url.path)), for: trigger) }
    }

    // MARK: Apps

    func addApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = tr("Add")
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier,
              !config.apps.contains(where: { $0.bundleID == id }) else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        config.apps.append(AppProfile(bundleID: id, name: name, behavior: config.base))
    }

    func removeApp(_ id: String) {
        if scope == id { scope = nil }
        config.apps.removeAll { $0.bundleID == id }
    }

    func setCustom(_ custom: Bool, for id: String) {
        guard let index = config.apps.firstIndex(where: { $0.bundleID == id }) else { return }
        if !custom, scope == id { scope = nil }
        config.apps[index].behavior = custom ? config.base : nil
    }

    // MARK: General

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            alert = error.localizedDescription
        }
        launchesAtLogin = SMAppService.mainApp.status == .enabled
    }

    func setLanguage(_ language: AppLanguage) {
        guard language != .current else { return }
        language.select()
        let options = NSWorkspace.OpenConfiguration()
        options.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: options) { _, error in
            DispatchQueue.main.async {
                if let error { self.alert = error.localizedDescription } else { NSApp.terminate(nil) }
            }
        }
    }

    func exportSettings() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Whisker.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try ConfigStore.encode(config).write(to: url) } catch { alert = error.localizedDescription }
    }

    func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let imported = try JSONDecoder().decode(Config.self, from: Data(contentsOf: url))
            scope = nil
            config = imported
        } catch {
            alert = tr("This file doesn't contain Whisker settings.")
        }
    }
}
