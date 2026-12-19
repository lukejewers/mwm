import Carbon
import Combine
import Foundation

struct AppSlot: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var key: String
    var bundleID: String
    var isPopup: Bool

    init(id: String = UUID().uuidString, name: String, key: String, bundleID: String, isPopup: Bool = false) {
        self.id = id
        self.name = name
        self.key = key.uppercased()
        self.bundleID = bundleID
        self.isPopup = isPopup
    }
}

struct SplitPaneConfig: Codable, Equatable {
    var leftSlotID: String
    var rightSlotID: String
}

struct MWMConfig: Codable, Equatable {
    var appSlots: [AppSlot]
    var splitPane: SplitPaneConfig

    static let `default` = MWMConfig(
        appSlots: [
            AppSlot(id: "editor", name: "Editor", key: "J", bundleID: "org.gnu.Emacs", isPopup: false),
            AppSlot(id: "browser", name: "Browser", key: "K", bundleID: "org.mozilla.firefox", isPopup: false),
            AppSlot(id: "messages", name: "Messages", key: "M", bundleID: "com.apple.MobileSMS", isPopup: true),
        ],
        splitPane: SplitPaneConfig(leftSlotID: "editor", rightSlotID: "browser")
    )

    func slot(withID id: String) -> AppSlot? {
        appSlots.first { $0.id == id }
    }
}

enum KeyCodeMap {
    /// Keys permanently reserved for built-in layout & window actions (with Ctrl+Cmd).
    static let reservedKeys: Set<String> = ["E", "F", "W"]

    /// Ordered list of keys selectable for app shortcuts.
    static let allBindableKeys: [String] = [
        "A", "B", "C", "D", "G", "H", "I", "J", "K", "L", "M",
        "N", "O", "P", "Q", "R", "S", "T", "U", "V", "X", "Y", "Z",
        "1", "2", "3", "4", "5", "6", "7", "8", "9", "0",
        "-", "=", "[", "]", ";", "'", ",", ".", "/", "`", "\\",
    ]

    private static let keyToCode: [String: UInt32] = [
        "A": UInt32(kVK_ANSI_A),
        "B": UInt32(kVK_ANSI_B),
        "C": UInt32(kVK_ANSI_C),
        "D": UInt32(kVK_ANSI_D),
        "E": UInt32(kVK_ANSI_E),
        "F": UInt32(kVK_ANSI_F),
        "G": UInt32(kVK_ANSI_G),
        "H": UInt32(kVK_ANSI_H),
        "I": UInt32(kVK_ANSI_I),
        "J": UInt32(kVK_ANSI_J),
        "K": UInt32(kVK_ANSI_K),
        "L": UInt32(kVK_ANSI_L),
        "M": UInt32(kVK_ANSI_M),
        "N": UInt32(kVK_ANSI_N),
        "O": UInt32(kVK_ANSI_O),
        "P": UInt32(kVK_ANSI_P),
        "Q": UInt32(kVK_ANSI_Q),
        "R": UInt32(kVK_ANSI_R),
        "S": UInt32(kVK_ANSI_S),
        "T": UInt32(kVK_ANSI_T),
        "U": UInt32(kVK_ANSI_U),
        "V": UInt32(kVK_ANSI_V),
        "W": UInt32(kVK_ANSI_W),
        "X": UInt32(kVK_ANSI_X),
        "Y": UInt32(kVK_ANSI_Y),
        "Z": UInt32(kVK_ANSI_Z),
        "0": UInt32(kVK_ANSI_0),
        "1": UInt32(kVK_ANSI_1),
        "2": UInt32(kVK_ANSI_2),
        "3": UInt32(kVK_ANSI_3),
        "4": UInt32(kVK_ANSI_4),
        "5": UInt32(kVK_ANSI_5),
        "6": UInt32(kVK_ANSI_6),
        "7": UInt32(kVK_ANSI_7),
        "8": UInt32(kVK_ANSI_8),
        "9": UInt32(kVK_ANSI_9),
        "-": UInt32(kVK_ANSI_Minus),
        "=": UInt32(kVK_ANSI_Equal),
        "[": UInt32(kVK_ANSI_LeftBracket),
        "]": UInt32(kVK_ANSI_RightBracket),
        ";": UInt32(kVK_ANSI_Semicolon),
        "'": UInt32(kVK_ANSI_Quote),
        ",": UInt32(kVK_ANSI_Comma),
        ".": UInt32(kVK_ANSI_Period),
        "/": UInt32(kVK_ANSI_Slash),
        "`": UInt32(kVK_ANSI_Grave),
        "\\": UInt32(kVK_ANSI_Backslash),
    ]

    static func keyCode(for key: String) -> UInt32? {
        keyToCode[key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()]
    }

    static func isReserved(_ key: String) -> Bool {
        reservedKeys.contains(key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
    }

    static func nextAvailableKey(excluding usedKeys: Set<String>) -> String {
        let normalizedUsed = Set(usedKeys.map { $0.uppercased() })
        let preferredOrder = ["L", "H", "N", "O", "P", "U", "I", "T", "B", "G", "D", "S", "A"] + allBindableKeys
        for key in preferredOrder {
            if !reservedKeys.contains(key) && !normalizedUsed.contains(key) {
                return key
            }
        }
        return "L"
    }
}

final class ConfigStore: ObservableObject {
    @Published var config: MWMConfig
    @Published var lastError: String?

