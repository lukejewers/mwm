import Cocoa

enum LayoutState: Equatable {
    case fullscreen
    case twoPane
}

final class WindowManager {
    private let configStore: ConfigStore

    private(set) var currentLayoutState: LayoutState = .fullscreen {
        didSet {
            if oldValue != currentLayoutState {
                onLayoutStateChange?(currentLayoutState)
            }
        }
    }
    private(set) var isSwapped: Bool = false

    var onLayoutStateChange: ((LayoutState) -> Void)?

    static let leftHalfUnit   = CGRect(x: 0.0,  y: 0.0,  width: 0.5,  height: 1.0)
    static let rightHalfUnit  = CGRect(x: 0.5,  y: 0.0,  width: 0.5,  height: 1.0)
    static let fullscreenUnit = CGRect(x: 0.0,  y: 0.0,  width: 1.0,  height: 1.0)
    static let centerUnit     = CGRect(x: 0.19, y: 0.19, width: 0.62, height: 0.62)

    private static let enhancedUIAttr = "AXEnhancedUserInterface" as CFString
    private static let frameTolerance: CGFloat = 2.0

    init(configStore: ConfigStore) {
        self.configStore = configStore
    }

    func moveFocusedWindow(toUnit unit: CGRect) {
        guard let frontmostApp = NSWorkspace.shared.frontmostApplication else { return }
        moveWindow(ofPID: frontmostApp.processIdentifier, toUnit: unit)
    }

    @discardableResult
    func moveWindow(ofPID pid: pid_t, toUnit unit: CGRect, raise: Bool = false) -> Bool {
        let appElement = AXUIElementCreateApplication(pid)
        guard let window = targetWindow(for: appElement) else { return false }

        let screens = NSScreen.screens
        guard let primaryScreen = screens.first else { return false }
        let mouseLocation = NSEvent.mouseLocation
        let screen = screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) ?? primaryScreen

        let visibleFrame = screen.visibleFrame
        let newWidth = visibleFrame.width * unit.size.width
        let newHeight = visibleFrame.height * unit.size.height
        let newX = visibleFrame.origin.x + (visibleFrame.width * unit.origin.x)
        let cocoaY = visibleFrame.origin.y + (visibleFrame.height * unit.origin.y)
        let newY = primaryScreen.frame.height - cocoaY - newHeight

        // Fast path: skip resize/reposition IPC if the window is already at the target frame.
        if let currentPos = readPointAttribute(kAXPositionAttribute as CFString, from: window),
           let currentSize = readSizeAttribute(kAXSizeAttribute as CFString, from: window),
           abs(currentPos.x - newX) <= Self.frameTolerance,
           abs(currentPos.y - newY) <= Self.frameTolerance,
           abs(currentSize.width - newWidth) <= Self.frameTolerance,
           abs(currentSize.height - newHeight) <= Self.frameTolerance {
            if raise {
                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            }
            return true
        }

        // Temporarily disable AXEnhancedUserInterface (used by Gecko/Glide/Firefox & Electron)
        // so position and size updates apply cleanly and immediately.
        var enhancedValue: CFTypeRef?
        let hadEnhancedUI = (AXUIElementCopyAttributeValue(appElement, Self.enhancedUIAttr, &enhancedValue) == .success)
            && ((enhancedValue as? Bool) == true)
        if hadEnhancedUI {
            AXUIElementSetAttributeValue(appElement, Self.enhancedUIAttr, kCFBooleanFalse)
        }
        defer {
            if hadEnhancedUI {
                AXUIElementSetAttributeValue(appElement, Self.enhancedUIAttr, kCFBooleanTrue)
            }
        }

        var position = CGPoint(x: newX, y: newY)
        var size = CGSize(width: newWidth, height: newHeight)
        let posVal = AXValueCreate(.cgPoint, &position)
        let sizeVal = AXValueCreate(.cgSize, &size)

