import Cocoa
import Combine
import SwiftUI

final class SettingsViewModel: ObservableObject {
    @Published var installedApps: [InstalledApp] = []
    @Published var installedBrowsers: [InstalledApp] = []
    @Published var runningApps: [InstalledApp] = []
    @Published var showBuiltInShortcuts = false
    @Published var showResetConfirmation = false

    private(set) var browserIDs: Set<String> = []
    private var appByBundleID: [String: InstalledApp] = [:]

    func refreshApps() {
        let browsers = AppDiscovery.installedBrowsers()
        let running = AppDiscovery.runningApps()
        let installed = AppDiscovery.installedApps(extraApps: browsers + running)

        var lookup: [String: InstalledApp] = [:]
        lookup.reserveCapacity(installed.count)
        for app in installed {
            lookup[app.bundleID] = app
        }

        installedBrowsers = browsers
        runningApps = running
        installedApps = installed
        browserIDs = Set(browsers.map(\.bundleID))
        appByBundleID = lookup
    }

    func appInfo(forBundleID bundleID: String) -> InstalledApp {
        if let cached = appByBundleID[bundleID] {
            return cached
        }
        let resolved = AppDiscovery.appInfo(forBundleID: bundleID)
        appByBundleID[bundleID] = resolved
        return resolved
    }
}

struct SettingsView: View {
    @ObservedObject var configStore: ConfigStore
    @ObservedObject var viewModel: SettingsViewModel

