import Cocoa

private final class SlotAppPayload: NSObject {
    let slotID: String
    let bundleID: String

    init(slotID: String, bundleID: String) {
        self.slotID = slotID
        self.bundleID = bundleID
    }
}

private final class SplitPanePayload: NSObject {
    let isLeft: Bool
    let slotID: String

    init(isLeft: Bool, slotID: String) {
        self.isLeft = isLeft
        self.slotID = slotID
    }
}

final class StatusBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let menu: NSMenu
    private let configStore: ConfigStore
    private let windowManager: WindowManager
    private let onOpenSettings: () -> Void
    private let onSwitchBuffer: () -> Void

    private let fullscreenIcon: NSImage?
    private let splitPaneIcon: NSImage?

    // Transient per-menu-session state; cleared after menu closes to keep idle memory minimal.
    private var isMenuOpen = false
    private var sessionBrowsers: [InstalledApp] = []
    private var sessionRunning: [InstalledApp] = []
    private var sessionInstalledApps: [InstalledApp]?
    private var sessionIcons: [String: NSImage] = [:]
    private var allAppsMenuSlotByMenu: [ObjectIdentifier: AppSlot] = [:]

    init(
        configStore: ConfigStore,
        windowManager: WindowManager,
        onOpenSettings: @escaping () -> Void,
        onSwitchBuffer: @escaping () -> Void = {}
    ) {
        self.configStore = configStore
        self.windowManager = windowManager
        self.onOpenSettings = onOpenSettings
        self.onSwitchBuffer = onSwitchBuffer
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.menu = NSMenu()

        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
        self.fullscreenIcon = Self.makeStatusIcon(
            symbolName: "square",
            description: "MWM — Fullscreen Layout",
            config: symbolConfig
        )
        self.splitPaneIcon = Self.makeStatusIcon(
            symbolName: "square.split.2x1",
            description: "MWM — Split Pane Layout",
            config: symbolConfig
        )

        super.init()

        self.menu.delegate = self
        self.statusItem.menu = self.menu
        updateStatusIcon(for: windowManager.currentLayoutState)
    }

    private static func makeStatusIcon(
        symbolName: String,
        description: String,
        config: NSImage.SymbolConfiguration
    ) -> NSImage? {
        guard let base = NSImage(systemSymbolName: symbolName, accessibilityDescription: description),
              let image = base.withSymbolConfiguration(config) else {
            return nil
        }
        image.isTemplate = true
        return image
    }

    func updateStatusIcon(for layout: LayoutState) {
        guard let button = statusItem.button else { return }
        switch layout {
        case .fullscreen:
            button.image = fullscreenIcon
            button.title = fullscreenIcon == nil ? "MWM" : ""
            button.toolTip = "MWM — Fullscreen Layout"
        case .twoPane:
            button.image = splitPaneIcon
            button.title = splitPaneIcon == nil ? "MWM" : ""
            button.toolTip = "MWM — Split Pane Layout"
        }
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === self.menu {
            menu.removeAllItems()
            allAppsMenuSlotByMenu.removeAll()
            sessionIcons.removeAll()
            sessionInstalledApps = nil
            rebuildMenu(menu)
            return
        }

        // Lazy population for "All Applications" submenus — only scans /Applications if hovered.
        if let slot = allAppsMenuSlotByMenu[ObjectIdentifier(menu)], menu.items.isEmpty {
            let allApps: [InstalledApp]
            if let cached = sessionInstalledApps {
                allApps = cached
            } else {
                let scanned = AppDiscovery.installedApps(extraApps: sessionBrowsers + sessionRunning)
                sessionInstalledApps = scanned
                allApps = scanned
            }
            for app in allApps {
                menu.addItem(makeAppChoiceItem(app: app, slot: slot))
            }
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        if menu === self.menu {
            isMenuOpen = true
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        isMenuOpen = false
        // Release transient menu items & app lists after AppKit dispatches the chosen menu action.
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.isMenuOpen else { return }
            self.sessionBrowsers.removeAll()
            self.sessionRunning.removeAll()
            self.sessionInstalledApps = nil
            self.sessionIcons.removeAll()
            self.allAppsMenuSlotByMenu.removeAll()
            self.menu.removeAllItems()
        }
    }

    private func menuIcon(for app: InstalledApp) -> NSImage {
        if let cached = sessionIcons[app.bundleID] {
            return cached
        }
        let img = app.icon(size: 16)
        sessionIcons[app.bundleID] = img
        return img
    }

    private func rebuildMenu(_ menu: NSMenu) {
        let config = configStore.config
        let browsers = AppDiscovery.installedBrowsers()
        let running = AppDiscovery.runningApps()
        sessionBrowsers = browsers
        sessionRunning = running

        let browserIDs = Set(browsers.map(\.bundleID))
        var knownApps: [String: InstalledApp] = [:]
        for app in browsers + running {
            knownApps[app.bundleID] = app
        }
        func resolveApp(_ bundleID: String) -> InstalledApp {
            if let existing = knownApps[bundleID] {
                return existing
            }
            let resolved = AppDiscovery.appInfo(forBundleID: bundleID)
            knownApps[bundleID] = resolved
            return resolved
        }

        // Accessibility warning if not granted
        if !windowManager.isAccessibilityTrusted() {
            let warnItem = NSMenuItem(
                title: "Grant Accessibility Access…",
                action: #selector(openAccessibilitySettings),
                keyEquivalent: ""
            )
            warnItem.target = self
            if let img = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil) {
                img.isTemplate = true
                warnItem.image = img
            }
            menu.addItem(warnItem)
            menu.addItem(.separator())
        }

        // Layout section
        let layoutHeader = NSMenuItem(title: "Layout", action: nil, keyEquivalent: "")
        layoutHeader.isEnabled = false
        menu.addItem(layoutHeader)

        let fullItem = NSMenuItem(title: "Fullscreen", action: #selector(selectFullscreen), keyEquivalent: "f")
        fullItem.keyEquivalentModifierMask = [.control, .command]
        fullItem.target = self
        fullItem.state = (windowManager.currentLayoutState == .fullscreen) ? .on : .off
        menu.addItem(fullItem)

        let splitItem = NSMenuItem(title: "Split Pane", action: #selector(selectSplitPane), keyEquivalent: "e")
        splitItem.keyEquivalentModifierMask = [.control, .command]
        splitItem.target = self
        splitItem.state = (windowManager.currentLayoutState == .twoPane) ? .on : .off
        menu.addItem(splitItem)

        let splitAppsItem = NSMenuItem(title: "Split Pane Apps", action: nil, keyEquivalent: "")
        splitAppsItem.submenu = buildSplitPaneSubmenu(config: config, resolveApp: resolveApp)
        menu.addItem(splitAppsItem)

        let switchBufferItem = NSMenuItem(title: "Switch Buffer…", action: #selector(openBufferSwitcher), keyEquivalent: "b")
        switchBufferItem.keyEquivalentModifierMask = [.control, .command]
        switchBufferItem.target = self
        menu.addItem(switchBufferItem)

        let otherWindowItem = NSMenuItem(title: "Other Window", action: #selector(triggerOtherWindow), keyEquivalent: "o")
        otherWindowItem.keyEquivalentModifierMask = [.control, .command]
        otherWindowItem.target = self
        menu.addItem(otherWindowItem)

        menu.addItem(.separator())

        // App Shortcuts section
        let slotsHeader = NSMenuItem(title: "App Shortcuts", action: nil, keyEquivalent: "")
        slotsHeader.isEnabled = false
        menu.addItem(slotsHeader)

        if config.appSlots.isEmpty {
            let emptyItem = NSMenuItem(title: "No shortcuts configured", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            menu.addItem(emptyItem)
        } else {
            for slot in config.appSlots {
                let appInfo = resolveApp(slot.bundleID)
                let keyLabel = slot.key.isEmpty ? "Unbound" : "⌃⌘\(slot.key)"
                let popupTag = slot.isPopup ? " • Popup" : ""
                let title = "\(slot.name) (\(keyLabel)) — \(appInfo.name)\(popupTag)"

                let slotItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                slotItem.image = menuIcon(for: appInfo)
                slotItem.submenu = buildSlotSubmenu(
                    slot: slot,
                    currentApp: appInfo,
                    browsers: browsers,
                    browserIDs: browserIDs,
                    running: running
                )
                menu.addItem(slotItem)
            }
        }

        menu.addItem(.separator())

        // Settings & Config actions
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let openConfigItem = NSMenuItem(title: "Open Config File", action: #selector(openConfigFile), keyEquivalent: "")
        openConfigItem.target = self
        menu.addItem(openConfigItem)

        let reloadItem = NSMenuItem(title: "Reload Config", action: #selector(reloadConfig), keyEquivalent: "")
        reloadItem.target = self
        menu.addItem(reloadItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit MWM", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func buildSplitPaneSubmenu(
        config: MWMConfig,
        resolveApp: (String) -> InstalledApp
    ) -> NSMenu {
        let submenu = NSMenu()

        let leftName = config.slot(withID: config.splitPane.leftSlotID).map { slot in
            "\(slot.name) (\(resolveApp(slot.bundleID).name))"
        } ?? "None"
        let leftItem = NSMenuItem(title: "Left: \(leftName)", action: nil, keyEquivalent: "")
        leftItem.submenu = buildPaneChoiceSubmenu(
            slots: config.appSlots,
            selectedSlotID: config.splitPane.leftSlotID,
            isLeft: true,
            resolveApp: resolveApp
        )
        submenu.addItem(leftItem)

        let rightName = config.slot(withID: config.splitPane.rightSlotID).map { slot in
            "\(slot.name) (\(resolveApp(slot.bundleID).name))"
        } ?? "None"
        let rightItem = NSMenuItem(title: "Right: \(rightName)", action: nil, keyEquivalent: "")
        rightItem.submenu = buildPaneChoiceSubmenu(
            slots: config.appSlots,
            selectedSlotID: config.splitPane.rightSlotID,
            isLeft: false,
            resolveApp: resolveApp
        )
        submenu.addItem(rightItem)

        submenu.addItem(.separator())

        let swapItem = NSMenuItem(title: "Swap Left & Right", action: #selector(swapSplitPaneSlots), keyEquivalent: "")
        swapItem.target = self
        submenu.addItem(swapItem)

        return submenu
    }

    private func buildPaneChoiceSubmenu(
        slots: [AppSlot],
        selectedSlotID: String,
        isLeft: Bool,
        resolveApp: (String) -> InstalledApp
    ) -> NSMenu {
        let submenu = NSMenu()
        for slot in slots {
            let appInfo = resolveApp(slot.bundleID)
            let item = NSMenuItem(
                title: "\(slot.name) — \(appInfo.name)",
                action: #selector(selectSplitPaneSlot(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.image = menuIcon(for: appInfo)
            item.state = (slot.id == selectedSlotID) ? .on : .off
            item.representedObject = SplitPanePayload(isLeft: isLeft, slotID: slot.id)
            submenu.addItem(item)
        }
        return submenu
    }

    private func buildSlotSubmenu(
        slot: AppSlot,
        currentApp: InstalledApp,
        browsers: [InstalledApp],
        browserIDs: Set<String>,
        running: [InstalledApp]
    ) -> NSMenu {
        let submenu = NSMenu()

        let focusItem = NSMenuItem(title: "Focus \(currentApp.name)", action: #selector(focusSlot(_:)), keyEquivalent: "")
        focusItem.target = self
        focusItem.representedObject = slot.id
        submenu.addItem(focusItem)

        submenu.addItem(.separator())

        var listedBundleIDs = Set<String>()

        if AppDiscovery.isBrowserSlot(slot, browserIDs: browserIDs), !browsers.isEmpty {
            let browserHeader = NSMenuItem(title: "Browsers", action: nil, keyEquivalent: "")
            browserHeader.isEnabled = false
            submenu.addItem(browserHeader)

            for app in browsers {
                submenu.addItem(makeAppChoiceItem(app: app, slot: slot))
                listedBundleIDs.insert(app.bundleID)
            }
            submenu.addItem(.separator())
        }

        let extraRunning = running.filter { !listedBundleIDs.contains($0.bundleID) }
        if !extraRunning.isEmpty {
            let runningHeader = NSMenuItem(title: "Running Apps", action: nil, keyEquivalent: "")
            runningHeader.isEnabled = false
            submenu.addItem(runningHeader)

            for app in extraRunning {
                submenu.addItem(makeAppChoiceItem(app: app, slot: slot))
            }
            submenu.addItem(.separator())
        }

        // Lazy "All Applications" submenu — populated only on hover in menuNeedsUpdate.
        let allAppsItem = NSMenuItem(title: "All Applications", action: nil, keyEquivalent: "")
        let allAppsMenu = NSMenu()
        allAppsMenu.delegate = self
        allAppsMenuSlotByMenu[ObjectIdentifier(allAppsMenu)] = slot
        allAppsItem.submenu = allAppsMenu
        submenu.addItem(allAppsItem)

        let chooseItem = NSMenuItem(title: "Choose App…", action: #selector(chooseAppForSlot(_:)), keyEquivalent: "")
        chooseItem.target = self
        chooseItem.representedObject = slot.id
        submenu.addItem(chooseItem)

        submenu.addItem(.separator())

        let popupItem = NSMenuItem(title: "Popup Mode (Center & Toggle)", action: #selector(togglePopupMode(_:)), keyEquivalent: "")
        popupItem.target = self
        popupItem.state = slot.isPopup ? .on : .off
        popupItem.representedObject = slot.id
        submenu.addItem(popupItem)

        return submenu
    }

    private func makeAppChoiceItem(app: InstalledApp, slot: AppSlot) -> NSMenuItem {
        let item = NSMenuItem(title: app.name, action: #selector(selectAppForSlot(_:)), keyEquivalent: "")
        item.target = self
        item.image = menuIcon(for: app)
        item.state = (app.bundleID == slot.bundleID) ? .on : .off
        item.representedObject = SlotAppPayload(slotID: slot.id, bundleID: app.bundleID)
        return item
    }

    // MARK: - Actions

    @objc private func selectFullscreen() {
        windowManager.switchLayouts(to: .fullscreen)
    }

    @objc private func selectSplitPane() {
        windowManager.switchLayouts(to: .twoPane)
    }

    @objc private func selectSplitPaneSlot(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? SplitPanePayload else { return }
        if payload.isLeft {
            configStore.setSplitPane(leftSlotID: payload.slotID)
        } else {
            configStore.setSplitPane(rightSlotID: payload.slotID)
        }
    }

    @objc private func swapSplitPaneSlots() {
        configStore.swapSplitPaneSlots()
        if windowManager.currentLayoutState == .twoPane {
            windowManager.switchLayouts(to: .twoPane)
        }
    }

    @objc private func focusSlot(_ sender: NSMenuItem) {
        guard let slotID = sender.representedObject as? String else { return }
        windowManager.openAndActivate(slotID: slotID)
    }

    @objc private func selectAppForSlot(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? SlotAppPayload else { return }
        configStore.setApp(bundleID: payload.bundleID, forSlotID: payload.slotID)
    }

    @objc private func chooseAppForSlot(_ sender: NSMenuItem) {
        guard let slotID = sender.representedObject as? String else { return }
        if let app = AppDiscovery.chooseAppWithPanel(title: "Choose Application for Slot") {
            configStore.setApp(bundleID: app.bundleID, forSlotID: slotID)
        }
    }

    @objc private func togglePopupMode(_ sender: NSMenuItem) {
        guard let slotID = sender.representedObject as? String else { return }
        configStore.togglePopup(forSlotID: slotID)
    }

    @objc private func openSettings() {
        onOpenSettings()
    }

    @objc private func openBufferSwitcher() {
        onSwitchBuffer()
    }

    @objc private func triggerOtherWindow() {
        windowManager.switchToOtherWindow()
    }

    @objc private func openConfigFile() {
        if !FileManager.default.fileExists(atPath: configStore.configURL.path) {
            configStore.save()
        }
        NSWorkspace.shared.open(configStore.configURL)
    }

    @objc private func reloadConfig() {
        configStore.reload()
    }

    @objc private func openAccessibilitySettings() {
        windowManager.openAccessibilitySettings()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
