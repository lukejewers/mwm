import Cocoa

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var configStore: ConfigStore!
    private var windowManager: WindowManager!
    private var hotKeyManager: HotKeyManager!
    private var statusBarController: StatusBarController!
    private var settingsWindowController: SettingsWindowController!
    private var bufferSwitcherController: BufferSwitcherController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()

        configStore = ConfigStore()
        windowManager = WindowManager(configStore: configStore)
        bufferSwitcherController = BufferSwitcherController(
            configStore: configStore,
            windowManager: windowManager
        )
        hotKeyManager = HotKeyManager(
            windowManager: windowManager,
            onToggleBufferSwitcher: { [weak self] in
                self?.bufferSwitcherController.toggle()
            }
        )
        settingsWindowController = SettingsWindowController(configStore: configStore)
        statusBarController = StatusBarController(
            configStore: configStore,
            windowManager: windowManager,
            onOpenSettings: { [weak self] in
                self?.settingsWindowController.show()
            },
            onSwitchBuffer: { [weak self] in
                self?.bufferSwitcherController.toggle()
            }
        )

        windowManager.onLayoutStateChange = { [weak self] layout in
            self?.statusBarController.updateStatusIcon(for: layout)
        }

        configStore.onChange = { [weak self] config in
            self?.hotKeyManager.registerAll(for: config)
        }

        hotKeyManager.registerAll(for: configStore.config)
        windowManager.checkAccessibilityPermissions()
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeyManager?.unregisterAll()
    }

    /// Provides standard Edit and Window shortcuts (Copy/Paste/Select All/Close)
    /// when the Settings window is active in an accessory app.
    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit MWM", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