    private var duplicateKeys: Set<String> {
        configStore.duplicateKeys()
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    appShortcutsSection
                    splitPaneSection
                    builtInShortcutsSection
                }
                .padding(20)
            }

            Divider()
            footerBar
        }
        .frame(minWidth: 580, minHeight: 460)
        .alert("Reset MWM Configuration?", isPresented: $viewModel.showResetConfirmation) {
            Button("Reset to Defaults", role: .destructive) {
                configStore.resetToDefaults()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will restore the default app shortcuts (Editor, Browser, Messages) and Split Pane pairing.")
        }
    }

    // MARK: - App Shortcuts Section

    private var appShortcutsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("App Shortcuts")
                        .font(.headline)
                    Text("Launch, focus, or toggle apps with Control + Command (⌃⌘).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    addNewShortcut()
                } label: {
                    Label("Add Shortcut", systemImage: "plus")
                }
            }

            if !duplicateKeys.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("Duplicate hotkey(s): \(duplicateKeys.sorted().map { "⌃⌘\($0)" }.joined(separator: ", ")). Only the first shortcut for each key will trigger.")
                        .font(.caption)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            }

            VStack(spacing: 0) {
                if configStore.config.appSlots.isEmpty {
                    Text("No app shortcuts configured. Click “Add Shortcut” to create one.")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                        .frame(maxWidth: .infinity)
                        .padding(20)
                } else {
                    ForEach(Array(configStore.config.appSlots.enumerated()), id: \.element.id) { index, slot in
                        if index > 0 {
                            Divider()
                                .padding(.leading, 12)
                        }
                        slotRow(slot: slot)
                    }
                }
            }
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
            )
        }
    }

    private func slotRow(slot: AppSlot) -> some View {
        let appInfo = viewModel.appInfo(forBundleID: slot.bundleID)
        let isDuplicate = duplicateKeys.contains(slot.key.uppercased())
        let isReserved = KeyCodeMap.isReserved(slot.key)

        return HStack(spacing: 10) {
            Image(nsImage: appInfo.icon(size: 22))
                .resizable()
                .frame(width: 22, height: 22)

            TextField("Label", text: nameBinding(for: slot.id))
                .textFieldStyle(.roundedBorder)
                .frame(width: 110)

            appPickerMenu(for: slot, currentApp: appInfo)
                .frame(minWidth: 165, maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 4) {
                Text("⌃⌘")
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
                Picker("", selection: keyBinding(for: slot.id)) {
                    if !KeyCodeMap.allBindableKeys.contains(slot.key.uppercased()), !slot.key.isEmpty {
                        Text(slot.key.uppercased()).tag(slot.key.uppercased())
                    }
                    ForEach(KeyCodeMap.allBindableKeys, id: \.self) { key in
                        Text(key).tag(key)
                    }
                }
                .labelsHidden()
                .frame(width: 56)
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke((isDuplicate || isReserved) ? Color.orange : Color.clear, lineWidth: 1.5)
                )
            }

            Toggle("Popup", isOn: popupBinding(for: slot.id))
                .toggleStyle(.checkbox)
                .help("Centers window at 62% size and toggles hide/show when pressed while focused.")

            Button {
                configStore.removeSlot(id: slot.id)
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Remove shortcut")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func appPickerMenu(for slot: AppSlot, currentApp: InstalledApp) -> some View {
        let isBrowser = AppDiscovery.isBrowserSlot(slot, browserIDs: viewModel.browserIDs)
        let extraRunning = viewModel.runningApps.filter { !isBrowser || !viewModel.browserIDs.contains($0.bundleID) }

        return Menu {
            if isBrowser, !viewModel.installedBrowsers.isEmpty {
                Section("Browsers") {
                    ForEach(viewModel.installedBrowsers) { app in
                        Button {
                            configStore.setApp(bundleID: app.bundleID, forSlotID: slot.id)
                        } label: {
                            Label(app.name, systemImage: app.bundleID == slot.bundleID ? "checkmark" : "globe")
                        }
                    }
                }
            }

            if !extraRunning.isEmpty {
                Section("Running Apps") {
                    ForEach(extraRunning) { app in
                        Button {
                            configStore.setApp(bundleID: app.bundleID, forSlotID: slot.id)
                        } label: {
                            if app.bundleID == slot.bundleID {
                                Label(app.name, systemImage: "checkmark")
                            } else {
                                Text(app.name)
                            }
                        }
                    }
                }
            }

            Menu("All Applications") {
                ForEach(viewModel.installedApps) { app in
                    Button {
                        configStore.setApp(bundleID: app.bundleID, forSlotID: slot.id)
                    } label: {
                        if app.bundleID == slot.bundleID {
                            Label(app.name, systemImage: "checkmark")
                        } else {
                            Text(app.name)
                        }
                    }
                }
            }

            Divider()

            Button("Choose App…") {
                if let chosen = AppDiscovery.chooseAppWithPanel(title: "Choose Application for \(slot.name)") {
                    configStore.setApp(bundleID: chosen.bundleID, forSlotID: slot.id)
                    viewModel.refreshApps()
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(currentApp.name)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
            }
        }
        .menuStyle(.borderedButton)
    }

    // MARK: - Split Pane Section

    private var splitPaneSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Split Pane Pairing (⌃⌘E)")
                    .font(.headline)
                Text("Choose which two app shortcuts tile side-by-side. Press ⌃⌘E again to swap them.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Left Pane")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("Left Pane", selection: leftSlotBinding) {
                        ForEach(configStore.config.appSlots) { slot in
                            Text("\(slot.name) — \(viewModel.appInfo(forBundleID: slot.bundleID).name)")
                                .tag(slot.id)
                        }
                    }
                    .labelsHidden()
                }

                Button {
                    configStore.swapSplitPaneSlots()
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                }
                .padding(.top, 16)
                .help("Swap Left and Right panes")

                VStack(alignment: .leading, spacing: 4) {
                    Text("Right Pane")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("Right Pane", selection: rightSlotBinding) {
                        ForEach(configStore.config.appSlots) { slot in
                            Text("\(slot.name) — \(viewModel.appInfo(forBundleID: slot.bundleID).name)")
                                .tag(slot.id)
                        }
                    }
                    .labelsHidden()
                }
            }
            .padding(12)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
            )
            .disabled(configStore.config.appSlots.isEmpty)
        }
    }

    // MARK: - Built-in Shortcuts Reference

    private var builtInShortcutsSection: some View {
        DisclosureGroup("Built-in Window & Layout Shortcuts", isExpanded: $viewModel.showBuiltInShortcuts) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                ForEach(FixedAction.allCases, id: \.rawValue) { action in
                    HStack(spacing: 8) {
                        Text("⌃⌘\(action.keyDisplay)")
                            .font(.system(.caption, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                        Text(action.description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.top, 8)
        }
        .font(.subheadline)
    }

    // MARK: - Footer

    private var footerBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let error = configStore.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack(spacing: 8) {
                Text(abbreviatedConfigPath)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                Button("Open JSON") {
                    if !FileManager.default.fileExists(atPath: configStore.configURL.path) {
                        configStore.save()
                    }
                    NSWorkspace.shared.open(configStore.configURL)
                }

                Button("Reload") {
                    configStore.reload()
                    viewModel.refreshApps()
                }

                Button("Reset Defaults") {
                    viewModel.showResetConfirmation = true
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var abbreviatedConfigPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = configStore.configURL.path
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    // MARK: - Bindings & Helpers

    private func nameBinding(for slotID: String) -> Binding<String> {
        Binding(
            get: { configStore.config.slot(withID: slotID)?.name ?? "" },
            set: { newValue in
                configStore.update { cfg in
                    guard let idx = cfg.appSlots.firstIndex(where: { $0.id == slotID }) else { return }
                    cfg.appSlots[idx].name = newValue
                }
            }
        )
    }

    private func keyBinding(for slotID: String) -> Binding<String> {
        Binding(
            get: { configStore.config.slot(withID: slotID)?.key.uppercased() ?? "" },
            set: { newValue in
                configStore.update { cfg in
                    guard let idx = cfg.appSlots.firstIndex(where: { $0.id == slotID }) else { return }
                    cfg.appSlots[idx].key = newValue.uppercased()
                }
            }
        )
    }

    private func popupBinding(for slotID: String) -> Binding<Bool> {
        Binding(
            get: { configStore.config.slot(withID: slotID)?.isPopup ?? false },
            set: { newValue in
                configStore.update { cfg in
                    guard let idx = cfg.appSlots.firstIndex(where: { $0.id == slotID }) else { return }
                    cfg.appSlots[idx].isPopup = newValue
                }
            }
        )
    }

    private var leftSlotBinding: Binding<String> {
        Binding(
            get: { configStore.config.splitPane.leftSlotID },
            set: { configStore.setSplitPane(leftSlotID: $0) }
        )
    }

    private var rightSlotBinding: Binding<String> {
        Binding(
            get: { configStore.config.splitPane.rightSlotID },
            set: { configStore.setSplitPane(rightSlotID: $0) }
        )
    }

    private func addNewShortcut() {
        if let chosen = AppDiscovery.chooseAppWithPanel(title: "Choose Application to Add") {
            configStore.addSlot(name: chosen.name, bundleID: chosen.bundleID, isPopup: false)
            viewModel.refreshApps()
        }
    }
}

final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let configStore: ConfigStore
    private var viewModel: SettingsViewModel?
    private var window: NSWindow?

    init(configStore: ConfigStore) {
        self.configStore = configStore
        super.init()
    }

    func show() {
        if let existing = window {
            viewModel?.refreshApps()
            activateAndFront(existing)
            return
        }

        let vm = SettingsViewModel()
        vm.refreshApps()
        self.viewModel = vm

        let rootView = SettingsView(configStore: configStore, viewModel: vm)
        let hostingController = NSHostingController(rootView: rootView)

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 500),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "MWM Settings"
        win.contentViewController = hostingController
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.center()

        self.window = win
        activateAndFront(win)
    }

    func windowWillClose(_ notification: Notification) {
        // Free the SwiftUI view hierarchy, window backing store, and app lists when closed.
        window?.contentViewController = nil
        window?.delegate = nil
        window = nil
        viewModel = nil
    }

    private func activateAndFront(_ win: NSWindow) {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        win.makeKeyAndOrderFront(nil)
    }
}
