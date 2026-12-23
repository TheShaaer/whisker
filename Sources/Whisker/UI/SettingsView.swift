import SwiftUI
import WhiskerCore

// Note: views keep their state in `AppModel` rather than `@State`. In the macOS 27 SDK `@State` is a macro
// whose plugin only ships with Xcode, and Whisker should build with just the Command Line Tools.

struct SettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            Notices(model: model)
            TabView(selection: $model.tab) {
                ButtonsTab(model: model).tabItem { Label("Buttons", systemImage: "computermouse") }.tag(SettingsTab.buttons)
                ScrollingTab(model: model).tabItem { Label("Scrolling", systemImage: "scroll") }.tag(SettingsTab.scrolling)
                MiceTab(model: model).tabItem { Label("Mice", systemImage: "cursorarrow.motionlines") }.tag(SettingsTab.mice)
                AppsTab(model: model).tabItem { Label("Apps", systemImage: "square.grid.2x2") }.tag(SettingsTab.apps)
                GeneralTab(model: model).tabItem { Label("General", systemImage: "gearshape") }.tag(SettingsTab.general)
            }
            .padding(.top, 8)
        }
        .frame(width: 560, height: 620)
        .sheet(isPresented: Binding(get: { model.shortcutTarget != nil }, set: { if !$0 { model.shortcutTarget = nil } })) {
            ShortcutSheet(model: model)
        }
        .alert("Something went wrong", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
            Button("OK") {}
        } message: { Text(verbatim: model.alert ?? "") }
    }
}

private struct Notices: View {
    @ObservedObject var model: AppModel
    var body: some View {
        if !model.trusted {
            Notice(symbol: "lock.shield", title: AppModel.hasProtectionOverride ? "Whisker needs your permission" : "Whisker needs Accessibility access",
                   text: AppModel.hasProtectionOverride
                       ? "Under Privacy & Security › System & App Protection Override, click +, add Whisker and choose Override System Protections. macOS shows the same warning for every app that changes mouse input."
                       : "macOS requires it to read and change mouse input. Nothing ever leaves your Mac.") {
                Button("Allow…") { model.requestPermission() }.buttonStyle(.borderedProminent)
            }
        }
        if let app = model.conflictingApp {
            Notice(symbol: "exclamationmark.triangle", title: "Another mouse app is running",
                   text: LocalizedStringKey(String(format: tr("Quit %@, otherwise both apps change the same input."), app))) {}
        }
    }
}

private struct Notice<Trailing: View>: View {
    let symbol: String
    let title: LocalizedStringKey
    let text: LocalizedStringKey
    @ViewBuilder let trailing: Trailing
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            trailing
        }
        .padding(12)
        .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        .padding([.horizontal, .top], 16)
    }
}

/// Chooses between the settings for everything and those of a single app or mouse.
private struct ScopePicker: View {
    @ObservedObject var model: AppModel
    var body: some View {
        let custom = model.config.apps.filter { $0.behavior != nil }
        let mice = model.config.mice.filter { $0.mode == .own }
        if !custom.isEmpty || !mice.isEmpty {
            Section {
                Picker("Settings for", selection: $model.scope) {
                    Text("All Apps").tag(String?.none)
                    ForEach(custom) { Text(verbatim: $0.name).tag(String?.some($0.bundleID)) }
                    if !mice.isEmpty { Divider() }
                    ForEach(mice) { Text(verbatim: $0.name).tag(String?.some(AppModel.mouseScope + $0.id)) }
                }
            }
        }
    }
}

// MARK: - Buttons

private struct ButtonsTab: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Form {
            ScopePicker(model: model)
            Section {
                RecordField(model: model)
            }
            Section {
                if model.edited.mappings.isEmpty {
                    Text("No actions yet. Record one above.").foregroundStyle(.secondary)
                }
                ForEach(model.edited.mappings) { MappingRow(model: model, mapping: $0) }
            } header: {
                HStack {
                    Text("Actions")
                    Spacer()
                    Menu("Presets") {
                        Button("Default") { model.edited.mappings = Defaults.standard }
                        Button("All trackpad gestures (5 buttons)") { model.edited.mappings = Defaults.fullGestures }
                        Button("Mouse with 3 buttons") { model.edited.mappings = Defaults.threeButtons }
                    }
                    .fixedSize()
                }
            }
        }
        .formStyle(.grouped)
        .onDisappear { model.isRecording = false }
    }
}

private struct RecordField: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: model.isRecording ? "computermouse.fill" : "plus")
                .font(.title).foregroundStyle(model.isRecording ? Color.accentColor : .secondary)
            Text(model.isRecording ? "Now click, double-click, hold, drag or scroll" : "Move the pointer here to add an action")
                .font(.headline)
            Text("Works with the wheel button and side buttons. Hold ⌃ ⌥ ⇧ ⌘ or another button for more combinations.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .background {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                .foregroundStyle(model.isRecording ? Color.accentColor : .secondary.opacity(0.4))
        }
        .contentShape(Rectangle())
        .onHover { model.isRecording = $0 && model.trusted }
    }
}