        if let posVal = posVal {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posVal)
        }
        if let sizeVal = sizeVal {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeVal)
        }

        // Only re-apply if macOS clamped the origin against a screen edge on the first pass.
        if let actualPos = readPointAttribute(kAXPositionAttribute as CFString, from: window),
           (abs(actualPos.x - newX) > Self.frameTolerance || abs(actualPos.y - newY) > Self.frameTolerance) {
            if let posVal = posVal {
                AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posVal)
            }
            if let sizeVal = sizeVal {
                AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeVal)
            }
        }

        if raise {
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
        return true
    }

    private func readPointAttribute(_ attribute: CFString, from element: AXUIElement) -> CGPoint? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let axValue = value,
              CFGetTypeID(axValue) == AXValueGetTypeID() else {
            return nil
        }
        var point = CGPoint.zero
        return AXValueGetValue(axValue as! AXValue, .cgPoint, &point) ? point : nil
    }

    private func readSizeAttribute(_ attribute: CFString, from element: AXUIElement) -> CGSize? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let axValue = value,
              CFGetTypeID(axValue) == AXValueGetTypeID() else {
            return nil
        }
        var size = CGSize.zero
        return AXValueGetValue(axValue as! AXValue, .cgSize, &size) ? size : nil
    }

    private func targetWindow(for appElement: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &value) == .success,
           let window = value {
            return (window as! AXUIElement)
        }
        value = nil
        if AXUIElementCopyAttributeValue(appElement, kAXMainWindowAttribute as CFString, &value) == .success,
           let window = value {
            return (window as! AXUIElement)
        }
        value = nil
        if AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value) == .success,
           let windows = value as? [AXUIElement],
           let first = windows.first {
            return first
        }
        return nil
    }

    private func moveWindowWithRetry(
        pid: pid_t,
        toUnit unit: CGRect,
        raise: Bool = false,
        attemptsRemaining: Int,
        delay: TimeInterval
    ) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self else { return }
            if !self.moveWindow(ofPID: pid, toUnit: unit, raise: raise), attemptsRemaining > 1 {
                self.moveWindowWithRetry(
                    pid: pid,
                    toUnit: unit,
                    raise: raise,
                    attemptsRemaining: attemptsRemaining - 1,
                    delay: delay
                )
            }
        }
    }

    func openAndActivate(slotID: String) {
        guard let slot = configStore.config.slot(withID: slotID) else { return }
        openAndActivate(slot: slot)
    }

    func openAndActivate(slot: AppSlot, overrideUnit: CGRect? = nil) {
        let bundleID = slot.bundleID
        guard !bundleID.isEmpty else { return }
        let workspace = NSWorkspace.shared

        let targetUnit: CGRect?
        if let overrideUnit = overrideUnit {
            targetUnit = overrideUnit
        } else if slot.isPopup {
            targetUnit = Self.centerUnit
        } else if currentLayoutState == .fullscreen {
            targetUnit = Self.fullscreenUnit
        } else {
            targetUnit = nil
        }

        if let runningApp = workspace.runningApplications.first(where: { $0.bundleIdentifier == bundleID }) {
            if runningApp.isActive && slot.isPopup && overrideUnit == nil {
                runningApp.hide()
            } else {
                runningApp.activate()
                if let unit = targetUnit {
                    // Try immediately for zero-latency switching; retry only if window wasn't ready.
                    let pid = runningApp.processIdentifier
                    if !moveWindow(ofPID: pid, toUnit: unit, raise: true) {
                        moveWindowWithRetry(
                            pid: pid,
                            toUnit: unit,
                            raise: true,
                            attemptsRemaining: 4,
                            delay: 0.06
                        )
                    }
                }
            }
        } else if let url = workspace.urlForApplication(withBundleIdentifier: bundleID) {
            workspace.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { [weak self] app, _ in
                guard let self = self, let unit = targetUnit else { return }
                DispatchQueue.main.async {
                    if let pid = app?.processIdentifier {
                        self.moveWindowWithRetry(
                            pid: pid,
                            toUnit: unit,
                            raise: true,
                            attemptsRemaining: 8,
                            delay: 0.15
                        )
                    } else {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            self.moveFocusedWindow(toUnit: unit)
                        }
                    }
                }
            }
        }
    }

    func terminateFocusedApp() {
        guard let frontmostApp = NSWorkspace.shared.frontmostApplication else { return }
        guard frontmostApp.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        frontmostApp.terminate()
    }

    func switchLayouts(to state: LayoutState) {
        if state == .twoPane {
            if currentLayoutState == .twoPane {
                isSwapped.toggle()
            } else {
                currentLayoutState = .twoPane
                isSwapped = false
            }

            let split = configStore.config.splitPane
            guard let leftSlot = configStore.config.slot(withID: split.leftSlotID),
                  let rightSlot = configStore.config.slot(withID: split.rightSlotID) else {
                return
            }

            let rightTarget = isSwapped ? Self.leftHalfUnit : Self.rightHalfUnit
            let leftTarget = isSwapped ? Self.rightHalfUnit : Self.leftHalfUnit

            openAndActivate(slot: rightSlot, overrideUnit: rightTarget)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
                guard let self = self else { return }
                self.openAndActivate(slot: leftSlot, overrideUnit: leftTarget)
            }
        } else {
            currentLayoutState = .fullscreen
            moveFocusedWindow(toUnit: Self.fullscreenUnit)
        }
    }

    func isAccessibilityTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    func checkAccessibilityPermissions() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
