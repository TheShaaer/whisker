import AppKit
import Combine
import SwiftUI
import WhiskerCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var model: AppModel!
    private var window: NSWindow?
    private var statusItem: NSStatusItem?
    private var observers: Set<AnyCancellable> = []
    private var selfTest: SelfTest?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--self-test"), arguments.count > index + 1 {
            selfTest = SelfTest(report: URL(fileURLWithPath: arguments[index + 1]))
            selfTest?.run()
            return
        }
        #if DEMO
        if let index = arguments.firstIndex(of: "--demo"), arguments.count > index + 1 {
            return DemoRecorder.run(folder: URL(fileURLWithPath: arguments[index + 1]))
        }
        #endif
        model = AppModel()
        installMenu()
        model.$config.map(\.showMenuBar).removeDuplicates()
            .sink { [weak self] in self?.showStatusItem($0) }.store(in: &observers)
        // Stay quiet when macOS starts us at login and everything is set up.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !atLogin || !AXIsProcessTrusted() { showSettings() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if model != nil { showSettings() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) { model?.finish() }

    @objc private func showSettings() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)
                .environment(\.layoutDirection, Self.layoutDirection)))
            window.title = "Whisker"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// AppKit only mirrors the interface when the whole system runs right to left, not when just this app does.
    static var layoutDirection: LayoutDirection {
        let language = Locale.Language(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        return language.characterDirection == .rightToLeft ? .rightToLeft : .leftToRight
    }

    func windowWillClose(_ notification: Notification) {
        model.isRecording = false
        window = nil // frees the whole UI while running in the background
        NSApp.setActivationPolicy(.accessory)
    }

    private func showStatusItem(_ show: Bool) {
        guard show else {
            statusItem.map(NSStatusBar.system.removeStatusItem)
            statusItem = nil
            return
        }
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "computermouse", accessibilityDescription: "Whisker")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    @objc private func toggleEnabled() { model.config.enabled.toggle() }

    /// ⌘W, ⌘Q and the text editing shortcuts only work when a main menu provides them.
    private func installMenu() {
        let main = NSMenu(), app = NSMenu(), file = NSMenu(title: tr("Window"))
        app.addItem(withTitle: tr("Quit Whisker"), action: #selector(NSApplication.terminate), keyEquivalent: "q")
        file.addItem(withTitle: tr("Close"), action: #selector(NSWindow.performClose), keyEquivalent: "w")
        for menu in [app, file] {
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
        }
        NSApp.mainMenu = main
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let enabled = menu.addItem(withTitle: tr("Enable Whisker"), action: #selector(toggleEnabled), keyEquivalent: "")
        enabled.state = model.config.enabled ? .on : .off
        enabled.target = self
        menu.addItem(withTitle: tr("Settings…"), action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: tr("Quit Whisker"), action: #selector(NSApplication.terminate), keyEquivalent: "q")
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
