import Carbon
import Foundation

enum FixedAction: UInt32, CaseIterable {
    case moveLeft = 1
    case moveRight = 2
    case maximize = 3
    case centre = 4
    case layoutFull = 5
    case layoutSplit = 6
    case terminate = 7
    case otherWindow = 8
    case switchBuffer = 9

    var keyCode: UInt32 {
        switch self {
        case .moveLeft:     return UInt32(kVK_LeftArrow)
        case .moveRight:    return UInt32(kVK_RightArrow)
        case .maximize:     return UInt32(kVK_UpArrow)
        case .centre:       return UInt32(kVK_DownArrow)
        case .layoutFull:   return UInt32(kVK_ANSI_F)
        case .layoutSplit:  return UInt32(kVK_ANSI_E)
        case .terminate:    return UInt32(kVK_ANSI_W)
        case .otherWindow:  return UInt32(kVK_ANSI_O)
        case .switchBuffer: return UInt32(kVK_ANSI_B)
        }
    }

    var keyDisplay: String {
        switch self {
        case .moveLeft:     return "←"
        case .moveRight:    return "→"
        case .maximize:     return "↑"
        case .centre:       return "↓"
        case .layoutFull:   return "F"
        case .layoutSplit:  return "E"
        case .terminate:    return "W"
        case .otherWindow:  return "O"
        case .switchBuffer: return "B"
        }
    }

    var description: String {
        switch self {
        case .moveLeft:     return "Snap Left Half"
        case .moveRight:    return "Snap Right Half"
        case .maximize:     return "Maximize Window"
        case .centre:       return "Center Window"
        case .layoutFull:   return "Fullscreen Layout"
        case .layoutSplit:  return "Split Pane Layout / Swap"
        case .terminate:    return "Quit Focused App"
        case .otherWindow:  return "Other Window / Previous App"
        case .switchBuffer: return "Switch Buffer (Minibuffer)"
        }
    }
}

final class HotKeyManager {
    private struct SlotBinding: Equatable {
        let slotID: String
        let keyCode: UInt32
    }

    private static let signature: OSType = 0x4D574D31 // 'MWM1'
    private static let slotIDBase: UInt32 = 100
    private static let modifiers: UInt32 = UInt32(cmdKey | controlKey)

    private static weak var sharedInstance: HotKeyManager?

    private let windowManager: WindowManager
    private let onToggleBufferSwitcher: () -> Void
    private var fixedRefs: [EventHotKeyRef] = []
    private var slotRefs: [EventHotKeyRef] = []
    private var activeSlotBindings: [SlotBinding] = []
    private var slotIDByHotKeyID: [UInt32: String] = [:]
    private var handlerInstalled = false

    init(windowManager: WindowManager, onToggleBufferSwitcher: @escaping () -> Void = {}) {
        self.windowManager = windowManager
        self.onToggleBufferSwitcher = onToggleBufferSwitcher
        HotKeyManager.sharedInstance = self
    }

    func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        var eventSpec = [
            EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyPressed)
            )
        ]
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            HotKeyManager.carbonHotKeyCallback,
            1,
            &eventSpec,
            nil,
            nil
        )
        if status == noErr {
            handlerInstalled = true
        } else {
            fputs("[mwm] Failed to install Carbon event handler: \(status)\n", stderr)
        }
    }

    func registerAll(for config: MWMConfig) {
        installHandlerIfNeeded()

        // Register fixed window & layout hotkeys once.
        if fixedRefs.isEmpty {
            for action in FixedAction.allCases {
                if let ref = registerHotKey(keyCode: action.keyCode, id: action.rawValue) {
                    fixedRefs.append(ref)
                }
            }
        }

        // Compute desired dynamic app slot bindings and skip re-registering if unchanged.
        var desiredBindings: [SlotBinding] = []
        var usedKeys = Set<String>()
        for slot in config.appSlots {
            let normalizedKey = slot.key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !normalizedKey.isEmpty,
                  !KeyCodeMap.isReserved(normalizedKey),
                  usedKeys.insert(normalizedKey).inserted,
                  let keyCode = KeyCodeMap.keyCode(for: normalizedKey) else {
                continue
            }
            desiredBindings.append(SlotBinding(slotID: slot.id, keyCode: keyCode))
        }

        guard desiredBindings != activeSlotBindings else { return }

        unregisterSlotHotKeys()
        for (index, binding) in desiredBindings.enumerated() {
            let hotKeyID = Self.slotIDBase + UInt32(index)
            if let ref = registerHotKey(keyCode: binding.keyCode, id: hotKeyID) {
                slotRefs.append(ref)
                slotIDByHotKeyID[hotKeyID] = binding.slotID
            }
        }
        activeSlotBindings = desiredBindings
    }

    func unregisterAll() {
        for ref in fixedRefs {
            UnregisterEventHotKey(ref)
        }
        fixedRefs.removeAll()
        unregisterSlotHotKeys()
    }

    private func unregisterSlotHotKeys() {
        for ref in slotRefs {
            UnregisterEventHotKey(ref)
        }
        slotRefs.removeAll()
        slotIDByHotKeyID.removeAll()
        activeSlotBindings.removeAll()
    }

    private func registerHotKey(keyCode: UInt32, id: UInt32) -> EventHotKeyRef? {
        var hotKeyRef: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        let status = RegisterEventHotKey(
            keyCode,
            Self.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        if status == noErr {
            return hotKeyRef
        } else {
            fputs("[mwm] Failed to register hotkey id=\(id) keyCode=\(keyCode): \(status)\n", stderr)
            return nil
        }
    }

    private func handleHotKey(id: UInt32) {
        if let action = FixedAction(rawValue: id) {
            switch action {
            case .moveLeft:     windowManager.moveFocusedWindow(toUnit: WindowManager.leftHalfUnit)
            case .moveRight:    windowManager.moveFocusedWindow(toUnit: WindowManager.rightHalfUnit)
            case .maximize:     windowManager.moveFocusedWindow(toUnit: WindowManager.fullscreenUnit)
            case .centre:       windowManager.moveFocusedWindow(toUnit: WindowManager.centerUnit)
            case .layoutFull:   windowManager.switchLayouts(to: .fullscreen)
            case .layoutSplit:  windowManager.switchLayouts(to: .twoPane)
            case .terminate:    windowManager.terminateFocusedApp()
            case .otherWindow:  windowManager.switchToOtherWindow()
            case .switchBuffer: onToggleBufferSwitcher()
            }
            return
        }

        if let slotID = slotIDByHotKeyID[id] {
            windowManager.openAndActivate(slotID: slotID)
        }
    }

    private static let carbonHotKeyCallback: EventHandlerUPP = { _, event, _ in
        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            UInt32(kEventParamDirectObject),
            UInt32(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )
        if status == noErr, hotKeyID.signature == HotKeyManager.signature {
            HotKeyManager.sharedInstance?.handleHotKey(id: hotKeyID.id)
        }
        return noErr
    }
}