private struct MappingRow: View {
    @ObservedObject var model: AppModel
    let mapping: Mapping
    var body: some View {
        HStack {
            Image(systemName: mapping.trigger.symbol).frame(width: 22).foregroundStyle(.secondary)
            Text(verbatim: mapping.trigger.title)
                .fontWeight(model.highlighted == mapping.trigger ? .semibold : .regular)
            Spacer()
            Menu {
                EffectMenu(model: model, trigger: mapping.trigger)
            } label: { Text(verbatim: mapping.effect.title) }
                .fixedSize()
            Button { model.remove(mapping.trigger) } label: { Image(systemName: "minus.circle.fill") }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel(Text("Remove"))
        }
        .listRowBackground(model.highlighted == mapping.trigger ? Color.accentColor.opacity(0.15) : nil)
    }
}

private struct EffectMenu: View {
    @ObservedObject var model: AppModel
    let trigger: Trigger
    var body: some View {
        switch trigger.gesture {
        case .drag: ForEach(DragEffect.allCases, id: \.self) { item(.drag($0)) }
        case .scroll: ForEach(ScrollEffect.allCases, id: \.self) { item(.scroll($0)) }
        case .click, .hold:
            ForEach([.lookUp, .smartZoom, .middleClick, .autoScroll] as [SystemAction], id: \.self) { item(.action(.system($0))) }
            Divider()
            ForEach([.back, .forward] as [SystemAction], id: \.self) { item(.action(.system($0))) }
            Divider()
            ForEach([.missionControl, .appExpose, .showDesktop, .launchpad, .spaceLeft, .spaceRight] as [SystemAction], id: \.self) {
                item(.action(.system($0)))
            }
            Divider()
            Menu("Media") { ForEach(MediaKey.allCases, id: \.self) { item(.action(.media($0))) } }
            Button("Keyboard Shortcut…") { model.shortcutTarget = trigger }
            Button("Open App or File…") { model.chooseItem(for: trigger) }
            Divider()
            item(.action(.nothing))
        }
    }
    private func item(_ effect: Effect) -> some View {
        Button { model.set(effect, for: trigger) } label: { Text(verbatim: effect.title) }
    }
}

private struct ShortcutSheet: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "keyboard").font(.largeTitle).foregroundStyle(.tint)
            Text("Press a keyboard shortcut").font(.headline)
            Text(verbatim: model.shortcutTarget?.title ?? "").foregroundStyle(.secondary)
            KeyCatcher { combo in
                if let target = model.shortcutTarget { model.set(.action(.shortcut(combo)), for: target) }
                model.shortcutTarget = nil
            }
            .frame(width: 1, height: 1)
            Button("Cancel") { model.shortcutTarget = nil }
        }
        .padding(28)
        .frame(width: 320)
    }
}

// MARK: - Scrolling

private struct ScrollingTab: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Form {
            ScopePicker(model: model)
            Section {
                Picker("Smoothness", selection: $model.edited.scroll.smoothness) {
                    Text("Off").tag(Smoothness.off)
                    Text("Regular").tag(Smoothness.regular)
                    Text("High").tag(Smoothness.high)
                }
                .pickerStyle(.segmented)
                Picker("Speed", selection: $model.edited.scroll.speed) {
                    Text("macOS").tag(ScrollSpeed.system)
                    Text("Low").tag(ScrollSpeed.low)
                    Text("Medium").tag(ScrollSpeed.medium)
                    Text("High").tag(ScrollSpeed.high)
                }
                .pickerStyle(.segmented)
                Toggle(isOn: $model.edited.scroll.precise) {
                    Text("Precision")
                    Text("Turn the wheel slowly to scroll by small amounts.")
                }
                Toggle(isOn: $model.edited.scroll.reversed) {
                    Text("Reverse direction")
                    Text("Only for the mouse. Your trackpad stays as it is.")
                }
                Toggle(isOn: $model.edited.scroll.reversedSideways) {
                    Text("Reverse sideways direction")
                    Text("For wheels that tilt or turn sideways, and for scrolling sideways with a key.")
                }
            }
            Section("Hold while scrolling") {
                keys("Scroll Sideways", $model.edited.scroll.horizontalKeys)
                keys("Zoom In or Out", $model.edited.scroll.zoomKeys)
                keys("Scroll Precisely", $model.edited.scroll.preciseKeys)
                keys("Scroll Quickly", $model.edited.scroll.fastKeys)
            }
        }
        .formStyle(.grouped)
    }

    private func keys(_ title: LocalizedStringKey, _ selection: Binding<Modifiers>) -> some View {
        Picker(title, selection: selection) {
            Text("None").tag(Modifiers([]))
            ForEach(1..<16, id: \.self) { Text(verbatim: Modifiers(rawValue: $0).symbols).tag(Modifiers(rawValue: $0)) }
        }
    }
}