    let configURL: URL
    var onChange: ((MWMConfig) -> Void)?

    init(configURL: URL? = nil) {
        self.configURL = configURL ?? ConfigStore.defaultConfigURL()
        self.config = .default
        loadOrCreateDefault()
    }

    static func defaultConfigURL() -> URL {
        let env = ProcessInfo.processInfo.environment
        let baseDir: URL
        if let xdg = env["XDG_CONFIG_HOME"], !xdg.isEmpty {
            baseDir = URL(fileURLWithPath: xdg, isDirectory: true)
        } else {
            baseDir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".config", isDirectory: true)
        }
        return baseDir
            .appendingPathComponent("mwm", isDirectory: true)
            .appendingPathComponent("config.json", isDirectory: false)
    }

    func loadOrCreateDefault() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: configURL.path) {
            config = .default
            save()
            return
        }
        reload()
    }

    @discardableResult
    func reload() -> Bool {
        do {
            let data = try Data(contentsOf: configURL)
            let decoder = JSONDecoder()
            var loaded = try decoder.decode(MWMConfig.self, from: data)
            loaded = sanitize(loaded)
            config = loaded
            lastError = nil
            onChange?(config)
            return true
        } catch {
            lastError = "Failed to load config: \(error.localizedDescription)"
            fputs("[mwm] \(lastError!)\n", stderr)
            return false
        }
    }

    func update(_ transform: (inout MWMConfig) -> Void) {
        var next = config
        transform(&next)
        next = sanitize(next)
        guard next != config else { return }
        config = next
        save()
        onChange?(config)
    }

    func save() {
        do {
            let dir = configURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(config)
            try data.write(to: configURL, options: .atomic)
            lastError = nil
        } catch {
            lastError = "Failed to save config: \(error.localizedDescription)"
            fputs("[mwm] \(lastError!)\n", stderr)
        }
    }

    func resetToDefaults() {
        config = .default
        save()
        onChange?(config)
    }

    func setApp(bundleID: String, forSlotID slotID: String) {
        update { cfg in
            guard let idx = cfg.appSlots.firstIndex(where: { $0.id == slotID }) else { return }
            cfg.appSlots[idx].bundleID = bundleID
        }
    }

    func togglePopup(forSlotID slotID: String) {
        update { cfg in
            guard let idx = cfg.appSlots.firstIndex(where: { $0.id == slotID }) else { return }
            cfg.appSlots[idx].isPopup.toggle()
        }
    }

    func addSlot(name: String? = nil, bundleID: String, isPopup: Bool = false) {
        update { cfg in
            let usedKeys = Set(cfg.appSlots.map { $0.key.uppercased() })
            let nextKey = KeyCodeMap.nextAvailableKey(excluding: usedKeys)
            let resolvedName = (name?.isEmpty == false)
                ? name!
                : AppDiscovery.displayName(forBundleID: bundleID)
            let slot = AppSlot(name: resolvedName, key: nextKey, bundleID: bundleID, isPopup: isPopup)
            cfg.appSlots.append(slot)
        }
    }

    func removeSlot(id: String) {
        update { cfg in
            cfg.appSlots.removeAll { $0.id == id }
        }
    }

    func setSplitPane(leftSlotID: String? = nil, rightSlotID: String? = nil) {
        update { cfg in
            if let left = leftSlotID {
                cfg.splitPane.leftSlotID = left
            }
            if let right = rightSlotID {
                cfg.splitPane.rightSlotID = right
            }
        }
    }

    func swapSplitPaneSlots() {
        update { cfg in
            let oldLeft = cfg.splitPane.leftSlotID
            cfg.splitPane.leftSlotID = cfg.splitPane.rightSlotID
            cfg.splitPane.rightSlotID = oldLeft
        }
    }

    func duplicateKeys() -> Set<String> {
        var seen = Set<String>()
        var dups = Set<String>()
        for slot in config.appSlots {
            let key = slot.key.uppercased()
            if !seen.insert(key).inserted {
                dups.insert(key)
            }
        }
        return dups
    }

    private func sanitize(_ raw: MWMConfig) -> MWMConfig {
        var cfg = raw
        for idx in cfg.appSlots.indices {
            cfg.appSlots[idx].key = cfg.appSlots[idx].key
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
        }

        let validIDs = Set(cfg.appSlots.map(\.id))
        let nonPopupIDs = cfg.appSlots.filter { !$0.isPopup }.map(\.id)
        let fallbackIDs = nonPopupIDs.isEmpty ? cfg.appSlots.map(\.id) : nonPopupIDs

        if !validIDs.contains(cfg.splitPane.leftSlotID) {
            cfg.splitPane.leftSlotID = fallbackIDs.first ?? ""
        }
        if !validIDs.contains(cfg.splitPane.rightSlotID) {
            cfg.splitPane.rightSlotID = fallbackIDs.dropFirst().first ?? fallbackIDs.first ?? ""
        }
        return cfg
    }
}
