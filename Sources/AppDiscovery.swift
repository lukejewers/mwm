import Cocoa
import UniformTypeIdentifiers

struct InstalledApp: Identifiable, Hashable {
    var id: String { bundleID }
    let bundleID: String
    let name: String
    let url: URL?

    func icon(size: CGFloat = 16) -> NSImage {
        let image: NSImage
        if let url = url {
            image = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            image = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)
                ?? NSWorkspace.shared.icon(for: .applicationBundle)
        }
        let resized = (image.copy() as? NSImage) ?? image
        resized.size = NSSize(width: size, height: size)
        return resized
    }
}

enum AppDiscovery {
    private static let browserTestURL = URL(string: "https://example.com")!

    static func appInfo(at url: URL) -> InstalledApp? {
        guard let bundle = Bundle(url: url),
              let bundleID = bundle.bundleIdentifier,
              !bundleID.isEmpty else {
            return nil
        }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        return InstalledApp(bundleID: bundleID, name: name, url: url)
    }

    static func appInfo(forBundleID bundleID: String) -> InstalledApp {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
           let info = appInfo(at: url) {
            return info
        }
        if let running = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleID }) {
            let name = running.localizedName ?? bundleID
            return InstalledApp(bundleID: bundleID, name: name, url: running.bundleURL)
        }
        return InstalledApp(bundleID: bundleID, name: bundleID, url: nil)
    }

    static func displayName(forBundleID bundleID: String) -> String {
        appInfo(forBundleID: bundleID).name
    }

    static func installedBrowsers() -> [InstalledApp] {
        let urls = NSWorkspace.shared.urlsForApplications(toOpen: browserTestURL)
        var seen = Set<String>()
        var result: [InstalledApp] = []
        for url in urls {
            guard let info = appInfo(at: url), seen.insert(info.bundleID).inserted else { continue }
            result.append(info)
        }
        // Fallback: inspect CFBundleURLTypes directly if LaunchServices returned nothing
        // (e.g. freshly installed browser or restricted environment).
        if result.isEmpty {
            for url in scanApplicationBundleURLs() where handlesHTTPS(at: url) {
                guard let info = appInfo(at: url), seen.insert(info.bundleID).inserted else { continue }
                result.append(info)
            }
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func handlesHTTPS(at url: URL) -> Bool {
        guard let bundle = Bundle(url: url),
              let urlTypes = bundle.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] else {
            return false
        }
        return urlTypes.contains { entry in
            guard let schemes = entry["CFBundleURLSchemes"] as? [String] else { return false }
            return schemes.contains { $0.caseInsensitiveCompare("https") == .orderedSame }
        }
    }

    static func isBrowserSlot(_ slot: AppSlot, browserIDs: Set<String>? = nil) -> Bool {
        if slot.name.localizedCaseInsensitiveContains("browser") {
            return true
        }
        let ids = browserIDs ?? Set(installedBrowsers().map(\.bundleID))
        return ids.contains(slot.bundleID)
    }

    static func runningApps() -> [InstalledApp] {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var seen = Set<String>()
        var result: [InstalledApp] = []
        for running in NSWorkspace.shared.runningApplications {
            guard running.activationPolicy == .regular,
                  running.processIdentifier != ownPID,
                  let bundleID = running.bundleIdentifier,
                  seen.insert(bundleID).inserted else { continue }
            let name = running.localizedName ?? displayName(forBundleID: bundleID)
            result.append(InstalledApp(bundleID: bundleID, name: name, url: running.bundleURL))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func scanApplicationBundleURLs() -> [URL] {
        let fm = FileManager.default
        let homeApps = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        let searchDirs: [URL] = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true),
            homeApps,
        ]

        var urls: [URL] = []
        for dir in searchDirs {
            guard let entries = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }

            for entry in entries {
                if entry.pathExtension.lowercased() == "app" {
                    urls.append(entry)
                } else if dir.path == "/Applications" {
                    // Check one level deep for app folders inside /Applications
                    if let nested = try? fm.contentsOfDirectory(
                        at: entry,
                        includingPropertiesForKeys: nil,
                        options: [.skipsHiddenFiles]
                    ) {
                        for item in nested where item.pathExtension.lowercased() == "app" {
                            urls.append(item)
                        }
                    }
                }
            }
        }
        return urls
    }

    static func installedApps(extraApps: [InstalledApp]? = nil) -> [InstalledApp] {
        var byBundleID: [String: InstalledApp] = [:]

        for entry in scanApplicationBundleURLs() {
            if let info = appInfo(at: entry), byBundleID[info.bundleID] == nil {
                byBundleID[info.bundleID] = info
            }
        }

        // Include running apps & browsers even if stored in non-standard paths
        let extras = extraApps ?? (installedBrowsers() + runningApps())
        for app in extras where byBundleID[app.bundleID] == nil {
            byBundleID[app.bundleID] = app
        }

        return byBundleID.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    static func chooseAppWithPanel(title: String = "Choose Application") -> InstalledApp? {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }

        let panel = NSOpenPanel()
        panel.title = title
        panel.prompt = "Select"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)

        guard panel.runModal() == .OK, let url = panel.url else {
            return nil
        }
        return appInfo(at: url)
    }
}