// MARK: - Mice

private struct MiceTab: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Form {
            if model.allMice.isEmpty { Section { Text("No mouse connected.").foregroundStyle(.secondary) } }
            ForEach(model.allMice) { mouse in
                Section {
                    Picker("Buttons and scrolling", selection: $model[mouse: mouse].mode) {
                        Text("Same as other mice").tag(MouseProfile.Mode.shared)
                        Text("Own settings").tag(MouseProfile.Mode.own)
                        Text("Whisker off").tag(MouseProfile.Mode.off)
                    }
                    Toggle(isOn: Binding(get: { model[mouse: mouse].pointer != nil }, set: { model[mouse: mouse].pointer = $0 ? PointerSettings() : nil })) {
                        Text("Change how the pointer moves")
                        Text("Otherwise macOS decides, as set in System Settings.")
                    }
                    if let pointer = model[mouse: mouse].pointer {
                        let speed = Binding(get: { log2(pointer.speed) }, set: { model[mouse: mouse].pointer?.speed = pow(2, $0) })
                        LabeledContent("Pointer speed") {
                            HStack {
                                Slider(value: speed, in: -2...2, step: 0.25).frame(width: 200)
                                Text(verbatim: String(format: "%.2g×", pointer.speed)).monospacedDigit().frame(width: 44, alignment: .trailing)
                            }
                        }
                        Toggle(isOn: Binding(get: { !pointer.linear }, set: { model[mouse: mouse].pointer?.linear = !$0 })) {
                            Text("Pointer acceleration")
                            Text("When off, the same hand movement always covers the same distance.")
                        }
                    }
                } header: {
                    HStack {
                        Text(verbatim: mouse.name)
                        if mouse.id == model.currentMouse { Text("In use").font(.caption).foregroundStyle(.tint) }
                        if !model.connectedMice.contains(mouse) { Text("Not connected").font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
            Section {
                Toggle(isOn: $model.config.logitechButtons) {
                    Text("Use extra Logitech buttons (beta)")
                    Text("The thumb button and the button behind the wheel on MX mice. Quit Logitech's own software first.")
                }
                if model.config.logitechButtons {
                    if model.logitechFound.isEmpty {
                        Text("No extra buttons found yet. Move the mouse to wake it up.").foregroundStyle(.secondary)
                    } else {
                        LabeledContent("Found") { Text(verbatim: model.logitechFound.sorted().map(Trigger.name(of:)).joined(separator: ", ")) }
                    }
                }
            } footer: {
                Text("If you give an app its own settings, they count for every mouse while that app is in front.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Apps

private struct AppsTab: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Form {
            Section {
                if model.config.apps.isEmpty {
                    Text("Every app uses the same settings.").foregroundStyle(.secondary)
                }
                ForEach(model.config.apps) { app in
                    HStack {
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 24, height: 24)
                        }
                        Text(verbatim: app.name)
                        Spacer()
                        Picker("", selection: Binding(get: { app.behavior != nil }, set: { model.setCustom($0, for: app.bundleID) })) {
                            Text("Own settings").tag(true)
                            Text("Whisker off").tag(false)
                        }
                        .labelsHidden().fixedSize()
                        Button { model.removeApp(app.bundleID) } label: { Image(systemName: "minus.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                            .accessibilityLabel(Text("Remove"))
                    }
                }
                Button("Add App…") { model.addApp() }
            } footer: {
                Text("Give an app its own buttons and scrolling, or switch Whisker off in it. Games and design tools are good candidates. The settings apply while the app is in front.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - General

private struct GeneralTab: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Form {
            Section {
                Toggle("Enable Whisker", isOn: $model.config.enabled)
                Toggle("Open at login", isOn: Binding(get: { model.launchesAtLogin }, set: { model.setLaunchAtLogin($0) }))
                Toggle(isOn: $model.config.showMenuBar) {
                    Text("Show in menu bar")
                    Text("When hidden, open Whisker again to see these settings.")
                }
                Toggle(isOn: $model.config.lockPointer) {
                    Text("Keep the pointer still while dragging")
                    Text("For Click and Drag gestures.")
                }
            }
            Section {
                Picker(selection: Binding(get: { AppLanguage.current }, set: { model.setLanguage($0) })) {
                    ForEach(AppLanguage.allCases, id: \.self) { Text(verbatim: $0.name).tag($0) }
                } label: {
                    Text("Language")
                    Text("Whisker restarts to change the language.")
                }
            }
            Section("Settings file") {
                HStack {
                    Button("Import…") { model.importSettings() }
                    Button("Export…") { model.exportSettings() }
                }
            }
            Section {
                LabeledContent("Version") {
                    Text(verbatim: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–")
                }
                Link("Source code on GitHub", destination: URL(string: "https://github.com/TheShaaer/whisker")!)
                Button("Quit Whisker") { NSApp.terminate(nil) }
            } footer: {
                Text("Free and open source. No account, no tracking, no network access.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
    }
}
