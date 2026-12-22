import Carbon.HIToolbox
import SwiftUI
import WhiskerCore

/// Reports the next key press. System shortcuts are paused meanwhile, so they can be recorded too.
struct KeyCatcher: NSViewRepresentable {
    let onCatch: (KeyCombo) -> Void

    func makeNSView(context: Context) -> CatcherView { CatcherView(onCatch: onCatch) }
    func updateNSView(_ view: CatcherView, context: Context) {}

    final class CatcherView: NSView {
        private let onCatch: (KeyCombo) -> Void
        private var monitor: Any?
        private var hotKeyMode: UnsafeMutableRawPointer?

        init(onCatch: @escaping (KeyCombo) -> Void) {
            self.onCatch = onCatch
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return stop() }
            guard monitor == nil else { return }
            hotKeyMode = PushSymbolicHotKeyMode(OptionBits(kHIHotKeyModeAllDisabled))
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                var modifiers: Modifiers = []
                if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
                if event.modifierFlags.contains(.control) { modifiers.insert(.control) }
                if event.modifierFlags.contains(.option) { modifiers.insert(.option) }
                if event.modifierFlags.contains(.command) { modifiers.insert(.command) }
                self?.stop()
                self?.onCatch(KeyCombo(keyCode: event.keyCode, modifiers: modifiers))
                return nil
            }
        }

        private func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            if let hotKeyMode { PopSymbolicHotKeyMode(hotKeyMode) }
            monitor = nil
            hotKeyMode = nil
        }
        deinit { stop() }
    }
}
